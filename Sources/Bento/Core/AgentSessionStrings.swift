// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Words for agent sessions on the island and in Settings. English for every
/// language until Bento is translated.
struct AgentSessionStrings {
    let needsYou = "Needs You"
    let working = "Working"
    let finished = "Recently Finished"
    let thinking = "Thinking…"
    let compacting = "Compacting conversation"
    let needsPermission = "Needs permission"
    let waitingForInput = "Waiting for you"
    let planReady = "Plan ready for review"
    let interrupted = "Interrupted"
    let failed = "Stopped with an error"
    let ready = "Ready"
    let done = "Done"
    let dismiss = "Dismiss"
    let jump = "Go to Session"
    let muteProject = "Mute Alerts for This Project"
    let unmuteProject = "Unmute Alerts for This Project"
    let subagentNeedsYou = "A subagent needs you"
    let sessionsCard = "Sessions"
    let noSessions = "No sessions right now"

    let settingsTitle = "Claude Code Sessions"
    let hooks = "Claude Code hooks"
    let settingsNote = "Lets the island list every Claude Code session as it happens: what each one is doing, which ones need you, and a click to jump back to it. Bento adds a small command to Claude Code’s hooks in ~/.claude/settings.json and keeps your own hooks as they are. Without it, sessions still show from their logs, with less detail."
    let settingsPrivacy = "Everything stays on this Mac. Bento never keeps your prompts; tool inputs are shortened and secrets masked before they reach the island. A question you can answer from the island is kept in memory until it’s answered."
    let install = "Install Hooks"
    let reinstall = "Update Hooks"
    let remove = "Remove Hooks"
    let installed = "Installed"
    let notInstalled = "Not installed"
    let needsUpdate = "Installed, needs an update"
    let settingsInvalid = "~/.claude/settings.json isn’t valid JSON, so Bento left it alone. Fix it, then try again."
    let installFailed = "Bento couldn’t change ~/.claude/settings.json."
    let backupNote = "Bento saves a copy of the file next to it before each change."
    let alertsTitle = "Alert When a Session"
    let alertPermission = "Needs permission"
    let alertInput = "Asks a question or waits for you"
    let alertFinished = "Finished sessions alert as set in “When a task finishes” above."
    let alertFailed = "Stops with an error"
    let sound = "Play a sound"
    let mutedTitle = "Muted Projects"
    let mutedNone = "None. Right-click a session on the island to mute its project."
    let mutedHint = "Muted projects still show on the island, without alerts or sounds."
    let unmute = "Unmute"
    let commandJump = "Go to %@"
    let commandShow = "Show Agent Sessions"

    // Bento: answer-agents
    let answerTitle = "Questions"
    let answer = "Answer from the island"
    let answerNote = "When Claude Code asks you a question, its choices show on the island’s AI page, and a click there answers it. The same question stays open in the terminal or app it came from, and the first answer wins. Bento waits up to 10 minutes, then leaves it to the session. Permissions and plans are still answered in the session."
    let answerNeedsHooks = "One more step: click Update Hooks above, so Claude Code lets a question wait for you here."
    let commandAnswer = "Answer Agent"
    let subagent = "Subagent"
    let nextQuestion = "Show the next waiting question"
    let previousQuestion = "Previous question"
    let typeAnswer = "Type an answer"
    let send = "Send"
    let next = "Next"
    let answered = "Answered"
    let alreadyAnswered = "Already answered"
    let unconfirmed = "Claude Code didn’t confirm the answer. Check the session."

    func place(_ index: Int, of count: Int) -> String { "\(index) of \(count)" }
    func questionStep(_ step: Int, of count: Int) -> String { "Question \(step) of \(count)" }

    static let enUS = AgentSessionStrings()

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
