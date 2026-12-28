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
/// and hands each complete line to `onLine` on its own queue. A question's
/// connection can be kept open for the person's answer: `onQuestion` says
/// whether to, and `onClosed` reports when that connection is over.
final class AgentHookServer {
    private let paths: AgentHookPaths
    private let queue = DispatchQueue(label: "com.sachinmitra.bento.agent-hooks", qos: .utility)
    private let onLine: (Data) -> Void
    private var listener: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [Int32: (source: DispatchSourceRead, buffer: Data, opened: Date)] = [:]
    /// Connections kept for an answer, by the identifier given to `onQuestion`.
    private var held: [Int32: Int] = [:]
    private var lastHeld = 0
    private var holds = false
    /// Called on the server's queue, before the line reaches `onLine`.
    var onQuestion: ((Data, Int) -> Bool)?
    /// True when Claude Code was handed the answer.
    var onClosed: ((Int, Bool) -> Void)?
    private static let questionEnd = Data(#","waits":true}"#.utf8) + [UInt8(ascii: "\n")]
    static let maxHeld = 16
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
        held.removeAll()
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
        guard let oldest = connections.filter({ held[$0.key] == nil }).min(by: { $0.value.opened < $1.value.opened })?.key else { return }
        finish(oldest, deliver: false)
    }

    private func read(_ fd: Int32) {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                if let id = held[fd] {
                    // All a waiting helper ever says is that it printed the answer.
                    finish(fd, deliver: false)
                    onClosed?(id, chunk[0] == UInt8(ascii: "K"))
                    return
                }
                connections[fd]?.buffer.append(contentsOf: chunk[0..<count])
                if (connections[fd]?.buffer.count ?? 0) > Self.connectionLimit { finish(fd, deliver: false); return }
                continue
            }
            if count < 0 && errno == EINTR { continue }
            if count < 0 && errno == EAGAIN {
                if connections[fd]?.buffer.suffix(Self.questionEnd.count) == Self.questionEnd { hold(fd) }
                return
            }
            let id = held[fd]
            finish(fd, deliver: id == nil)
            if let id { onClosed?(id, false) }
            return
        }
    }

    // MARK: Questions

    /// Keeps a question's connection when Bento will show it; otherwise the
    /// helper is let go at once, like any other event's.
    private func hold(_ fd: Int32) {
        guard held[fd] == nil, let line = connections[fd]?.buffer.dropLast() else { return }
        lastHeld += 1
        let id = lastHeld
        guard holds, held.count < Self.maxHeld, onQuestion?(Data(line), id) == true else { finish(fd, deliver: true); return }
        held[fd] = id
        connections[fd]?.buffer = Data()
        onLine(Data(line))
        if !write(Data("W".utf8), to: fd) {
            finish(fd, deliver: false)
            onClosed?(id, false)
        }
    }

    /// Whether questions are held at all; turning it off lets go of any.
    func setHolds(_ holds: Bool) {
        queue.async { [self] in
            self.holds = holds
            if !holds { held.keys.forEach { finish($0, deliver: false) } }
        }
    }

    /// Sends the answer. `onClosed` says how it went, also when the
    /// connection is already gone.
    func answer(_ id: Int, with reply: Data) {
        queue.async { [self] in
            guard let fd = held.first(where: { $0.value == id })?.key else { onClosed?(id, false); return }
            // The helper prints only a whole line, so a write cut short is
            // the same as no answer.
            guard !write(reply + [UInt8(ascii: "\n")], to: fd) else { return }
            finish(fd, deliver: false)
            onClosed?(id, false)
        }
    }

    /// Lets waiting helpers go without an answer; they exit silently.
    func release(_ ids: [Int]) {
        queue.async { [self] in
            for (fd, id) in held where ids.contains(id) { finish(fd, deliver: false) }
        }
    }

    private func write(_ data: Data, to fd: Int32) -> Bool {
        var rest = data[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count > 0 { rest = rest.dropFirst(count); continue }
            if count < 0 && errno == EINTR { continue }
            var ready = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard count < 0, errno == EAGAIN, poll(&ready, 1, 500) > 0 else { return false }
        }
        return true
    }

    private func finish(_ fd: Int32, deliver: Bool) {
        guard let connection = connections.removeValue(forKey: fd) else { return }
        held[fd] = nil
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
