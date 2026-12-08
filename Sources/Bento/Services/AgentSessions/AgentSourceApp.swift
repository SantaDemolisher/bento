// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The app an agent session runs in, when it is one the island names: the
/// Claude and Codex desktop apps, T3 Code, or Antigravity. A session in a
/// terminal or another editor has none and keeps its agent's own mark.
enum AgentSourceApp: String, CaseIterable, Hashable, Identifiable {
    case claude, codex, t3Code, antigravity

    var id: String { rawValue }

    /// Product names, untranslated.
    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .t3Code: return "T3 Code"
        case .antigravity: return "Antigravity"
        }
    }

    /// The app's bundle identifiers, the release first.
    var bundleIdentifiers: [String] {
        switch self {
        case .claude: return [AgentSessionHost.claudeID]
        case .codex: return ["com.openai.codex"]
        case .t3Code: return [AgentSessionHost.t3ID]
        case .antigravity: return ["com.google.antigravity"]
        }
    }

    /// The agent the app is made by, whose mark it would repeat.
    var ownProvider: AgentProvider? {
        switch self {
        case .claude: return .claude
        case .codex: return .codex
        case .t3Code, .antigravity: return nil
        }
    }

    init?(bundleID: String?) {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        guard let app = Self.allCases.first(where: { $0.bundleIdentifiers.contains(bundleID) }) else { return nil }
        self = app
    }

    /// From an app bundle's path, for a host that passed no identifier.
    init?(appPath: String?) {
        guard let appPath else { return nil }
        // Nightly and beta builds add to the name: "T3 Code (Nightly)".
        let name = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        if name == "claude" {
            self = .claude
        } else if name == "codex" {
            self = .codex
        } else if name.hasPrefix("t3 code") || name.hasPrefix("t3code") {
            self = .t3Code
        } else if name.hasPrefix("antigravity") {
            self = .antigravity
        } else {
            return nil
        }
    }

    /// Claude Code's `entrypoint`, which its hooks get as
    /// `CLAUDE_CODE_ENTRYPOINT` and its transcripts write on every line.
    /// `cli` and the editor extensions name no app of their own.
    init?(claudeEntrypoint value: String?) {
        guard let value = value?.lowercased(), !value.isEmpty else { return nil }
        if value == "claude-desktop" || value.hasPrefix("claude-desktop") {
            self = .claude
        } else if value.contains("t3") {
            self = .t3Code
        } else if value.contains("antigravity") {
            self = .antigravity
        } else {
            return nil
        }
    }

    /// The `originator` a Codex session log's first line names: the Codex
    /// app's own (`codex_work_desktop`, `Codex Desktop`), a host's name like
    /// `T3 Code`, or the CLI and editor extension, which name no app.
    init?(codexOriginator value: String?) {
        guard let value = value?.lowercased(), !value.isEmpty else { return nil }
        if value.contains("t3") {
            self = .t3Code
        } else if value.contains("antigravity") {
            self = .antigravity
        } else if value.contains("desktop") {
            self = .codex
        } else {
            return nil
        }
    }

    /// A hook session's app: T3 Code's thread, Claude Code's own word, then
    /// the app that started the process.
    init?(context: AgentHookContext) {
        if context.t3ThreadID != nil {
            self = .t3Code
        } else if let app = Self(claudeEntrypoint: context.env["CLAUDE_CODE_ENTRYPOINT"])
                    ?? Self(bundleID: context.bundleID)
                    ?? Self(appPath: context.hostAppPath) {
            self = app
        } else {
            return nil
        }
    }

    /// How many bytes of a log's start are read for its app.
    static let headLength = 64 * 1024

    /// The app a session log names near its start, or nil.
    init?(logHead data: Data, provider: AgentProvider) {
        switch provider {
        case .claude:
            // Every line carries `"entrypoint":"…"`; the first will do.
            guard let marker = #""entrypoint":""#.data(using: .utf8),
                  let found = data.range(of: marker) else { return nil }
            let rest = data[found.upperBound...]
            guard let end = rest.firstIndex(of: UInt8(ascii: "\"")), end - rest.startIndex <= 64,
                  let value = String(data: rest[..<end], encoding: .utf8) else { return nil }
            self.init(claudeEntrypoint: value)
        case .codex:
            let line = data.prefix { $0 != UInt8(ascii: "\n") }
            if let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                guard json["type"] as? String == "session_meta",
                      let payload = json["payload"] as? [String: Any] else { return nil }
                self.init(codexOriginator: payload["originator"] as? String)
                return
            }
            // A first line longer than the head read: the originator sits
            // near its start, before the long instructions.
            guard line.count == data.count,
                  let start = #""type":"session_meta""#.data(using: .utf8), line.range(of: start) != nil,
                  let marker = #""originator":""#.data(using: .utf8),
                  let found = line.range(of: marker) else { return nil }
            let rest = line[found.upperBound...]
            guard let end = rest.firstIndex(of: UInt8(ascii: "\"")), end - rest.startIndex <= 64,
                  let value = String(data: rest[..<end], encoding: .utf8) else { return nil }
            self.init(codexOriginator: value)
        case .opencode, .copilot, .cursor, .gemini:
            return nil
        }
    }

    /// Reads a log's start for its app. Nil when it names none or is gone.
    static func read(logPath: String, provider: AgentProvider) -> AgentSourceApp? {
        guard provider == .claude || provider == .codex,
              let handle = FileHandle(forReadingAtPath: logPath) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: headLength), !data.isEmpty else { return nil }
        return AgentSourceApp(logHead: data, provider: provider)
    }
}

/// What a mark on the island stands for: an agent, and the app it runs in
/// when that app is one the island names.
struct AgentMarkSource: Hashable, Identifiable {
    let provider: AgentProvider
    var app: AgentSourceApp?

    var id: String { provider.rawValue + "/" + (app?.rawValue ?? "") }

    /// "Claude", "T3 Code · Codex" or "Antigravity · Claude": the app first,
    /// and the agent too unless the app is the agent's own.
    var displayName: String {
        guard let app else { return provider.displayName }
        return app.ownProvider == provider ? app.displayName : app.displayName + " · " + provider.displayName
    }

    /// Each distinct source among the rows, in a steady order: by agent,
    /// then with a named app before the bare agent.
    static func distinct(_ sources: [AgentMarkSource]) -> [AgentMarkSource] {
        var seen = Set<AgentMarkSource>()
        let unique = sources.filter { seen.insert($0).inserted }
        let providers = AgentProvider.allCases
        let apps = AgentSourceApp.allCases
        return unique.sorted { lhs, rhs in
            let left = providers.firstIndex(of: lhs.provider) ?? 0, right = providers.firstIndex(of: rhs.provider) ?? 0
            if left != right { return left < right }
            let leftApp = lhs.app.flatMap { apps.firstIndex(of: $0) } ?? apps.count
            let rightApp = rhs.app.flatMap { apps.firstIndex(of: $0) } ?? apps.count
            return leftApp < rightApp
        }
    }
}
