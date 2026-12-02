// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Launcher rows for agent sessions: one that opens the island's AI page,
/// and one per session the island lists, which jumps to it.
enum AgentSessionCommands {
    static func register() {
        LauncherCommands.register(id: "agent-sessions") { entries() }
    }

    static func entries() -> [CommandBarEntry] {
        guard NotchAgentSupport.sectionShows() else { return [] }
        let text = AgentSessionStrings.language(L10n.shared.language)
        var rows = [CommandBarEntry(id: "action.agentSessions.show", title: text.commandShow, subtitle: "Agents",
                                    keywords: "claude code codex sessions agents island notch waiting permission",
                                    icon: .symbol("sparkles.rectangle.stack")) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { NotchService.shared.open(.agents) }
        }]
        for row in AgentSessionCenter.shared.rows where row.group != .finished || row.sessionID != nil {
            rows.append(CommandBarEntry(id: "action.agentSessions.jump.\(row.id)",
                                        title: String(format: text.commandJump, row.project),
                                        subtitle: [row.provider.displayName, row.branch, row.line]
                                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                                        keywords: "agent session jump terminal \(row.provider.displayName.lowercased())",
                                        icon: .symbol(row.group == .needsYou ? "hand.raised.fill" : "arrow.up.forward.app")) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { AgentSessionCenter.shared.jump(row) }
            })
        }
        return rows
    }
}
