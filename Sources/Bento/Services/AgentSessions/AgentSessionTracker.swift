// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Where a session stands. Order matters only for `urgency`.
enum AgentSessionPhase: String, Equatable {
    /// Started, or idle, with nothing asked of it.
    case ready
    case working
    case waitingPermission
    /// A question, a plan to approve, or a dialog waiting on the person.
    case waitingInput
    case finished
    case failed
    case interrupted
    /// Claude Code quit, or its process is gone.
    case ended

    var needsYou: Bool { self == .waitingPermission || self == .waitingInput }
    /// How a turn ended, which shows for a while after the session closes.
    var isOutcome: Bool { self == .finished || self == .failed || self == .interrupted }

    /// Higher wins when a parent shows what its children are doing.
    var urgency: Int {
        switch self {
        case .waitingPermission: return 5
        case .waitingInput: return 4
        case .working: return 3
        case .failed: return 2
        case .finished, .interrupted: return 1
        case .ready, .ended: return 0
        }
    }
}

/// A Claude Code session as its hooks describe it.
struct AgentSession: Identifiable, Equatable {
    let id: String
    var provider: AgentProvider = .claude
    var started: Date
    var lastEvent: Date
    var phase: AgentSessionPhase = .ready
    var phaseSince: Date
    /// When the current turn began, for its elapsed time and finish length.
    var turnStarted: Date?
    var action: AgentSessionAction?
    /// What the session waits on, or how it ended: a redacted summary.
    var detail: String?
    /// The tool a permission is asked for.
    var tool: String?
    /// A tool started and not yet reported done, so silence is expected.
    var toolRunning = false
    var transcriptPath: String?
    var cwd: String?
    var title: String?
    var context = AgentHookContext()
    /// Subagents running inside this session, by their identifier.
    var subagents: [String: Date] = [:]
    /// A finished or failed turn the person cleared from the island.
    var dismissed = false
    /// When the transcript was last read for an interruption.
    var lastQuietCheck: Date?
    /// The tool calls a wait may be for, so another call finishing beside
    /// it does not end the wait. Two when two identical calls run.
    var waitingCalls: Set<String> = []
    /// When a turn last ended, kept after the next one starts, so a finish
    /// the logs notice late is still known as this one's.
    var lastOutcome: Date?
    /// The main agent's tool calls still running, by id. A permission
    /// request names the tool and its input but not the call.
    var runningCalls: [String: AgentSessionAction] = [:]
    /// The session's process is gone but its last turn still shows, as a
    /// recent finish, failure or interruption.
    var closed = false
    /// Until when each piece of work the last turn left running counts. A
    /// server stays on turn after turn, so its time starts at the first.
    var background: [String: Date] = [:]
    var hasBackgroundWork = false
    /// Where the session stood before compacting between two turns.
    var compactedFrom: Standing?

    struct Standing: Equatable {
        let phase: AgentSessionPhase, since: Date, outcome: Date?
    }

    init(id: String, at time: Date) {
        self.id = id
        started = time
        lastEvent = time
        phaseSince = time
    }

    mutating func endTurn() {
        action = nil
        detail = nil
        tool = nil
        toolRunning = false
        turnStarted = nil
        waitingCalls = []
        runningCalls = [:]
    }

    /// T3 Code's delegated children belong under the thread that started them.
    var isDelegate: Bool { context.isT3Delegate }

    var projectPath: String? { context.git?.root ?? cwd ?? context.cwd }

    /// The folder name, which for a linked worktree is the worktree's name.
    var project: String {
        guard let path = projectPath, !path.isEmpty else { return provider.displayName }
        return (path as NSString).lastPathComponent
    }

    var branch: String? { context.git?.branch ?? context.git?.commit }
    /// The app the session runs in, when it is one the island names.
    var app: AgentSourceApp? { AgentSourceApp(context: context) }
    var isWorktree: Bool { context.git?.linked ?? false }
}

/// Something worth an alert, reported once as a session moves into it.
enum AgentSessionChange: Equatable {
    case needsPermission(AgentSession)
    case needsInput(AgentSession)
    case finished(AgentSession, duration: TimeInterval)
    case failed(AgentSession)

    var session: AgentSession {
        switch self {
        case .needsPermission(let session), .needsInput(let session), .failed(let session): return session
        case .finished(let session, _): return session
        }
    }
}

/// Turns hook events into session states. Pure: no clock, files or
/// processes of its own, so every transition is testable.
struct AgentSessionTracker: Equatable {
    private(set) var sessions: [String: AgentSession] = [:]

    /// Silence this long, with no tool running, reads the transcript for an
    /// interruption, which no hook reports.
    static let quietCheck: TimeInterval = 15
    /// A working session silent this long is shown as idle. A running tool,
    /// like a long build, gets longer.
    static let staleWorking: TimeInterval = NotchAgentSupport.idleTurn
    static let staleTool: TimeInterval = 45 * 60
    /// Ended sessions leave after this; sessions with no process to check
    /// leave after the longer limit.
    static let endedRetention: TimeInterval = 60
    static let silentRetention: TimeInterval = 12 * 3600

    @discardableResult
    mutating func apply(_ event: AgentHookEvent) -> AgentSessionChange? {
        var session = sessions[event.sessionID] ?? AgentSession(id: event.sessionID, at: event.time)
        // An event older than what the session already knows, as from the
        // spool after a live one, only fills in missing details.
        let stale = event.time < session.lastEvent.addingTimeInterval(-0.5)
        session.lastEvent = max(session.lastEvent, event.time)
        if let path = event.transcriptPath { session.transcriptPath = path }
        if let cwd = event.cwd { session.cwd = cwd }
        if let title = event.title { session.title = title }
        merge(event.context, into: &session)
        if stale {
            sessions[session.id] = session
            return nil
        }
        if event.kind != .sessionEnd { session.closed = false }
        if ![.preCompact, .postCompact, .sessionStart, .notification].contains(event.kind) { session.compactedFrom = nil }
        let before = session.phase
        var change: AgentSessionChange?
        func move(_ phase: AgentSessionPhase) {
            if session.phase != phase { session.phaseSince = event.time }
            session.phase = phase
            session.waitingCalls = phase.needsYou ? Set([event.toolUseID].compactMap { $0 }) : []
            if phase.isOutcome { session.lastOutcome = event.time }
        }
        func beginTurnIfNeeded() {
            if session.turnStarted == nil || !(before == .working || before.needsYou) {
                session.turnStarted = event.time
            }
            session.dismissed = false
        }

        switch event.kind {
        case .sessionStart:
            // A compaction or resume inside a turn starts the session again.
            if event.source == "compact", let stood = session.compactedFrom {
                session.compactedFrom = nil
                session.action = nil
                session.turnStarted = nil
                (session.phase, session.phaseSince, session.lastOutcome) = (stood.phase, stood.since, stood.outcome)
            } else if session.phase == .ended || (event.source != "compact" && session.phase != .working) {
                move(.ready)
                session.action = nil
                session.detail = nil
            }
        case .userPromptSubmit:
            session.runningCalls.removeAll()
            session.turnStarted = event.time
            session.dismissed = false
            session.detail = nil
            session.tool = nil
            session.toolRunning = false
            session.action = .thinking
            move(.working)
        case .preToolUse:
            beginTurnIfNeeded()
            if event.agentID == nil, let id = event.toolUseID, let action = event.action { session.runningCalls[id] = action }
            guard let action = event.action else { break }
            if event.agentID == nil, action.asksForInput {
                session.action = action
                session.detail = action.text()
                session.tool = action.tool
                move(.waitingInput)
                if before != .waitingInput { change = .needsInput(session) }
            } else {
                session.action = action
                session.toolRunning = true
                // A subagent's tool, or a new tool, ends any wait.
                if !session.phase.needsYou || event.agentID == nil {
                    session.detail = nil
                    session.tool = nil
                    move(.working)
                }
            }
        case .permissionRequest:
            beginTurnIfNeeded()
            let action = event.action ?? session.action
            if let action, action.asksForInput {
                session.detail = action.text()
                session.tool = action.tool
                move(.waitingInput)
                if before != .waitingInput { change = .needsInput(session) }
            } else {
                session.detail = action.map { $0.detail.isEmpty ? $0.text() : $0.detail }
                session.tool = event.toolName ?? action?.tool
                if let action { session.action = action }
                move(.waitingPermission)
                if session.waitingCalls.isEmpty, let action = event.action {
                    // The running calls doing exactly this, else those of
                    // that tool: the wait lasts until the one it was for ends.
                    var calls = session.runningCalls.filter { $0.value == action }.map(\.key)
                    if calls.isEmpty { calls = session.runningCalls.filter { $0.value.tool == action.tool }.map(\.key) }
                    session.waitingCalls = Set(calls)
                }
                if before != .waitingPermission { change = .needsPermission(session) }
            }
        case .postToolUse, .postToolUseFailure:
            if event.isInterrupt {
                session.toolRunning = false
                session.action = nil
                session.detail = nil
                move(.interrupted)
                break
            }
            if let id = event.toolUseID { session.runningCalls[id] = nil }
            beginTurnIfNeeded()
            // A call the wait is not for, or one of two it could be for,
            // leaves the wait open.
            var otherCall = false
            if session.phase.needsYou, let id = event.toolUseID, !session.waitingCalls.isEmpty {
                otherCall = session.waitingCalls.remove(id) == nil || !session.waitingCalls.isEmpty
            }
            if (event.agentID == nil && !otherCall) || !session.phase.needsYou {
                session.toolRunning = false
                session.detail = nil
                session.tool = nil
                session.action = .thinking
                move(.working)
            }
        case .notification:
            change = Self.notification(event, session: &session, before: before)
        case .stop:
            session.runningCalls.removeAll()
            session.toolRunning = false
            session.action = nil
            session.tool = nil
            session.detail = event.summary
            session.subagents.removeAll()
            session.background = Dictionary(event.background.map {
                ($0, session.background[$0] ?? event.time.addingTimeInterval(Self.staleTool))
            }, uniquingKeysWith: min)
            session.hasBackgroundWork = session.background.values.contains { $0 > event.time }
            move(.finished)
            if before != .finished {
                change = .finished(session, duration: event.time.timeIntervalSince(session.turnStarted ?? session.started))
            }
            session.turnStarted = nil
        case .stopFailure:
            session.toolRunning = false
            session.action = nil
            session.tool = nil
            session.detail = event.message ?? event.summary
            session.subagents.removeAll()
            move(.failed)
            if before != .failed { change = .failed(session) }
            session.turnStarted = nil
        case .subagentStart:
            if let agent = event.agentID { session.subagents[agent] = event.time }
            if !session.phase.needsYou { move(.working) }
        case .subagentStop:
            if let agent = event.agentID { session.subagents[agent] = nil }
        case .preCompact:
            session.action = .compacting
            if !session.phase.needsYou && session.phase != .working {
                session.compactedFrom = session.phase == .ended ? .init(phase: .ready, since: event.time, outcome: nil)
                    : .init(phase: session.phase, since: session.phaseSince, outcome: session.lastOutcome)
                session.turnStarted = event.time
                move(.working)
            }
        case .postCompact:
            if session.action == .compacting { session.action = .thinking }
        case .sessionEnd:
            session.toolRunning = false
            session.subagents.removeAll()
            // A turn's outcome outlives its process, as with `claude -p`.
            if session.phase.isOutcome { session.closed = true } else { move(.ended) }
        case .other:
            break
        }
        sessions[session.id] = session
        return change
    }

    /// Takes in what was saved while Bento was away, and drops what has ended since.
    mutating func replay(_ events: [AgentHookEvent], now: Date, alive: (Int32) -> Bool) {
        events.forEach { apply($0) }
        prune(now: now, alive: alive)
    }

    private static func notification(_ event: AgentHookEvent, session: inout AgentSession,
                                     before: AgentSessionPhase) -> AgentSessionChange? {
        func move(_ phase: AgentSessionPhase) {
            if session.phase != phase { session.phaseSince = event.time }
            session.phase = phase
        }
        switch event.notificationType {
        case "permission_prompt":
            guard session.phase != .waitingPermission else { return nil }
            // The PermissionRequest hook says more; this message names the
            // tool when that hook did not run: "…permission to use Bash".
            let named = event.message.flatMap { message -> String? in
                guard let range = message.range(of: "to use ") else { return nil }
                return String(message[range.upperBound...]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            }
            session.tool = named ?? session.action?.tool ?? session.tool
            session.detail = session.action.map { $0.detail.isEmpty ? $0.text() : $0.detail } ?? event.message
            move(.waitingPermission)
            return .needsPermission(session)
        case "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input":
            guard session.phase != .waitingInput else { return nil }
            session.detail = event.message
            move(.waitingInput)
            return .needsInput(session)
        case "idle_prompt":
            // Claude Code says this a minute after a turn ends; a finished
            // turn already says the same. Only a turn that never reported
            // its end becomes a wait. A permission turned down ends the turn
            // with no other word.
            if session.phase == .waitingPermission {
                session.endTurn()
                move(.ready)
            }
            guard session.phase == .working else { return nil }
            session.toolRunning = false
            session.action = nil
            session.detail = event.message
            move(.waitingInput)
            return before == .waitingInput ? nil : .needsInput(session)
        case "elicitation_complete", "elicitation_response":
            if session.phase == .waitingInput {
                session.detail = nil
                session.action = .thinking
                move(.working)
            }
            return nil
        default:
            return nil
        }
    }

    /// Process details only fill in: a later event from a subagent's shell
    /// knows no less than the first.
    private func merge(_ context: AgentHookContext, into session: inout AgentSession) {
        if !context.env.isEmpty { session.context.env.merge(context.env) { _, new in new } }
        if !context.processes.isEmpty { session.context.processes = context.processes }
        if let cwd = context.cwd { session.context.cwd = cwd }
        if let git = context.git { session.context.git = git }
    }

    // MARK: Housekeeping

    /// Ends sessions whose process is gone, quiets ones silent too long, and
    /// forgets old ones. `alive` answers for a process identifier.
    mutating func prune(now: Date, alive: (Int32) -> Bool) {
        for (id, var session) in sessions {
            let silent = now.timeIntervalSince(session.lastEvent)
            if session.hasBackgroundWork, session.background.values.allSatisfy({ $0 <= now }) {
                session.hasBackgroundWork = false
                sessions[id] = session
            }
            if session.phase == .ended {
                if now.timeIntervalSince(session.phaseSince) > Self.endedRetention { sessions[id] = nil }
                continue
            }
            if session.closed {
                if now.timeIntervalSince(session.phaseSince) > AgentSessionList.recentWindow { sessions[id] = nil }
                continue
            }
            if let pid = session.context.agentPID, !alive(pid) {
                if session.phase.isOutcome {
                    session.closed = true
                    sessions[id] = session
                    continue
                }
                session.phase = .ended
                session.phaseSince = now
                session.toolRunning = false
                sessions[id] = session
                continue
            }
            if session.context.agentPID == nil, silent > Self.silentRetention {
                sessions[id] = nil
                continue
            }
            if session.phase == .working, silent > (session.toolRunning ? Self.staleTool : Self.staleWorking) {
                session.phase = .ready
                session.phaseSince = now
                session.action = nil
                session.toolRunning = false
                session.turnStarted = nil
                sessions[id] = session
            }
        }
    }

    /// Sessions working or waiting, quiet long enough that an interruption, which no
    /// hook reports, may explain it.
    func quietSessions(now: Date) -> [AgentSession] {
        sessions.values.filter { session in
            (session.phase == .working || session.phase.needsYou) && session.transcriptPath != nil
                && now.timeIntervalSince(session.lastEvent) >= Self.quietCheck
                && now.timeIntervalSince(session.lastQuietCheck ?? .distantPast) >= Self.quietCheck
        }
    }

    mutating func noteQuietCheck(_ id: String, at now: Date, interrupted: Bool) {
        guard var session = sessions[id] else { return }
        session.lastQuietCheck = now
        if interrupted, session.phase == .working || session.phase.needsYou {
            session.phase = .interrupted
            session.phaseSince = now
            session.lastOutcome = now
            session.endTurn()
        }
        sessions[id] = session
    }

    mutating func dismiss(_ id: String) {
        sessions[id]?.dismissed = true
    }

    mutating func remove(_ id: String) {
        sessions[id] = nil
    }
}

/// Reads the end of a transcript for what no hook says: a turn the person
/// interrupted.
enum AgentTranscriptTail {
    static let byteLimit = 64 * 1024

    static func read(_ path: String, limit: Int = byteLimit) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        try? handle.seek(toOffset: size > UInt64(limit) ? size - UInt64(limit) : 0)
        return try? handle.readToEnd()
    }

    private static func entries(_ data: Data) -> [[String: Any]] {
        data.split(separator: UInt8(ascii: "\n")).compactMap {
            try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]
        }
    }

    /// Whether the conversation's last message is Claude Code's note that
    /// the person stopped the turn, written later than `after` when given.
    static func endsInterrupted(_ data: Data, after: Date? = nil) -> Bool {
        for entry in entries(data).reversed() {
            guard let type = entry["type"] as? String, type == "user" || type == "assistant" else { continue }
            guard type == "user", let message = entry["message"] as? [String: Any] else { return false }
            let texts: [String]
            if let content = message["content"] as? String {
                texts = [content]
            } else if let parts = message["content"] as? [[String: Any]] {
                texts = parts.compactMap { $0["text"] as? String }
                    + parts.compactMap { ($0["content"] as? String) }
            } else {
                texts = []
            }
            guard texts.contains(where: { $0.contains("[Request interrupted by user") }) else { return false }
            guard let after else { return true }
            return (entry["timestamp"] as? String).flatMap(AgentTimestamp.parse).map { $0 > after } ?? false
        }
        return false
    }
}
