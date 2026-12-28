// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// What AI Usage's menu bar item shows (`agentUsage.pin`).
enum AgentUsagePin: String, CaseIterable, Identifiable {
    case off, both, codex, claude, closest

    var id: Self { self }
    var title: String {
        switch self {
        case .off: return "Off"
        case .both: return "Codex and Claude"
        case .codex: return "Codex"
        case .claude: return "Claude"
        case .closest: return "Closest to Its Limit"
        }
    }
    var providers: [AgentProvider] {
        switch self {
        case .off: return []
        case .both, .closest: return [.codex, .claude]
        case .codex: return [.codex]
        case .claude: return [.claude]
        }
    }

    /// The choices the item's right-click menu offers; the current one is ticked.
    static func menu(pin: Self, enabled: [AgentProvider]) -> [(pin: Self, isCurrent: Bool)] {
        let shown = pin.providers.filter(enabled.contains)
        let offered = allCases.filter { $0 != .off && $0.providers.allSatisfy(enabled.contains) }
        let current = offered.contains(pin) ? pin : offered.first { $0.providers == shown }
        return offered.map { ($0, $0 == current) }
    }

    /// The pinned providers worth a place: those with a reading or ever used
    /// on this Mac. One always stays, so the item can be clicked.
    static func shownProviders(pinned: [AgentProvider], hasLimit: Set<AgentProvider>,
                               seen: Set<AgentProvider>) -> [AgentProvider] {
        let shown = pinned.filter { hasLimit.contains($0) || seen.contains($0) }
        return shown.isEmpty ? Array(pinned.prefix(1)) : shown
    }

    /// The provider with the least left. A tie keeps the fixed order, so the item doesn't flip.
    static func closest(_ providers: [AgentProvider], used: [AgentProvider: Double]) -> AgentProvider? {
        providers.reduce(providers.first) { best, next in
            guard let best else { return next }
            return (used[next] ?? -1) > (used[best] ?? -1) ? next : best
        }
    }
}
