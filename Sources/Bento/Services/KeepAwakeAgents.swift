// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// A Claude or Codex turn running now, as the Keep Awake rule sees it.
struct AgentWork: Equatable {
    let provider: AgentProvider
    let project: String
    let since: Date
}

/// Which agent work keeps the Mac awake. The session list decides what still
/// works: it ends turns whose process is gone and drops silent ones.
enum KeepAwakeAgents {
    static let symbol = "sparkles"
    static let agents: [AgentProvider] = [.claude, .codex]
    static let graceChoices = [1, 2, 5, 10, 15]

    static func sanitizedGrace(_ minutes: Int) -> Int {
        graceChoices.contains(minutes) ? minutes : 5
    }

    /// The agents the rule follows; empty while it is off or cannot follow any.
    static func tracked(in defaults: UserDefaults = .standard) -> [AgentProvider] {
        guard AppFeature.keepAwake.isAvailable(in: defaults), defaults.bool(forKey: DefaultsKey.keepAwakeAgents) else { return [] }
        return NotchAgentSupport.providers(in: defaults).filter(agents.contains)
    }

    /// Muted projects count, since muting only silences their alerts. So does a
    /// delegated session whose thread is unknown, which the list leaves out,
    /// and a finished turn waiting for a command it left running.
    static func working(rows: [AgentSessionRow], sessions: [AgentSession], live: [AgentLiveSession],
                        in defaults: UserDefaults = .standard) -> [AgentWork] {
        let followed = tracked(in: defaults)
        guard !followed.isEmpty else { return [] }
        let children = sessions.filter {
            $0.isDelegate && $0.phase == .working && AgentSessionList.parent(of: $0, among: sessions, live: live) == nil
        }
        let background = sessions.filter { $0.phase == .finished && !$0.closed && $0.backgroundUntil != nil }
        return (rows.filter { $0.group == .working }.map { AgentWork(provider: $0.provider, project: $0.project, since: $0.since) }
            + (children + background).map { AgentWork(provider: $0.provider, project: $0.project, since: $0.turnStarted ?? $0.phaseSince) })
            .filter { followed.contains($0.provider) }
            .sorted { ($0.since, $0.project) < ($1.since, $1.project) }
    }
}

extension KeepAwakeManager {
    /// Why an automatic session runs.
    var automationStatus: String {
        FeatureStrings.keepAwakeAutomation(L10n.shared.language)
            .activeStatus(for: activeAutomationConditions, waitingForPower: waitingForPower,
                          waitingForAgents: waitingFor.contains(.agents), agents: workingAgents)
    }
}
