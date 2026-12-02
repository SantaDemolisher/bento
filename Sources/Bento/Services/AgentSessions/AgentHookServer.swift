// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CryptoKit
import Foundation

/// Where Bento's hook command, its socket and its spool live: a folder in
/// the app's private container, so each Bento variant has its own.
struct AgentHookPaths: Equatable {
    static let helperName = "bento-agent-hook"
    let folder: URL

    static var standard: AgentHookPaths? {
        PrivateFileStore.containerURL.map { AgentHookPaths(folder: $0.appendingPathComponent("AgentHooks", isDirectory: true)) }
    }

    var helper: URL { folder.appendingPathComponent(Self.helperName) }
    var socket: URL { folder.appendingPathComponent("hook.sock") }
    var spool: URL { folder.appendingPathComponent("spool.jsonl") }
    var oldSpool: URL { folder.appendingPathComponent("spool.old.jsonl") }

    /// The helper inside this copy of Bento, which installs copy out.
    static var bundledHelper: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(helperName)")
    }

    /// The command written into Claude Code's settings. `$HOME` keeps the
    /// person's name out of the file and survives a renamed home folder.
    var command: String {
        let home = NSHomeDirectory()
        let path = helper.path.hasPrefix(home + "/") ? "$HOME" + helper.path.dropFirst(home.count) : helper.path
        return "\"\(path)\""
    }

    /// What marks this variant's hooks in the settings file, whichever way
    /// the path was written.
    var marker: String { folder.lastPathComponent == "AgentHooks"
        ? folder.deletingLastPathComponent().lastPathComponent + "/AgentHooks/" + Self.helperName
        : Self.helperName }

    /// A socket path must fit in 104 bytes. A long home folder or bundle id
    /// can pass that, so the socket then lives in the per-user temporary
    /// folder and `hook.sock` links to it.
    var boundSocket: URL {
        guard socket.path.utf8.count >= 100 else { return socket }
        let digest = SHA256.hash(data: Data(folder.path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bento-hooks-\(digest).sock")
    }
}

/// Accepts the helper's lines on a Unix socket only this account can open,
/// and hands each complete line to `onLine` on its own queue.
final class AgentHookServer {
    private let paths: AgentHookPaths
    private let queue = DispatchQueue(label: "com.sachinmitra.bento.agent-hooks", qos: .utility)
    private let onLine: (Data) -> Void
    private var listener: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [Int32: (source: DispatchSourceRead, buffer: Data, opened: Date)] = [:]
    private static let connectionLimit = 2 * 1024 * 1024
    private static let maxConnections = 64

    init(paths: AgentHookPaths, onLine: @escaping (Data) -> Void) {
        self.paths = paths
        self.onLine = onLine
    }

    deinit { stop() }

    /// Starts listening; false when the socket could not be made.
    @discardableResult
    func start() -> Bool {
        queue.sync { startOnQueue() }
    }

    func stop() {
        queue.sync { stopOnQueue() }
    }

    private func startOnQueue() -> Bool {
        guard listener < 0 else { return true }
        guard PrivateFileStore.createDirectory(at: paths.folder) else { return false }
        let bound = paths.boundSocket
        unlink(bound.path)
        unlink(paths.socket.path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(bound.path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { close(fd); return false }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        // Owner only: the socket is made with no access for anyone else.
        let previous = umask(0o077)
        let bindResult = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previous)
        guard bindResult == 0, listen(fd, 16) == 0 else { close(fd); unlink(bound.path); return false }
        chmod(bound.path, 0o600)
        if bound != paths.socket {
            try? FileManager.default.createSymbolicLink(atPath: paths.socket.path, withDestinationPath: bound.path)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listener = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptAll() }
        source.resume()
        acceptSource = source
        return true
    }

    private func stopOnQueue() {
        acceptSource?.cancel()
        acceptSource = nil
        for (fd, connection) in connections {
            connection.source.cancel()
            close(fd)
        }
        connections.removeAll()
        if listener >= 0 {
            close(listener)
            listener = -1
            unlink(paths.boundSocket.path)
            unlink(paths.socket.path)
        }
    }

    private func acceptAll() {
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            // A flood of stuck connections must not grow without end.
            if connections.count >= Self.maxConnections { closeOldest() }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) | O_NONBLOCK)
            let source = DispatchSource.makeReadSource(fileDescriptor: client, queue: queue)
            source.setEventHandler { [weak self] in self?.read(client) }
            connections[client] = (source, Data(), Date())
            source.resume()
        }
    }

    private func closeOldest() {
        guard let oldest = connections.min(by: { $0.value.opened < $1.value.opened })?.key else { return }
        finish(oldest, deliver: false)
    }

    private func read(_ fd: Int32) {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                connections[fd]?.buffer.append(contentsOf: chunk[0..<count])
                if (connections[fd]?.buffer.count ?? 0) > Self.connectionLimit { finish(fd, deliver: false); return }
                continue
            }
            if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
            finish(fd, deliver: true)
            return
        }
    }

    private func finish(_ fd: Int32, deliver: Bool) {
        guard let connection = connections.removeValue(forKey: fd) else { return }
        connection.source.cancel()
        close(fd)
        guard deliver else { return }
        for line in connection.buffer.split(separator: UInt8(ascii: "\n")) where !line.isEmpty {
            onLine(Data(line))
        }
    }

    /// Lines the helper kept while Bento was not running, oldest first; the
    /// spool is emptied once read.
    static func drainSpool(_ paths: AgentHookPaths) -> [Data] {
        var lines: [Data] = []
        for url in [paths.oldSpool, paths.spool] {
            guard let data = try? Data(contentsOf: url) else { continue }
            try? FileManager.default.removeItem(at: url)
            lines += data.split(separator: UInt8(ascii: "\n")).filter { !$0.isEmpty }.map { Data($0) }
        }
        return lines
    }
}
