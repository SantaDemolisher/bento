// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/agent-sessions views for `--render-snapshots`. Only ws/agent-sessions edits this file.
extension SnapshotCatalog {
    @MainActor static var agentsessions: [Entry] {
        [
            Entry("agentsessions-card", width: 600, height: 560) {
                AnyView(AgentSessionSnapshotFixtures.island(AgentSessionSnapshotFixtures.rows))
            },
            Entry("agentsessions-card-two", width: 600, height: 200) {
                AnyView(AgentSessionSnapshotFixtures.island(Array(AgentSessionSnapshotFixtures.rows.prefix(2))))
            },
            Entry("agentsessions-strip", width: 360, height: 120) {
                AnyView(AgentSessionSnapshotFixtures.strips)
            },
            Entry("agentsessions-settings", width: 560, height: 760) {
                AnyView(AgentSessionSnapshotFixtures.settings(.installed))
            },
            Entry("agentsessions-settings-off", width: 560, height: 320) {
                AnyView(AgentSessionSnapshotFixtures.settings(.notInstalled))
            },
        ]
    }
}

@MainActor
enum AgentSessionSnapshotFixtures {
    static let now = Date()
    static let text = AgentSessionStrings.enUS

    static func action(_ tool: String, _ input: [String: Any]) -> String {
        text.action(AgentSessionAction.tool(tool, input: input, cwd: "/Users/dev/Code/bento"))
    }

    static var rows: [AgentSessionRow] {
        [
            AgentSessionRow(id: "a", sessionID: "a", provider: .claude, project: "Bento-ws", projectPath: "/Users/dev/Code/Bento-ws",
                            branch: "agent-sessions", isWorktree: true, phase: .waitingPermission, group: .needsYou,
                            line: text.needsPermission + " · Bash: swift build -c release", symbol: "hand.raised.fill",
                            since: now.addingTimeInterval(-42), subagents: 2, model: "claude-opus-5-5"),
            AgentSessionRow(id: "b", sessionID: "b", provider: .claude, project: "icedodo", projectPath: "/Users/dev/Code/icedodo",
                            branch: "main", phase: .waitingInput, group: .needsYou,
                            line: text.planReady, symbol: "list.bullet.clipboard", since: now.addingTimeInterval(-185)),
            AgentSessionRow(id: "c", sessionID: "c", provider: .claude, project: "Bento", projectPath: "/Users/dev/Code/Bento",
                            branch: "main", phase: .working, group: .working,
                            line: action("Edit", ["file_path": "/Users/dev/Code/Bento/Sources/NotchView.swift"]),
                            symbol: "pencil", since: now.addingTimeInterval(-754), subagents: 1, model: "claude-sonnet-5-5"),
            AgentSessionRow(id: "d", provider: .codex, project: "website", projectPath: "/Users/dev/Code/website",
                            branch: "redesign", phase: .working, group: .working,
                            line: text.working, symbol: "ellipsis", since: now.addingTimeInterval(-96)),
            AgentSessionRow(id: "e", sessionID: "e", provider: .claude, project: "notes-api", projectPath: "/Users/dev/Code/notes-api",
                            branch: "fix/auth-timeout", phase: .working, group: .working,
                            line: action("Bash", ["command": "npm test -- --runInBand auth"]),
                            symbol: "terminal", since: now.addingTimeInterval(-3_725), muted: true),
            AgentSessionRow(id: "f", sessionID: "f", provider: .claude, project: "dotfiles", projectPath: "/Users/dev/dotfiles",
                            branch: "main", phase: .finished, group: .finished,
                            line: "Added the zsh prompt and synced the Brewfile", symbol: "checkmark.circle.fill",
                            since: now.addingTimeInterval(-240)),
            AgentSessionRow(id: "g", sessionID: "g", provider: .claude, project: "ml-notebooks", projectPath: "/Users/dev/Code/ml-notebooks",
                            branch: "main", phase: .failed, group: .finished,
                            line: text.failed + " · rate limit", symbol: "exclamationmark.octagon.fill",
                            since: now.addingTimeInterval(-1_320)),
            AgentSessionRow(id: "h", sessionID: "h", provider: .claude, project: "Bento-ws", projectPath: "/Users/dev/Code/Bento-ws2",
                            branch: "launcher-speed", isWorktree: true, phase: .interrupted, group: .finished,
                            line: text.interrupted, symbol: "stop.circle", since: now.addingTimeInterval(-3_000)),
        ]
    }

    /// The card as the island's AI page shows it, black and always dark.
    static func island(_ rows: [AgentSessionRow]) -> some View {
        NotchAgentSessionsCard(rows: rows, title: text.sessionsCard, center: nil)
            .frame(width: 560, height: AgentSessionLayout.height(rows), alignment: .top)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.black)
            .environment(\.colorScheme, .dark)
    }

    /// The closed island: marks with a session count beside the camera, and
    /// the needs-you badge, or the plain reading once nobody waits.
    static var strips: some View {
        VStack(spacing: 14) {
            strip(providers: [.claude, .codex], sessions: 5, needsYou: 2)
            strip(providers: [.claude], sessions: 3, needsYou: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    static func strip(providers: [AgentProvider], sessions: Int, needsYou: Int) -> some View {
        strip(marks: providers.map { AgentMarkSource(provider: $0) }, sessions: sessions, needsYou: needsYou)
    }

    static func strip(marks: [AgentMarkSource], sessions: Int, needsYou: Int) -> some View {
        let providers = marks.map(\.provider)
        return HStack(spacing: 0) {
            HStack(spacing: 3) {
                NotchAgentGlyphRow(marks: marks, height: 18, availableWidth: 60 - NotchAgentSessionCount.width)
                NotchAgentSessionCount(count: sessions)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: 120)
            Group {
                if needsYou > 0 {
                    NotchAgentNeedsYouBadge(count: needsYou, height: 13)
                } else {
                    Text("12:34").font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .foregroundStyle(providers.first?.tint ?? .white)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(width: 300, height: 32)
        .background(NotchShape(attached: true, radius: 12).fill(.black))
        .environment(\.colorScheme, .dark)
    }

    static func settings(_ status: AgentHookInstaller.Status) -> some View {
        ScrollView {
            AgentSessionSettings(previewStatus: status,
                                 previewMuted: ["/Users/dev/Code/notes-api", "/Users/dev/Code/scratch"])
                .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
#endif
