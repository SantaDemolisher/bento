// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation
import os

/// Serialized by the existing daemon's queue. The separate lock covers other
/// Bento variants and the journal survives daemon crashes and reboots.
final class PowerControlLease {
    private static let directory = "/private/var/db/com.sachinmitra.bento.power"
    private let journal = URL(fileURLWithPath: directory + "/charging.json")
    private let log = Logger(subsystem: FanControlIdentifiers.helperID, category: "Charging")
    private var hardware: PowerHardware?
    private var transaction = PowerControlTransaction()
    private var lockFile: Int32 = -1
    private var owner: UUID?
    private var heartbeat = 0.0
    private var mismatches: [TimeInterval] = []
    private var lastFailure: PowerControlFailure?
    /// Bento: while the Mac sleeps Bento cannot send heartbeats. Without this
    /// the watchdog restored the original settings during dark wakes and the
    /// Mac charged past the limit overnight.
    private var sleepHold = PowerSleepHold()

    var isIdle: Bool { lockFile < 0 }

    func recoverAbandoned() {
        guard isIdle, FileManager.default.fileExists(atPath: journal.path), acquire() else { return }
        _ = restore()
    }

    func status() -> PowerControlReply {
        let device = hardware ?? PowerHardware()
        return PowerControlReply(capabilities: device.capabilities, failure: lastFailure,
                                 conflict: ExternalSMCController.active(in: .charging))
    }

    func apply(_ request: PowerControlRequest, session: UUID) -> PowerControlReply {
        if let conflict = ExternalSMCController.active(in: .charging) {
            if owner == session { _ = restore() }
            return PowerControlReply(failure: .conflict, conflict: conflict)
        }
        guard request.isValid else { return PowerControlReply(failure: .invalidRequest) }
        guard owner == session || (owner == nil && isIdle) else {
            return PowerControlReply(failure: .busy)
        }

        let device = hardware ?? PowerHardware()
        let capabilities = device.capabilities
        guard let backend = capabilities.backend, !request.discharge || capabilities.canDischarge else {
            return PowerControlReply(capabilities: capabilities, failure: .unsupported)
        }
        guard let battery = device.sample(), battery.adapterPresent,
              let charge = battery.rawCharge ?? battery.charge,
              !request.discharge || charge > request.minimumCharge else {
            if owner == session { _ = restore() }
            return PowerControlReply(capabilities: capabilities, failure: .telemetry)
        }
        if isIdle {
            guard acquire() else { return PowerControlReply(capabilities: capabilities, failure: .busy) }
            hardware = device
            if !transaction.entries.isEmpty, !restore() {
                return PowerControlReply(capabilities: capabilities, failure: .restoreFailed)
            }
            // restore() relinquishes the global lock. Reacquire it before claiming.
            guard !isIdle || acquire(), transaction.entries.isEmpty else {
                return PowerControlReply(capabilities: capabilities, failure: .busy)
            }
            hardware = device
            owner = session
            mismatches = []
        }

        let now = ProcessInfo.processInfo.systemUptime
        // One mismatch counts per tick, even if multiple settings drifted.
        var sawMismatch = false
        func recordMismatch(_ mismatch: Bool) throws {
            guard mismatch, !sawMismatch else { return }
            sawMismatch = true
            mismatches.removeAll { now - $0 > 600 }
            mismatches.append(now)
            if mismatches.count > 40 { throw PowerControlFailure.overridden }
        }

        var next = transaction
        do {
            let cut = device.dischargeSetting
            let ownsAdapterCut = transaction.entries.contains { $0.setting == cut }
            if request.discharge, !ownsAdapterCut, let cut, try device.read(cut) != .integer(0) {
                throw PowerControlFailure.busy
            }
            if request.led == .system, next.entries.contains(where: { $0.setting == .magSafeLED }) {
                guard next.restore(only: .magSafeLED, read: device.read, write: device.write) else {
                    throw PowerControlFailure.restoreFailed
                }
                try persist(next)
            }
            try device.keepAwake(request.keepAwake)
            try next.apply(device.values(for: request, backend: backend, ownsAdapterCut: ownsAdapterCut),
                           read: device.read, write: device.write, persist: persist, willOverwrite: recordMismatch)
            transaction = next
            heartbeat = now
            sleepHold.applied(holdThroughSleep: request.holdThroughSleep == true)
            lastFailure = nil
            return PowerControlReply(capabilities: capabilities)
        } catch {
            transaction = next
            let failure = error as? PowerControlFailure ?? .writeFailed
            lastFailure = restore() ? failure : .restoreFailed
            return PowerControlReply(capabilities: capabilities, failure: lastFailure)
        }
    }

    /// The system is about to sleep: keep the limit, but reconnect the
    /// adapter, since nobody can supervise a discharge while asleep.
    func systemWillSleep() {
        guard !isIdle, owner != nil else { return }
        sleepHold.willSleep()
        let device = hardware ?? PowerHardware()
        guard let cut = device.dischargeSetting, transaction.entries.contains(where: { $0.setting == cut }) else { return }
        var next = transaction
        _ = next.restore(only: cut, read: device.read, write: device.write)
        transaction = next
        try? persist(next)
    }

    func systemDidPowerOn() {
        sleepHold.didPowerOn(now: ProcessInfo.processInfo.systemUptime)
    }

    func release(session: UUID? = nil) -> Bool {
        guard session == nil || owner == session else { return true }
        return restore()
    }

    func watchdog() {
        guard !isIdle else { return }
        if owner == nil {
            _ = restore()
        } else if (ProcessInfo.processInfo.systemUptime - heartbeat > 20
                    && !sleepHold.keeps(now: ProcessInfo.processInfo.systemUptime))
                    || ExternalSMCController.active(in: .charging) != nil
                    || hardware?.sample()?.adapterPresent != true {
            _ = restore()
        }
    }

    private func acquire() -> Bool {
        let path = Self.directory
        guard mkdir(path, mode_t(0o700)) == 0 || errno == EEXIST else { return false }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid == 0,
              (info.st_mode & S_IFMT) == S_IFDIR, (info.st_mode & 0o077) == 0 else { return false }
        let descriptor = Darwin.open(path + "/lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { return false }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(descriptor)
            return false
        }
        lockFile = descriptor
        if FileManager.default.fileExists(atPath: journal.path) {
            do {
                transaction = try JSONDecoder().decode(PowerControlTransaction.self, from: Data(contentsOf: journal))
            } catch {
                log.error("Cannot read charging recovery journal")
                unlock()
                return false
            }
        }
        return true
    }

    private func persist(_ record: PowerControlTransaction) throws {
        if record.entries.isEmpty {
            if unlink(journal.path) != 0, errno != ENOENT { throw PowerControlFailure.restoreFailed }
            return
        }
        try JSONEncoder().encode(record).write(to: journal, options: .atomic)
    }

    private func restore() -> Bool {
        guard !isIdle else { return true }
        owner = nil
        sleepHold = PowerSleepHold()
        let device = hardware ?? PowerHardware()
        try? device.keepAwake(false)
        let recovered = transaction.restore(read: device.read, write: device.write)
        do {
            try persist(transaction)
            guard recovered else { throw PowerControlFailure.restoreFailed }
            unlock()
            return true
        } catch {
            log.error("Charging restoration pending")
            lastFailure = .restoreFailed
            return false
        }
    }

    private func unlock() {
        _ = flock(lockFile, LOCK_UN)
        Darwin.close(lockFile)
        lockFile = -1
        hardware = nil
    }
}
