// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The AI page's list of checkouts with work nobody has looked at yet.
struct ReviewQueueCard: View {
    let content: ReviewCardContent
    var checking = false
    /// Nil in snapshots, which draw a state without running anything.
    var queue: ReviewQueue?
    @ObservedObject private var l10n = L10n.shared

    private var text: ReviewQueueStrings { ReviewQueueStrings.language(l10n.language) }

    var body: some View {
        NotchAgentCardChrome {
            VStack(alignment: .leading, spacing: 7) {
                NotchAgentCardHeader(title: text.title, symbol: NotchAgentCard.review.symbol) {
                    HStack(spacing: 6) {
                        if content.total > 0 {
                            Text("\(content.total)")
                                .font(.system(size: 9.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        Button { queue?.open(asked: true) } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.5))
                                .opacity(checking ? 0 : 1)
                                .overlay { if checking { ProgressView().controlSize(.mini).scaleEffect(0.7) } }
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(checking)
                        .help(text.refresh)
                        .accessibilityLabel(text.refresh)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if let message = content.message { line(message) }
                    VStack(spacing: ReviewCardContent.rowSpacing) {
                        ForEach(content.rows) { ReviewQueueRow(row: $0, text: text, queue: queue) }
                    }
                    if let footer = content.footer { footerButton(footer) }
                }
                .padding(.horizontal, -6)
            }
        }
    }

    private func line(_ message: ReviewCardContent.Message) -> some View {
        let words: String
        let symbol: String
        switch message {
        case .checking(let count): (words, symbol) = (text.checking(count), "clock")
        case .caughtUp: (words, symbol) = (text.caughtUp, "checkmark.circle")
        case .needsGit: (words, symbol) = (text.needsGit, "exclamationmark.triangle")
        }
        return HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 10, weight: .medium)).frame(width: 18)
            Text(words).font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(message == .needsGit ? Color.orange : Color.white.opacity(0.55))
        .padding(.horizontal, 6)
        .frame(height: ReviewCardContent.lineHeight)
        .help(words)
        .accessibilityElement(children: .combine)
    }

    private func footerButton(_ footer: ReviewCardContent.Footer) -> some View {
        let title: String
        switch footer {
        case .showAll(let count): title = text.showAll(count)
        case .more(let count): title = text.more(count)
        case .older(let count): title = text.older(count)
        case .showLess: title = text.showLess
        }
        return Button {
            switch footer {
            case .showAll: queue?.expanded = true
            case .more: queue?.open(asked: true)
            case .older:
                queue?.expanded = true
                queue?.open(asked: true, older: true)
            case .showLess: queue?.collapse()
            }
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                // In line with the rows' text, past their marks.
                .padding(.leading, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: ReviewCardContent.lineHeight, alignment: .bottom)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(checking && footer != .showLess)
    }
}

struct ReviewQueueRow: View {
    let row: ReviewRow
    let text: ReviewQueueStrings
    var queue: ReviewQueue?
    @State var hovering = false
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 8) {
            NotchAgentGlyph(provider: row.provider, size: 10, working: row.working).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(row.project)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .truncationMode(.middle)
                    if let branch = row.branch {
                        HStack(spacing: 2.5) {
                            Image(systemName: row.linked ? "square.stack.3d.up" : "arrow.triangle.branch").imageScale(.small)
                            Text(branch).truncationMode(.middle)
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.45))
                    }
                }
                Text(text.summary(row))
                    .font(.system(size: 10))
                    .foregroundStyle(row.problem == nil ? Color.white.opacity(0.55) : Color.orange.opacity(0.9))
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if hovering { buttons } else { state }
        }
        .padding(.horizontal, 6)
        .frame(height: ReviewCardContent.rowHeight)
        .background(.white.opacity(hovering ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture { queue?.openEditor(row) }
        .onHover { hovering = $0 }
        .help(row.problem == .noAccess ? text.noAccessHelp : (row.root as NSString).abbreviatingWithTildeInPath)
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { queue?.openEditor(row) }
        .accessibilityActions { menu }
    }

    @ViewBuilder private var state: some View {
        if row.working {
            HStack(spacing: 4) {
                NotchAgentPulse(tint: row.provider.tint, size: 5)
                Text(text.working)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(row.provider.tint)
            }
            .fixedSize()
        } else {
            Text(row.changed.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated).locale(locale)))
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.4))
                .fixedSize()
        }
    }

    private var buttons: some View {
        HStack(spacing: 4) {
            if row.sessionID != nil {
                button("arrow.up.forward.app", text.session) { queue?.openSession(row) }
            }
            if let editor = ReviewApps.editor {
                button("chevron.left.forwardslash.chevron.right", text.openIn(editor.name)) { queue?.openEditor(row) }
            }
            button("terminal", text.openTerminal) { queue?.openTerminal(row) }
            button("eye.slash", text.ignore) { queue?.setIgnored(true, root: row.root) }
        }
    }

    private func button(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 22, height: 22)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    @ViewBuilder private var menu: some View {
        if row.sessionID != nil { Button(text.session) { queue?.openSession(row) } }
        if let editor = ReviewApps.editor { Button(text.openIn(editor.name)) { queue?.openEditor(row) } }
        Button(text.openTerminal) { queue?.openTerminal(row) }
        Button(text.finder) { queue?.showInFinder(row) }
        Button(text.ignore) { queue?.setIgnored(true, root: row.root) }
    }
}

/// Under the AI page's settings: what the list is, and the ignored folders.
struct ReviewQueueSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var queue = ReviewQueue.shared
    /// Set only by snapshots.
    var previewIgnored: [String]?

    private var text: ReviewQueueStrings { ReviewQueueStrings.language(l10n.language) }

    var body: some View {
        let ignored = previewIgnored ?? queue.list.checkouts.filter(\.ignored).map(\.root).sorted()
        VStack(alignment: .leading, spacing: 14) {
            Text(text.title).font(.subheadline.weight(.medium))
            Text(text.settingsNote).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(text.ignoredTitle).font(.subheadline.weight(.medium)).padding(.top, 4)
            if ignored.isEmpty {
                Text(text.ignoredNone).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(ignored, id: \.self) { root in
                HStack(spacing: 12) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26, height: 26)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text((root as NSString).lastPathComponent)
                        Text((root as NSString).abbreviatingWithTildeInPath)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                    Spacer(minLength: 12)
                    Button(text.stopIgnoring) { queue.setIgnored(false, root: root) }
                }
            }
        }
        .onAppear { if previewIgnored == nil { queue.load() } }
    }
}
