// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// One process in the chain above a hook: the shell Claude Code ran it in,
/// Claude Code itself, and whatever started that, up to the terminal or app.
struct AgentHookProcess: Equatable {
    let pid: Int32
    let ppid: Int32
    let path: String
    let tty: String?

    var name: String { (path as NSString).lastPathComponent }

    /// Shells sit between a hook and Claude Code, and between Claude Code
    /// and a terminal; they are never the agent or the host.
    var isShell: Bool {
        ["sh", "bash", "zsh", "dash", "fish", "tcsh", "csh", "ksh", "nu", "login", "env"].contains(name)
    }

    /// The app bundle this process belongs to: the outermost `.app`, so a
    /// helper nested inside an editor names the editor.
    var appBundlePath: String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }
}

/// The checkout a session works in, as the hook found it.
struct AgentHookGit: Equatable {
    let root: String
    let branch: String?
    let commit: String?
    /// A linked worktree (`git worktree add`), whose folder is its name.
    let linked: Bool
}

/// Where a session runs, from the hook's environment and process chain.
/// Only the variables the helper allows ever arrive.
struct AgentHookContext: Equatable {
    var env: [String: String] = [:]
    var processes: [AgentHookProcess] = []
    var cwd: String?
    var git: AgentHookGit?

    /// The Claude Code process: named by Claude Code itself when it says,
    /// otherwise the first process above the hook that is not a shell.
    var agentPID: Int32? {
        if let named = env["CLAUDE_PID"].flatMap({ Int32($0) }), named > 1 { return named }
        return processes.first { !$0.isShell }?.pid
    }

    /// The terminal device the session's process was started on.
    var tty: String? {
        let pid = agentPID
        return processes.first { $0.pid == pid && $0.tty != nil }?.tty ?? processes.first { $0.tty != nil }?.tty
    }

    var bundleID: String? { env["__CFBundleIdentifier"].flatMap { $0.isEmpty ? nil : $0 } }

    /// The first app above Claude Code: the terminal, editor or host app.
    var hostAppPath: String? {
        let pid = agentPID
        let above = processes.drop { $0.pid != pid }.dropFirst()
        return (above.isEmpty ? processes[...] : above).lazy.compactMap(\.appBundlePath).first
    }

    var t3ThreadID: String? { env["T3CODE_THREAD_ID"].flatMap { $0.isEmpty ? nil : $0 } }

    /// T3 Code runs a delegated child in a thread of its own whose id says
    /// so; a thread the person opened has a plain identifier.
    var isT3Delegate: Bool { t3ThreadID?.hasPrefix("thread:delegated-task:") == true }
}

/// What happened, in the words Claude Code's hooks use.
enum AgentHookKind: Equatable {
    case sessionStart, userPromptSubmit, preToolUse, permissionRequest, postToolUse, postToolUseFailure
    case notification, stop, stopFailure, subagentStart, subagentStop, preCompact, postCompact, sessionEnd
    case other(String)

    init(_ name: String) {
        switch name {
        case "SessionStart": self = .sessionStart
        case "UserPromptSubmit": self = .userPromptSubmit
        case "PreToolUse": self = .preToolUse
        case "PermissionRequest": self = .permissionRequest
        case "PostToolUse": self = .postToolUse
        case "PostToolUseFailure": self = .postToolUseFailure
        case "Notification": self = .notification
        case "Stop": self = .stop
        case "StopFailure": self = .stopFailure
        case "SubagentStart": self = .subagentStart
        case "SubagentStop": self = .subagentStop
        case "PreCompact": self = .preCompact
        case "PostCompact": self = .postCompact
        case "SessionEnd": self = .sessionEnd
        default: self = .other(name)
        }
    }

    /// The events Bento installs a hook for, in the order Settings lists them.
    static let installed = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse",
                            "PostToolUseFailure", "Notification", "Stop", "StopFailure", "SubagentStart",
                            "SubagentStop", "PreCompact", "SessionEnd"]
}

/// One hook event, reduced on arrival to what the island shows. A prompt's
/// text is never read, a tool's input becomes a short redacted summary, and
/// nothing else of the payload is kept but how a question was answered.
struct AgentHookEvent: Equatable {
    let kind: AgentHookKind
    let sessionID: String
    let time: Date
    var transcriptPath: String?
    var cwd: String?
    var title: String?
    /// Set when a subagent inside the session did this.
    var agentID: String?
    var agentType: String?
    var toolName: String?
    var toolUseID: String?
    var action: AgentSessionAction?
    var notificationType: String?
    var message: String?
    /// The last reply's first line, for a finished turn.
    var summary: String?
    var reason: String?
    var isInterrupt = false
    /// Work still running on this Mac as the turn ended, by its identifier.
    var background: [String] = []
    var source: String?
    /// How a question was answered, by its text, to know whose answer won.
    var answers: [String: String]?
    var context = AgentHookContext()

    /// The line the helper sent, or nil for anything else. A payload too big
    /// to embed arrives as a prefix, read leniently for its leading fields.
    static func parse(_ line: Data, now: Date = Date()) -> AgentHookEvent? {
        guard let envelope = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        var context = AgentHookContext()
        if let env = envelope["env"] as? [String: Any] {
            context.env = env.compactMapValues { $0 as? String }
        }
        if let processes = envelope["procs"] as? [[String: Any]] {
            context.processes = processes.compactMap { item in
                guard let pid = (item["pid"] as? NSNumber)?.int32Value,
                      let path = item["path"] as? String else { return nil }
                return AgentHookProcess(pid: pid, ppid: (item["ppid"] as? NSNumber)?.int32Value ?? 0, path: path,
                                        tty: item["tty"] as? String)
            }
        }
        context.cwd = envelope["cwd"] as? String
        if let git = envelope["git"] as? [String: Any], let root = git["root"] as? String {
            context.git = AgentHookGit(root: root, branch: git["branch"] as? String, commit: git["commit"] as? String,
                                       linked: git["linked"] as? Bool ?? false)
        }
        let time = (envelope["t"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? now
        let payload: [String: Any]
        if let object = envelope["payload"] as? [String: Any] {
            payload = object
        } else if let prefix = envelope["payload_prefix"] as? String {
            payload = leadingFields(prefix)
        } else {
            return nil
        }
        return event(payload, time: time, context: context)
    }

    /// Builds the event from a decoded payload, as Claude Code sent it.
    static func event(_ payload: [String: Any], time: Date, context: AgentHookContext = AgentHookContext()) -> AgentHookEvent? {
        guard let name = payload["hook_event_name"] as? String,
              let session = payload["session_id"] as? String, !session.isEmpty else { return nil }
        func text(_ key: String) -> String? { (payload[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        var event = AgentHookEvent(kind: AgentHookKind(name), sessionID: session, time: time)
        event.transcriptPath = text("transcript_path")
        event.cwd = text("cwd") ?? context.cwd
        event.title = text("session_title").map { AgentRedaction.line($0, limit: 60) }
        event.agentID = text("agent_id")
        event.agentType = text("agent_type")
        event.toolName = text("tool_name")
        event.toolUseID = text("tool_use_id")
        event.notificationType = text("notification_type")
        event.source = text("source")
        event.reason = text("reason")
        event.isInterrupt = payload["is_interrupt"] as? Bool ?? false
        if let tool = event.toolName {
            event.action = AgentSessionAction.tool(tool, input: payload["tool_input"] as? [String: Any] ?? [:],
                                                   cwd: event.cwd)
        }
        if event.kind == .postToolUse, event.toolName == AgentQuestionRequest.tool {
            event.answers = (payload["tool_input"] as? [String: Any])?["answers"] as? [String: String]
        }
        switch event.kind {
        case .notification:
            event.message = text("message").map { AgentRedaction.line($0, limit: 90) }
        case .stop, .subagentStop:
            event.background = (payload["background_tasks"] as? [[String: Any]] ?? []).filter {
                $0["type"] as? String != "cloud session" && $0["status"] as? String ?? "running" == "running"
            }.map { $0["id"] as? String ?? "" }
            event.summary = text("last_assistant_message").map { AgentRedaction.line($0, limit: 120) }
        case .stopFailure:
            event.message = (text("error") ?? text("error_details")).map { AgentRedaction.line($0, limit: 90) }
            event.summary = text("last_assistant_message").map { AgentRedaction.line($0, limit: 120) }
        case .postToolUseFailure:
            event.message = text("error").map { AgentRedaction.line($0, limit: 90) }
        default:
            break
        }
        event.context = context
        return event
    }

    /// Top-level string fields at the start of a cut-off payload. Claude
    /// Code writes the session's fields before the tool's input.
    static func leadingFields(_ prefix: String) -> [String: Any] {
        var fields: [String: Any] = [:]
        for key in ["session_id", "transcript_path", "cwd", "hook_event_name", "tool_name", "tool_use_id",
                    "agent_id", "agent_type", "notification_type", "permission_mode"] {
            guard let range = prefix.range(of: "\"\(key)\":") else { continue }
            var rest = prefix[range.upperBound...].drop { $0 == " " }
            guard rest.first == "\"" else { continue }
            rest = rest.dropFirst()
            var value = ""
            var escaped = false
            var closed = false
            for character in rest {
                if escaped {
                    value.append(character == "n" ? "\n" : character == "t" ? "\t" : character)
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    closed = true
                    break
                } else {
                    value.append(character)
                }
            }
            if closed { fields[key] = value }
        }
        return fields
    }
}
