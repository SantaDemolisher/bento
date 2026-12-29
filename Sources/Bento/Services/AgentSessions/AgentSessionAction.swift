// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// What a session is doing right now, as one short line and a symbol:
/// "Editing NotchView.swift", "Running: swift test". Built from a tool's
/// input, which is dropped once this is made.
struct AgentSessionAction: Equatable {
    enum Kind: String, Equatable {
        case edit, write, read, run, search, fetch, web, agent, todo, plan, question, mcp, compact, think, other
    }

    let kind: Kind
    /// The file, command or query the action is about, redacted and short.
    let detail: String
    /// The tool's own name, for a permission alert: "Bash", "Edit".
    let tool: String

    var symbol: String {
        switch kind {
        case .edit, .write: return "pencil"
        case .read: return "doc.text"
        case .run: return "terminal"
        case .search: return "magnifyingglass"
        case .fetch, .web: return "globe"
        case .agent: return "person.2"
        case .todo: return "checklist"
        case .plan: return "list.bullet.clipboard"
        case .question: return "questionmark.bubble"
        case .mcp: return "puzzlepiece.extension"
        case .compact: return "arrow.down.right.and.arrow.up.left"
        case .think: return "ellipsis"
        case .other: return "wrench.and.screwdriver"
        }
    }

    func text(_ strings: AgentSessionStrings = FeatureStrings.agentSessions) -> String {
        strings.action(self)
    }

    static let thinking = AgentSessionAction(kind: .think, detail: "", tool: "")
    static let compacting = AgentSessionAction(kind: .compact, detail: "", tool: "")

    static func tool(_ name: String, input: [String: Any], cwd: String?) -> AgentSessionAction {
        func string(_ key: String) -> String? { (input[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func file(_ key: String) -> String { string(key).map { AgentRedaction.fileName($0) } ?? "" }
        switch name {
        case "Edit", "MultiEdit", "NotebookEdit":
            return AgentSessionAction(kind: .edit, detail: file(input["notebook_path"] != nil ? "notebook_path" : "file_path"), tool: name)
        case "Write":
            return AgentSessionAction(kind: .write, detail: file("file_path"), tool: name)
        case "Read":
            return AgentSessionAction(kind: .read, detail: file("file_path"), tool: name)
        case "Bash", "BashOutput", "PowerShell":
            let command = string("command") ?? string("description") ?? ""
            return AgentSessionAction(kind: .run, detail: AgentRedaction.command(command), tool: name)
        case "Grep", "Glob", "LS", "ToolSearch":
            let query = string("pattern") ?? string("query") ?? string("path").map(AgentRedaction.fileName) ?? ""
            return AgentSessionAction(kind: .search, detail: AgentRedaction.line(query, limit: 48), tool: name)
        case "WebFetch":
            let host = string("url").flatMap { URL(string: $0)?.host } ?? ""
            return AgentSessionAction(kind: .fetch, detail: host, tool: name)
        case "WebSearch":
            return AgentSessionAction(kind: .web, detail: AgentRedaction.line(string("query") ?? "", limit: 48), tool: name)
        case "Task", "Agent":
            let what = string("description") ?? string("subagent_type") ?? ""
            return AgentSessionAction(kind: .agent, detail: AgentRedaction.line(what, limit: 48), tool: name)
        case "TodoWrite", "TaskCreate", "TaskUpdate":
            return AgentSessionAction(kind: .todo, detail: "", tool: name)
        case "ExitPlanMode":
            return AgentSessionAction(kind: .plan, detail: "", tool: name)
        case "AskUserQuestion":
            let questions = input["questions"] as? [[String: Any]]
            let question = (questions?.first?["question"] as? String) ?? string("question") ?? ""
            return AgentSessionAction(kind: .question, detail: AgentRedaction.line(question, limit: 80), tool: name)
        default:
            if name.hasPrefix("mcp__") {
                let parts = name.dropFirst(5).components(separatedBy: "__")
                let server = parts.first ?? ""
                let tool = parts.dropFirst().joined(separator: "__")
                return AgentSessionAction(kind: .mcp, detail: [server, tool].filter { !$0.isEmpty }.joined(separator: " · "),
                                          tool: name)
            }
            return AgentSessionAction(kind: .other, detail: name, tool: name)
        }
    }

    /// The tool a session waits to use stops the session for the person; a
    /// question or a plan waits for an answer rather than a permission.
    var asksForInput: Bool { kind == .question || kind == .plan }
}

/// Keeps what reaches the island short and free of secrets.
enum AgentRedaction {
    static let mask = "•••"

    /// One line, whitespace collapsed, secrets masked, cut to `limit`.
    static func line(_ text: String, limit: Int) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let collapsed = first.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
        return truncate(secrets(home(collapsed)), limit: limit)
    }

    /// A shell command's first line, redacted, short enough for a row.
    static func command(_ text: String) -> String {
        line(text, limit: 64)
    }

    /// A path's last component, which is what a row has room for.
    static func fileName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return truncate(name.isEmpty ? path : name, limit: 48)
    }

    static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit, limit > 1 else { return text }
        return String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func home(_ text: String) -> String {
        let home = NSHomeDirectory()
        guard home.count > 1 else { return text }
        return text.replacingOccurrences(of: home, with: "~")
    }

    private static let patterns: [(NSRegularExpression, String)] = {
        let rules: [(String, String)] = [
            // user:password@host in any URL.
            (#"(://)[^/\s:@]+:[^/\s@]+@"#, "$1\(mask)@"),
            // Authorization headers and bearer tokens.
            (#"(?i)\b(bearer|basic|token)\s+[A-Za-z0-9._~+/=-]{8,}"#, "$1 \(mask)"),
            // NAME_KEY=value, SECRET=..., GITHUB_TOKEN=...
            (#"\b([A-Z][A-Z0-9_]*(?:KEY|TOKEN|SECRET|PASSWORD|PASSWD|PASS|PWD|CREDENTIALS?|AUTH)[A-Z0-9_]*)=("[^"]*"|'[^']*'|\S+)"#, "$1=\(mask)"),
            // --password value, --token=value, -p'value' style flags.
            (#"(?i)(--?(?:password|passwd|pass|token|secret|api[-_]?key|auth|key)(?:=|\s+))("[^"]*"|'[^']*'|\S+)"#, "$1\(mask)"),
            // password: value, "apiKey": "value" in inline JSON or YAML.
            (#"(?i)("?(?:password|passwd|secret|token|api[-_]?key|access[-_]?key|client[-_]?secret)"?\s*[:=]\s*)("[^"]*"|'[^']*'|[^\s,}]+)"#, "$1\(mask)"),
            // Well-known token shapes.
            (#"\b(?:sk|pk|rk)-(?:ant-|proj-|live-|test-)?[A-Za-z0-9_-]{16,}"#, mask),
            (#"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|\bgithub_pat_[A-Za-z0-9_]{20,}"#, mask),
            (#"\bxox[abprs]-[A-Za-z0-9-]{10,}"#, mask),
            (#"\bAKIA[0-9A-Z]{16}\b"#, mask),
            (#"\bAIza[0-9A-Za-z_-]{30,}"#, mask),
            (#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#, mask),
            // Any long unbroken run of hex or base64 is likelier a key than prose.
            (#"\b[A-Fa-f0-9]{32,}\b"#, mask),
            (#"[A-Za-z0-9+/_-]{40,}={0,2}"#, mask),
        ]
        return rules.compactMap { pattern, template in
            (try? NSRegularExpression(pattern: pattern)).map { ($0, template) }
        }
    }()

    static func secrets(_ text: String) -> String {
        var result = text
        for (expression, template) in patterns {
            result = expression.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                         withTemplate: template)
        }
        return result
    }
}
