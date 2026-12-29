// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// One line on the island: a session from its hooks, its log, or both.
struct AgentSessionRow: Identifiable, Equatable {
    enum Group: Int, CaseIterable, Comparable {
        case needsYou, working, finished
        static func < (lhs: Group, rhs: Group) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let id: String
    /// The hook session behind the row, which knows where to jump.
    var sessionID: String?
    var provider: AgentProvider
    var project: String
    var projectPath: String?
    var branch: String?
    var isWorktree = false
    var title: String?
    var phase: AgentSessionPhase
    var group: Group
    /// The state or the current action, ready to show.
    var line: String
    var symbol: String
    /// What the row's clock counts from: the turn while working, the wait
    /// while it needs the person, the end once finished.
    var since: Date
    var subagents = 0
    /// A subagent or delegated child, not the session itself, needs the person.
    var childNeedsYou = false
    var model: String = ""
    var tokens = AgentTokens()
    var cost: Double = 0
    var muted = false
    /// The tool a permission is for, for the alert.
    var tool: String?
    /// The app the session runs in, when it is one the island names.
    var app: AgentSourceApp?

    var markSource: AgentMarkSource { AgentMarkSource(provider: provider, app: app) }

    var canDismiss: Bool { group == .finished }
    /// A row known only from logs has nowhere to go back to.
    var canJump: Bool { sessionID != nil || projectPath != nil }
}

enum AgentSessionList {
    /// Finished turns stay listed this long unless dismissed.
    static let recentWindow: TimeInterval = 2 * 3600

    /// Whether a log's live turn is this hook session's: the same
    /// transcript, or a subagent's transcript inside the session's folder.
    static func matches(_ live: AgentLiveSession, _ session: AgentSession) -> Bool {
        guard live.provider == session.provider else { return false }
        if let path = session.transcriptPath, standardized(live.id) == standardized(path) { return true }
        let name = (live.id as NSString).lastPathComponent
        return name == session.id + ".jsonl" || live.id.contains("/\(session.id)/")
    }

    private static func standardized(_ path: String) -> String {
        var path = (path as NSString).standardizingPath
        if path.hasPrefix("/private/") { path.removeFirst("/private".count) }
        return path
    }

    /// The person's thread a delegated child works for. T3 Code does not say
    /// which thread delegated, so it is only known when exactly one T3 Code
    /// thread runs in the child's project and no other agent works there,
    /// since a Codex thread can delegate to Claude too; otherwise nil.
    static func parent(of child: AgentSession, among sessions: [AgentSession],
                       live: [AgentLiveSession] = []) -> AgentSession? {
        let folder = child.cwd.map(AgentLogParser.projectName)
        guard !live.contains(where: { $0.provider != child.provider && ($0.project == child.project || $0.project == folder) })
        else { return nil }
        let candidates = sessions.filter {
            !$0.isDelegate && $0.id != child.id && $0.phase != .ended && !$0.closed && $0.context.t3ThreadID != nil
                && $0.projectPath == child.projectPath
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// `apps` names the app each log says it was written by, by log path.
    static func rows(sessions: [AgentSession], live: [AgentLiveSession], now: Date,
                     muted: Set<String> = [], apps: [String: AgentSourceApp] = [:],
                     strings: AgentSessionStrings = FeatureStrings.agentSessions) -> [AgentSessionRow] {
        let all = sessions
        var children: [String: [AgentSession]] = [:]
        var mains: [AgentSession] = []
        var orphans: [AgentSession] = []
        for session in all {
            if session.isDelegate {
                guard session.phase != .ended else { continue }
                if let parent = parent(of: session, among: all, live: live) {
                    children[parent.id, default: []].append(session)
                } else if session.phase.needsYou {
                    // A child whose thread is unknown shows only while it
                    // waits on the person, marked as a subagent.
                    orphans.append(session)
                }
            } else {
                mains.append(session)
            }
        }
        var rows: [AgentSessionRow] = []
        var claimed = Set<String>()
        // Every log turn a hook session accounts for, children included, so
        // none of them shows again as a session of its own.
        for session in all {
            for turn in live where matches(turn, session) { claimed.insert(turn.id) }
        }
        for session in mains {
            let kids = children[session.id] ?? []
            guard var row = row(for: session, children: kids, now: now, strings: strings) else { continue }
            let turn = live.first(where: { matches($0, session) })
            if let turn {
                row.model = turn.model
                row.tokens = turn.tokens
                row.cost = turn.cost
            }
            row.app = session.app ?? turn.flatMap { apps[$0.id] } ?? session.transcriptPath.flatMap { apps[$0] }
            row.muted = isMuted(row, in: muted)
            rows.append(row)
        }
        for session in orphans {
            guard var row = row(for: session, children: [], now: now, strings: strings) else { continue }
            row.line = strings.subagentNeedsYou + " · " + row.line
            row.app = session.app
            row.muted = isMuted(row, in: muted)
            rows.append(row)
        }
        for turn in live where !claimed.contains(turn.id) {
            var row = AgentSessionRow(id: "log:" + turn.id, sessionID: nil, provider: turn.provider,
                                      project: turn.project.isEmpty ? turn.provider.displayName : turn.project,
                                      projectPath: nil, phase: .working, group: .working,
                                      line: strings.working, symbol: "ellipsis", since: turn.started)
            row.model = turn.model
            row.tokens = turn.tokens
            row.cost = turn.cost
            row.app = apps[turn.id]
            row.muted = isMuted(row, in: muted)
            rows.append(row)
        }
        return sorted(rows)
    }

    static func isMuted(_ row: AgentSessionRow, in muted: Set<String>) -> Bool {
        if let path = row.projectPath, muted.contains(path) { return true }
        return muted.contains(row.project)
    }

    private static func row(for session: AgentSession, children: [AgentSession], now: Date,
                            strings: AgentSessionStrings) -> AgentSessionRow? {
        let child = children.max { $0.phase.urgency < $1.phase.urgency }
        let childNeedsYou = child?.phase.needsYou == true && !session.phase.needsYou
        let childWorks = children.contains { $0.phase == .working }
        let running = session.subagents.count + children.filter { $0.phase == .working || $0.phase.needsYou }.count
        var phase = session.phase
        if childNeedsYou, let child { phase = child.phase }
        if !phase.needsYou, phase != .working, childWorks { phase = .working }

        let group: AgentSessionRow.Group
        switch phase {
        case .waitingPermission, .waitingInput: group = .needsYou
        case .working: group = .working
        case .finished, .failed, .interrupted:
            guard !session.dismissed, now.timeIntervalSince(session.phaseSince) < recentWindow else { return nil }
            group = .finished
        case .ready, .ended: return nil
        }

        let source = childNeedsYou ? child! : session
        let line: String
        let symbol: String
        switch phase {
        case .waitingPermission:
            let what = [source.tool, source.detail].compactMap { $0 }.filter { !$0.isEmpty }
            let base = childNeedsYou ? strings.subagentNeedsYou : strings.needsPermission
            line = what.isEmpty ? base : base + " · " + what.joined(separator: ": ")
            symbol = "hand.raised.fill"
        case .waitingInput:
            line = childNeedsYou ? strings.subagentNeedsYou + (source.detail.map { " · " + $0 } ?? "")
                : source.detail ?? strings.waitingForInput
            symbol = source.action?.kind == .plan ? "list.bullet.clipboard" : "questionmark.bubble.fill"
        case .working:
            let action = session.phase == .working ? session.action : child?.action
            line = action?.text(strings) ?? strings.thinking
            symbol = action?.symbol ?? "ellipsis"
        case .finished:
            line = session.detail ?? strings.done
            symbol = "checkmark.circle.fill"
        case .failed:
            line = session.detail.map { strings.failed + " · " + $0 } ?? strings.failed
            symbol = "exclamationmark.octagon.fill"
        case .interrupted:
            line = strings.interrupted
            symbol = "stop.circle"
        case .ready, .ended:
            return nil
        }
        let since: Date
        switch group {
        case .needsYou: since = source.phaseSince
        case .working: since = session.turnStarted ?? child?.turnStarted ?? session.phaseSince
        case .finished: since = session.phaseSince
        }
        var row = AgentSessionRow(id: session.id, sessionID: session.id, provider: session.provider,
                                  project: session.project, projectPath: session.projectPath, branch: session.branch,
                                  isWorktree: session.isWorktree, title: session.title, phase: phase, group: group,
                                  line: line, symbol: symbol, since: since, subagents: running,
                                  childNeedsYou: childNeedsYou)
        row.tool = source.tool
        return row
    }

    /// Longest waits first, then the longest-running work, then the latest
    /// finishes; ties keep a steady order by name.
    static func sorted(_ rows: [AgentSessionRow]) -> [AgentSessionRow] {
        rows.sorted { lhs, rhs in
            if lhs.group != rhs.group { return lhs.group < rhs.group }
            if lhs.since != rhs.since { return lhs.group == .finished ? lhs.since > rhs.since : lhs.since < rhs.since }
            return lhs.id < rhs.id
        }
    }

    static func count(_ rows: [AgentSessionRow], in group: AgentSessionRow.Group) -> Int {
        rows.filter { $0.group == group }.count
    }
}
