// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/sourceapp views for `--render-snapshots`: sessions marked with the app
/// they run in. Only ws/sourceapp edits this file.
extension SnapshotCatalog {
    @MainActor static var sourceapp: [Entry] {
        [
            Entry("sourceapp-card", width: 600, height: 420) {
                AnyView(AgentSessionSnapshotFixtures.island(SourceAppSnapshotFixtures.rows))
            },
            Entry("sourceapp-strip", width: 360, height: 170) {
                AnyView(SourceAppSnapshotFixtures.strips)
            },
        ]
    }
}

@MainActor
enum SourceAppSnapshotFixtures {
    static let now = Date()
    static let text = AgentSessionStrings.enUS

    static var rows: [AgentSessionRow] {
        var rows = [
            AgentSessionRow(id: "a", sessionID: "a", provider: .claude, project: "Bento", projectPath: "/Users/dev/Code/Bento",
                            branch: "agent-source-app", phase: .waitingPermission, group: .needsYou,
                            line: text.needsPermission + " · Bash: ./build.sh --dev", symbol: "hand.raised.fill",
                            since: now.addingTimeInterval(-42)),
            AgentSessionRow(id: "b", sessionID: "b", provider: .claude, project: "icedodo", projectPath: "/Users/dev/Code/icedodo",
                            branch: "main", phase: .working, group: .working, line: "Editing LevelBuilder.swift",
                            symbol: "pencil", since: now.addingTimeInterval(-754)),
            AgentSessionRow(id: "c", provider: .codex, project: "website", projectPath: "/Users/dev/Code/website",
                            branch: "redesign", phase: .working, group: .working,
                            line: text.working, symbol: "ellipsis", since: now.addingTimeInterval(-96)),
            AgentSessionRow(id: "d", provider: .codex, project: "open-math", phase: .working, group: .working,
                            line: text.working, symbol: "ellipsis", since: now.addingTimeInterval(-1_300)),
            AgentSessionRow(id: "e", sessionID: "e", provider: .claude, project: "notes-api", projectPath: "/Users/dev/Code/notes-api",
                            branch: "fix/auth", phase: .working, group: .working, line: "Running npm test",
                            symbol: "terminal", since: now.addingTimeInterval(-3_725)),
            AgentSessionRow(id: "f", sessionID: "f", provider: .claude, project: "dotfiles", projectPath: "/Users/dev/dotfiles",
                            branch: "main", phase: .working, group: .working, line: "Thinking…",
                            symbol: "ellipsis", since: now.addingTimeInterval(-30)),
        ]
        rows[0].app = .t3Code
        rows[1].app = .claude
        rows[2].app = .t3Code
        rows[3].app = .codex
        rows[4].app = .antigravity
        return rows
    }

    static var strips: some View {
        VStack(spacing: 14) {
            AgentSessionSnapshotFixtures.strip(marks: AgentMarkSource.distinct(rows.map(\.markSource)), sessions: 6, needsYou: 1)
            AgentSessionSnapshotFixtures.strip(marks: [AgentMarkSource(provider: .claude, app: .t3Code)], sessions: 1, needsYou: 0)
            AgentSessionSnapshotFixtures.strip(marks: [AgentMarkSource(provider: .codex, app: .codex),
                                                       AgentMarkSource(provider: .claude, app: .claude)], sessions: 2, needsYou: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
#endif
