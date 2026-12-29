// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Adds Bento's hook to Claude Code's user settings and takes it out again.
/// Only entries that run this Bento's hook command are ever touched: the
/// person's own hooks, other keys, their order and spelling stay as written.
/// The file is copied aside before every change.
struct AgentHookInstaller {
    enum Status: Equatable {
        case notInstalled
        case installed
        /// Some of Bento's hooks are there but not all, or an older command.
        case outdated
        /// The settings file is not JSON Bento can read; nothing is changed.
        case unreadable
    }

    enum Failure: Error, Equatable {
        case malformed
        case helperMissing
        case unwritable(String)
    }

    /// Tool events take a matcher; "*" covers every tool.
    static let toolEvents: Set<String> = ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest"]
    static let timeout = 10
    /// What a held question needs: a minute past the helper's own limit.
    static let answerTimeout = 11 * 60
    static let backupLimit = 5

    let paths: AgentHookPaths
    let settingsURL: URL
    /// Where the helper is copied from; the app's own by default.
    let helperSource: URL
    /// Whether questions wait for an answer in Bento, which their hook's
    /// timeout must allow.
    let answers: Bool

    init(paths: AgentHookPaths, answers: Bool = false, home: URL = FileManager.default.homeDirectoryForCurrentUser,
         helperSource: URL = AgentHookPaths.bundledHelper) {
        self.paths = paths
        settingsURL = home.appendingPathComponent(".claude/settings.json")
        self.helperSource = helperSource
        self.answers = answers
    }

    // MARK: Pure editing

    static func timeout(for event: String, answers: Bool) -> Int {
        answers && event == "PermissionRequest" ? answerTimeout : timeout
    }

    /// The hook entry Bento adds under one event.
    static func group(for event: String, command: String, answers: Bool = false) -> OrderedJSON {
        var members: [OrderedJSON.Member] = []
        if toolEvents.contains(event) { members.append(.init(key: "matcher", value: .string("*"))) }
        members.append(.init(key: "hooks", value: .array([.object([
            .init(key: "type", value: .string("command")),
            .init(key: "command", value: .string(command)),
            .init(key: "timeout", value: .number(String(timeout(for: event, answers: answers)))),
        ])])))
        return .object(members)
    }

    static func isOurs(_ hook: OrderedJSON, marker: String) -> Bool {
        hook["command"]?.stringValue?.contains(marker) == true
    }

    /// The settings with every hook of ours taken out; groups and events
    /// left empty by that go too. Nil when the file's shape is not one
    /// Claude Code accepts, so Bento changes nothing.
    static func removing(marker: String, from settings: OrderedJSON) -> OrderedJSON? {
        guard settings.members != nil else { return nil }
        guard let hooks = settings["hooks"] else { return settings }
        guard var events = hooks.members else { return nil }
        for (index, event) in events.enumerated() {
            guard let groups = event.value.elements else {
                if AgentHookKind.installed.contains(event.key) { return nil }
                continue
            }
            var kept: [OrderedJSON] = []
            for group in groups {
                guard let entries = group["hooks"]?.elements else { kept.append(group); continue }
                let remaining = entries.filter { !isOurs($0, marker: marker) }
                if remaining.count == entries.count { kept.append(group); continue }
                guard !remaining.isEmpty else { continue }
                var trimmed = group
                trimmed.set("hooks", .array(remaining))
                kept.append(trimmed)
            }
            events[index].value = .array(kept)
        }
        events.removeAll { $0.value.elements?.isEmpty == true }
        var result = settings
        result.set("hooks", events.isEmpty ? nil : .object(events))
        return result
    }

    /// The settings with Bento's hook under every event it listens to, once.
    static func adding(command: String, marker: String, answers: Bool = false, to settings: OrderedJSON) -> OrderedJSON? {
        guard var result = removing(marker: marker, from: settings) else { return nil }
        var hooks = result["hooks"] ?? .object([])
        for event in AgentHookKind.installed {
            let groups = (hooks[event]?.elements ?? []) + [group(for: event, command: command, answers: answers)]
            hooks.set(event, .array(groups))
        }
        result.set("hooks", hooks)
        return result
    }

    static func status(of settings: OrderedJSON?, command: String, marker: String, answers: Bool = false) -> Status {
        guard let settings else { return .notInstalled }
        guard settings.members != nil, settings["hooks"].map({ $0.members != nil }) ?? true else { return .unreadable }
        var found = 0
        var current = 0
        for event in AgentHookKind.installed {
            let value = settings["hooks"]?[event]
            guard value == nil || value?.elements != nil else { return .unreadable }
            let entries = (value?.elements ?? []).flatMap { $0["hooks"]?.elements ?? [] }
            let ours = entries.filter { isOurs($0, marker: marker) }
            if !ours.isEmpty { found += 1 }
            // A longer timeout than needed does no harm: the helper waits
            // only when Bento holds a question.
            if ours.count == 1, ours[0]["command"]?.stringValue == command,
               ours[0]["timeout"]?.intValue ?? 0 >= timeout(for: event, answers: answers) { current += 1 }
        }
        if found == 0 { return .notInstalled }
        return current == AgentHookKind.installed.count ? .installed : .outdated
    }

    // MARK: Files

    /// The settings file's contents; nil only when there is no file. A file
    /// that cannot be read is never taken for a missing one and replaced.
    private func readSettings() throws -> (json: OrderedJSON, trailingNewline: Bool)? {
        let data: Data
        do {
            data = try Data(contentsOf: settingsURL)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return nil
        } catch {
            throw Failure.unwritable(settingsURL.path)
        }
        if data.allSatisfy({ [0x20, 0x0A, 0x0D, 0x09].contains($0) }) { return (.object([]), true) }
        guard let json = try? OrderedJSON.parse(data) else { throw Failure.malformed }
        return (json, data.last == 0x0A)
    }

    func status() -> Status {
        do {
            return Self.status(of: try readSettings()?.json, command: paths.command, marker: paths.marker,
                                   answers: answers)
        } catch {
            return .unreadable
        }
    }

    func install() throws {
        try copyHelper()
        let current = try readSettings()
        guard let next = Self.adding(command: paths.command, marker: paths.marker, answers: answers,
                                     to: current?.json ?? .object([])) else {
            throw Failure.malformed
        }
        // Already there: leave the file and its backups alone.
        guard next != current?.json else { return }
        try write(next, trailingNewline: current?.trailingNewline ?? true, replacing: current != nil)
    }

    func remove() throws {
        guard let current = try readSettings() else { return }
        guard let next = Self.removing(marker: paths.marker, from: current.json) else { throw Failure.malformed }
        if next != current.json { try write(next, trailingNewline: current.trailingNewline, replacing: true) }
        try? FileManager.default.removeItem(at: paths.helper)
    }

    /// Replaces the copied helper when this Bento carries a different one,
    /// so an update reaches hooks without reinstalling them.
    func refreshHelper() {
        guard FileManager.default.fileExists(atPath: paths.helper.path) else { return }
        try? copyHelper()
    }

    private func copyHelper() throws {
        guard let data = try? Data(contentsOf: helperSource), !data.isEmpty else { throw Failure.helperMissing }
        if (try? Data(contentsOf: paths.helper)) == data { return }
        guard PrivateFileStore.createDirectory(at: paths.folder) else { throw Failure.unwritable(paths.folder.path) }
        // Written beside and renamed over, so a hook starting meanwhile runs
        // the old copy or the new one, never half of one.
        let temporary = paths.folder.appendingPathComponent(".\(AgentHookPaths.helperName).\(UUID().uuidString)")
        do {
            try data.write(to: temporary)
            chmod(temporary.path, 0o755)
            guard rename(temporary.path, paths.helper.path) == 0 else { throw Failure.unwritable(paths.helper.path) }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw Failure.unwritable(paths.helper.path)
        }
    }

    /// Writes through a link to where the file really is, after copying the
    /// old one aside, keeping its permissions.
    private func write(_ json: OrderedJSON, trailingNewline: Bool, replacing: Bool) throws {
        let manager = FileManager.default
        let target = settingsURL.resolvingSymlinksInPath()
        let folder = target.deletingLastPathComponent()
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Failure.unwritable(folder.path)
        }
        var permissions: NSNumber?
        if replacing, manager.fileExists(atPath: target.path) {
            permissions = (try? manager.attributesOfItem(atPath: target.path))?[.posixPermissions] as? NSNumber
            try backup(target)
        }
        let text = json.rendered() + (trailingNewline ? "\n" : "")
        let temporary = folder.appendingPathComponent(".settings.json.bento-\(UUID().uuidString)")
        do {
            try Data(text.utf8).write(to: temporary)
            if let permissions { chmod(temporary.path, mode_t(permissions.uint16Value)) }
            guard rename(temporary.path, target.path) == 0 else { throw Failure.unwritable(target.path) }
        } catch {
            try? manager.removeItem(at: temporary)
            throw Failure.unwritable(target.path)
        }
    }

    private func backup(_ target: URL) throws {
        let manager = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let name = target.lastPathComponent + ".bento-backup-" + formatter.string(from: Date())
        let copy = target.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try manager.copyItem(at: target, to: copy)
        } catch {
            throw Failure.unwritable(copy.path)
        }
        // Only the newest few are kept.
        let prefix = target.lastPathComponent + ".bento-backup-"
        let backups = ((try? manager.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)) ?? [])
            .filter { $0.hasPrefix(prefix) }.sorted()
        for old in backups.dropLast(Self.backupLimit) {
            try? manager.removeItem(at: target.deletingLastPathComponent().appendingPathComponent(old))
        }
    }

    /// The newest copy Bento made, for Settings to point at.
    var latestBackup: URL? {
        let folder = settingsURL.resolvingSymlinksInPath().deletingLastPathComponent()
        let prefix = settingsURL.resolvingSymlinksInPath().lastPathComponent + ".bento-backup-"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix(prefix) }.sorted().last.map { folder.appendingPathComponent($0) }
    }
}
