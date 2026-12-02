// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Words for agent sessions on the island and in Settings. English for every
/// language until Bento is translated.
struct AgentSessionStrings {
    let needsYou: String
    let working: String
    let finished: String
    let thinking: String
    let compacting: String
    let needsPermission: String
    let waitingForInput: String
    let planReady: String
    let interrupted: String
    let failed: String
    let ready: String
    let done: String
    let dismiss: String
    let jump: String
    let muteProject: String
    let unmuteProject: String
    let subagentNeedsYou: String
    let sessionsCard: String
    let noSessions: String

    let settingsTitle: String
    let hooks: String
    let settingsNote: String
    let settingsPrivacy: String
    let install: String
    let reinstall: String
    let remove: String
    let installed: String
    let notInstalled: String
    let needsUpdate: String
    let settingsInvalid: String
    let installFailed: String
    let backupNote: String
    let alertsTitle: String
    let alertPermission: String
    let alertInput: String
    let alertFinished: String
    let alertFailed: String
    let sound: String
    let mutedTitle: String
    let mutedNone: String
    let mutedHint: String
    let unmute: String
    let commandJump: String
    let commandShow: String

    static let enUS = AgentSessionStrings(
        needsYou: "Needs You",
        working: "Working",
        finished: "Recently Finished",
        thinking: "Thinking…",
        compacting: "Compacting conversation",
        needsPermission: "Needs permission",
        waitingForInput: "Waiting for you",
        planReady: "Plan ready for review",
        interrupted: "Interrupted",
        failed: "Stopped with an error",
        ready: "Ready",
        done: "Done",
        dismiss: "Dismiss",
        jump: "Go to Session",
        muteProject: "Mute Alerts for This Project",
        unmuteProject: "Unmute Alerts for This Project",
        subagentNeedsYou: "A subagent needs you",
        sessionsCard: "Sessions",
        noSessions: "No sessions right now",
        settingsTitle: "Claude Code Sessions",
        hooks: "Claude Code hooks",
        settingsNote: "Lets the island list every Claude Code session as it happens: what each one is doing, which ones need you, and a click to jump back to it. Bento adds a small command to Claude Code’s hooks in ~/.claude/settings.json and keeps your own hooks as they are. Without it, sessions still show from their logs, with less detail.",
        settingsPrivacy: "Everything stays on this Mac. Bento never keeps your prompts; tool inputs are shortened and secrets masked before they reach the island.",
        install: "Install Hooks",
        reinstall: "Update Hooks",
        remove: "Remove Hooks",
        installed: "Installed",
        notInstalled: "Not installed",
        needsUpdate: "Installed, needs an update",
        settingsInvalid: "~/.claude/settings.json isn’t valid JSON, so Bento left it alone. Fix it, then try again.",
        installFailed: "Bento couldn’t change ~/.claude/settings.json.",
        backupNote: "Bento saves a copy of the file next to it before each change.",
        alertsTitle: "Alert When a Session",
        alertPermission: "Needs permission",
        alertInput: "Asks a question or waits for you",
        alertFinished: "Finished sessions alert as set in “When a task finishes” above.",
        alertFailed: "Stops with an error",
        sound: "Play a sound",
        mutedTitle: "Muted Projects",
        mutedNone: "None. Right-click a session on the island to mute its project.",
        mutedHint: "Muted projects still show on the island, without alerts or sounds.",
        unmute: "Unmute",
        commandJump: "Go to %@",
        commandShow: "Show Agent Sessions"
    )

    static func language(_ language: AppLanguage) -> AgentSessionStrings { enUS }

    func action(_ action: AgentSessionAction) -> String {
        let detail = action.detail
        func with(_ verb: String) -> String { detail.isEmpty ? verb : "\(verb) \(detail)" }
        switch action.kind {
        case .edit: return with("Editing")
        case .write: return with("Writing")
        case .read: return with("Reading")
        case .run: return detail.isEmpty ? "Running a command" : "Running: \(detail)"
        case .search: return detail.isEmpty ? "Searching" : "Searching: \(detail)"
        case .fetch: return with("Fetching")
        case .web: return detail.isEmpty ? "Searching the web" : "Searching the web: \(detail)"
        case .agent: return detail.isEmpty ? "Running a subagent" : "Subagent: \(detail)"
        case .todo: return "Updating the plan"
        case .plan: return planReady
        case .question: return detail.isEmpty ? "Asking you a question" : detail
        case .mcp: return detail
        case .compact: return compacting
        case .think: return thinking
        case .other: return with("Using")
        }
    }

    /// "Bento-ws needs permission", the island alert's leading side.
    func alertTitle(project: String, phase: AgentSessionPhase) -> String {
        switch phase {
        case .waitingPermission: return "\(project) needs permission"
        case .waitingInput: return "\(project) is waiting for you"
        case .failed: return "\(project) stopped"
        default: return "\(project) finished"
        }
    }

    func subagents(_ count: Int) -> String { count == 1 ? "1 subagent" : "\(count) subagents" }
    func moreSessions(_ count: Int) -> String { "+\(count) more" }
}

extension FeatureStrings {
    static func agentSessions(_ language: AppLanguage) -> AgentSessionStrings { AgentSessionStrings.language(language) }
}
