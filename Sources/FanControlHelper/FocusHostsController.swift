// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import os

/// Invoked only on the helper's controller queue. The lease lives in hosts so
/// a process crash or machine restart cannot lose its recovery metadata.
final class FocusHostsController: @unchecked Sendable {
    private let queue: DispatchQueue
    private let namespace = FanControlIdentifiers.appBundleID
    private let hosts = "/private/etc/hosts"
    private let lockPath = "/var/run/bento-focus-hosts.lock"
    private let log = Logger(subsystem: FanControlIdentifiers.helperID, category: "Focus")
    private let bootID: String = {
        var buffer = [CChar](repeating: 0, count: 64)
        var size = buffer.count
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "-" }
        return String(cString: buffer)
    }()
    private let onIdle: () -> Void
    private var expiry: Task<Void, Never>?
    private var expiryGeneration = 0

    private(set) var holdsHelper = false

    init(queue: DispatchQueue, onIdle: @escaping () -> Void) {
        self.queue = queue
        self.onIdle = onIdle
    }

    func status() -> FocusHardBlockReply {
        dispatchPrecondition(condition: .onQueue(queue))
        do {
            return try withHostsLock {
                let (document, info) = try read()
                return try reconcile(document, info: info)
            }
        } catch {
            return statusAfterFailure()
        }
    }

    func start(_ data: Data) -> FocusHardBlockReply {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let request = FocusHardBlockRequest.decode(data) else { return .init(error: .invalidRequest) }
        do {
            return try withHostsLock {
                let (document, info) = try read()
                let current = try reconcile(document, info: info)
                if current.remaining > 0 { return .init(remaining: current.remaining, error: .alreadyRunning) }
                // reconcile may have performed an atomic replacement.
                let (clean, currentInfo) = document.lease == nil ? (document, info) : try read()
                let seconds = request.minutes * 60
                let lease = FocusHardBlockLease(
                    expiresAt: Date().addingTimeInterval(Double(seconds)), bootID: bootID,
                    continuousDeadline: continuousTime + UInt64(seconds) * 1_000_000_000
                )
                let updated = try clean.installing(lease, domains: request.domains, namespace: namespace)
                try replace(updated, expected: currentInfo)
                schedule(after: Double(seconds))
                flushDNS()
                return .init(remaining: Double(seconds))
            }
        } catch FocusHostsDocument.Failure.conflict {
            return .init(error: .hostsConflict)
        } catch {
            return statusAfterFailure()
        }
    }

    private var continuousTime: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

    private func reconcile(_ document: FocusHostsDocument, info: stat) throws -> FocusHardBlockReply {
        guard let lease = document.lease else {
            finish()
            return .init()
        }
        let remaining = lease.remaining(at: Date(), bootID: bootID == "-" ? "" : bootID,
                                        continuousTime: continuousTime)
        if remaining > 0 {
            schedule(after: min(remaining, 10_800))
            return .init(remaining: remaining)
        }
        holdsHelper = true
        try replace(document.cleanText, expected: info)
        finish()
        flushDNS()
        return .init()
    }

    private func statusAfterFailure() -> FocusHardBlockReply {
        if holdsHelper { schedule(after: 30) }
        return .init(error: .hostsUnavailable)
    }

    private func schedule(after seconds: TimeInterval) {
        holdsHelper = true
        expiry?.cancel()
        expiryGeneration += 1
        let generation = expiryGeneration
        expiry = Task { [weak self] in
            // Continuous time advances while the Mac is asleep. Re-read the
            // on-disk lease on expiry instead of relying on timer delivery.
            do { try await Task.sleep(for: .seconds(max(0.1, seconds)), clock: .continuous) }
            catch { return }
            self?.queue.async { [weak self] in
                guard let self, self.expiryGeneration == generation else { return }
                _ = self.status()
            }
        }
    }

    private func finish() {
        expiryGeneration += 1
        expiry?.cancel()
        expiry = nil
        let wasHolding = holdsHelper
        holdsHelper = false
        if wasHolding { onIdle() }
    }

    private func read() throws -> (FocusHostsDocument, stat) {
        let fd = Darwin.open(hosts, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == 0, info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o022 == 0,
              (0...Self.maximumHostsBytes).contains(info.st_size),
              let data = try file.readToEnd(), let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if text.contains("\n# BEGIN BENTO FOCUS \(namespace) ") { holdsHelper = true }
        return (try FocusHostsDocument(text: text, namespace: namespace), info)
    }

    /// The helper reads at most this much of /etc/hosts, so it must never write
    /// more: a lock that grew the file past it could not be lifted on expiry.
    static let maximumHostsBytes: off_t = 4_194_304

    private func replace(_ text: String, expected: stat) throws {
        let bytes = Data(text.utf8)
        guard off_t(bytes.count) <= Self.maximumHostsBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        let temp = "/private/etc/.bento-focus-\(UUID().uuidString)"
        let fd = Darwin.open(temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer {
            try? file.close()
            unlink(temp)
        }
        try file.write(contentsOf: bytes)
        guard fchown(fd, expected.st_uid, expected.st_gid) == 0,
              fchmod(fd, mode_t(expected.st_mode & 0o777)) == 0, fsync(fd) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        var current = stat()
        guard lstat(hosts, &current) == 0, current.st_ino == expected.st_ino,
              current.st_dev == expected.st_dev, current.st_size == expected.st_size,
              current.st_mtimespec.tv_sec == expected.st_mtimespec.tv_sec,
              current.st_mtimespec.tv_nsec == expected.st_mtimespec.tv_nsec,
              rename(temp, hosts) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    private func withHostsLock<T>(_ run: () throws -> T) throws -> T {
        let fd = Darwin.open(lockPath, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == 0, info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0,
              flock(fd, LOCK_EX) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        return try run()
    }

    private func flushDNS() {
        // mDNSResponder also watches hosts changes. Flush the OS cache to
        // help newly opened connections observe the transition promptly.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/dscacheutil")
        process.arguments = ["-flushcache"]
        do { try process.run() }
        catch { log.error("Could not flush the DNS cache") }
    }
}
