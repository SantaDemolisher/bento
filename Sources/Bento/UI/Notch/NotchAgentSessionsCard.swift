// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The Now card while agents run: every session, grouped as needing the
/// person, working, and recently finished. A row jumps to its session.
struct NotchAgentSessionsCard: View {
    let rows: [AgentSessionRow]
    let title: String
    var center: AgentSessionCenter? = .shared
    @ObservedObject private var l10n = L10n.shared

    private var text: AgentSessionStrings { AgentSessionStrings.language(l10n.language) }

    var body: some View {
        let sections = AgentSessionLayout.sections(rows)
        let working = rows.first { $0.group == .working }
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 7) {
                NotchAgentCardHeader(title: title, symbol: NotchAgentCard.live.symbol,
                                     tint: working?.provider.tint ?? .secondary) {
                    if let working { NotchAgentPulse(tint: working.provider.tint, size: 5) }
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: AgentSessionLayout.groupSpacing) {
                        ForEach(sections) { section in
                            group(section, now: context.date)
                        }
                    }
                }
                .padding(.horizontal, -6)
            }
        }
    }

    private func group(_ section: AgentSessionLayout.Section, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(label(section.group).uppercased())
                    .tracking(0.4)
                Text("\(section.rows.count + section.hidden)")
                    .monospacedDigit()
                    .opacity(0.7)
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(section.group == .needsYou ? Color.orange : Color.white.opacity(0.5))
            .padding(.horizontal, 6)
            .frame(height: AgentSessionLayout.labelHeight, alignment: .leading)
            .padding(.bottom, AgentSessionLayout.labelGap)
            VStack(alignment: .leading, spacing: AgentSessionLayout.rowSpacing) {
                ForEach(section.rows) { row in
                    NotchAgentSessionRow(row: row, now: now, text: text, center: center)
                }
            }
            if section.hidden > 0 {
                Text(text.moreSessions(section.hidden))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .frame(height: AgentSessionLayout.moreHeight, alignment: .bottomLeading)
            }
        }
    }

    private func label(_ group: AgentSessionRow.Group) -> String {
        switch group {
        case .needsYou: return text.needsYou
        case .working: return text.working
        case .finished: return text.finished
        }
    }
}

struct NotchAgentSessionRow: View {
    let row: AgentSessionRow
    let now: Date
    let text: AgentSessionStrings
    var center: AgentSessionCenter?
    @State private var hovering = false
    @Environment(\.locale) private var locale

    private var accent: Color {
        switch row.group {
        case .needsYou: return .orange
        case .working: return row.provider.tint
        case .finished: return .secondary
        }
    }

    var body: some View {
        if row.canJump {
            Button { center?.jump(row) } label: { content }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help(tooltip)
                .contextMenu {
                    Button(text.jump) { center?.jump(row) }
                    if row.canDismiss { Button(text.dismiss) { center?.dismiss(row) } }
                    Button(row.muted ? text.unmuteProject : text.muteProject) { center?.setMuted(!row.muted, row: row) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(text.jump)
        } else {
            // Known only from logs: nowhere to go back to, so not a button.
            content
                .help(tooltip)
                .accessibilityElement(children: .combine)
        }
    }

    private var urgent: Bool { row.group == .needsYou }

    private var content: some View {
        HStack(spacing: 8) {
            mark.frame(width: urgent ? 22 : 18, height: urgent ? 22 : 18)
            if row.group == .finished {
                // A recent finish takes one quiet line: what, then how it ended.
                HStack(spacing: 6) {
                    title
                    Text(row.line)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    clock
                }
            } else {
                VStack(alignment: .leading, spacing: urgent ? 3 : 2) {
                    HStack(spacing: 5) {
                        title
                        if row.app != nil {
                            // Which app the session runs in, like T3 Code or Antigravity.
                            Text(row.markSource.displayName)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        if let branch = row.branch {
                            Label(branch, systemImage: row.isWorktree ? "square.stack.3d.up" : "arrow.triangle.branch")
                                .labelStyle(NotchSessionInlineLabel())
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.45))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if row.muted {
                            Image(systemName: "bell.slash.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                        Spacer(minLength: 4)
                        clock
                    }
                    HStack(spacing: 5) {
                        Text(row.line)
                            .font(.system(size: urgent ? 11 : 10, weight: urgent ? .medium : .regular))
                            .foregroundStyle(urgent ? Color.orange.opacity(0.95) : Color.white.opacity(0.55))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        if row.subagents > 0 {
                            Label("\(row.subagents)", systemImage: "person.2.fill")
                                .labelStyle(NotchSessionInlineLabel())
                                .font(.system(size: 9, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.5))
                                .help(text.subagents(row.subagents))
                        }
                    }
                }
            }
            if row.canDismiss {
                Button { center?.dismiss(row) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white.opacity(hovering ? 0.75 : 0.35))
                        .frame(width: 16, height: 16)
                        .background(.white.opacity(hovering ? 0.12 : 0.06), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(text.dismiss)
                .accessibilityLabel(text.dismiss)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: AgentSessionLayout.rowHeight(row.group))
        .background(background, in: RoundedRectangle(cornerRadius: urgent ? 11 : 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: urgent ? 11 : 8, style: .continuous))
    }

    private var title: some View {
        Text(row.project)
            .font(.system(size: urgent ? 12 : 11, weight: .semibold))
            .foregroundStyle(.white.opacity(row.group == .finished ? 0.75 : 0.95))
            .lineLimit(1)
            .truncationMode(.middle)
            .layoutPriority(1)
    }

    private var background: Color {
        if hovering { return .white.opacity(0.09) }
        return row.group == .needsYou ? Color.orange.opacity(0.11) : .clear
    }

    @ViewBuilder private var mark: some View {
        switch row.group {
        case .needsYou:
            Image(systemName: row.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 22, height: 22)
                .background(Color.orange.opacity(0.2), in: Circle())
        case .working:
            NotchAgentGlyph(source: row.markSource, size: 10)
        case .finished:
            Image(systemName: row.symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(row.phase == .failed ? Color.red.opacity(0.85)
                                 : row.phase == .finished ? Color.green.opacity(0.8) : Color.white.opacity(0.4))
        }
    }

    @ViewBuilder private var clock: some View {
        if row.group == .finished {
            Text(row.since.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated).locale(locale)))
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.4))
                .lineLimit(1)
        } else {
            Text(AgentFormat.clock(now.timeIntervalSince(row.since)))
                .font(.system(size: urgent ? 12 : 11, weight: urgent ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(accent)
        }
    }

    private var tooltip: String {
        var parts = [row.title ?? row.project, row.markSource.displayName]
        if !row.model.isEmpty { parts.append(AgentPricing.displayName(row.model)) }
        if row.tokens.output > 0 { parts.append(AgentFormat.tokens(row.tokens.output) + " out") }
        if row.cost > 0 { parts.append(AgentFormat.cost(row.cost)) }
        return parts.joined(separator: " · ")
    }
}

/// An icon and text a little closer than a standard label.
private struct NotchSessionInlineLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2.5) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
