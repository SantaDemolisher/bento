// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

extension FeatureStrings {
    struct DuplicateMenuBarStrings {
        let title = "Remove duplicate menu bar icons?"
        let detail = "Bento can replace these Apple icons. You can turn them off in System Settings."
        let cannotCheck = "Bento can’t check which icons are showing."
        let cannotCheckAll = "Bento can’t check every icon."
        let empty = "No duplicate Apple icons are showing."
        let restore = "You can turn them back on in the same place."
        let openSettings = "Open System Settings"
    }

    static func duplicateMenuBar(_ language: AppLanguage) -> DuplicateMenuBarStrings { .init() }
}

struct DuplicateMenuBarReviewCard: View {
    typealias Review = DuplicateMenuBarReview
    @ObservedObject private var l10n = L10n.shared
    @State private var review = Review()
    @State private var fallback: String?
    @State private var active = NSApp.isActive

    var visible = true
    var compact = false
    var fixture: Review? = nil
    var fallbackFixture: String? = nil
    var observe: @MainActor ([Review.Icon]) async -> [Review.Icon: Review.Visibility] = DuplicateMenuBarObservation.read
    var open: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    private var text: FeatureStrings.DuplicateMenuBarStrings { FeatureStrings.duplicateMenuBar(l10n.language) }
    private var page: Review.SettingsPage { .init(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) }

    var body: some View {
        let state = fixture ?? review
        Group {
            if !state.eligible.isEmpty {
                if state.rows.isEmpty && !state.cannotCheck {
                    if !compact { Text(text.empty).font(.callout).foregroundStyle(.secondary) }
                } else if compact {
                    content(state)
                        .padding(12)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                } else {
                    SettingsCard { content(state) }
                }
            }
        }
        .task(id: visible && active) {
            guard visible, active, fixture == nil else { return }
            let eligible = Review.Icon.eligibleIcons()
            let current = await observe(eligible)
            guard !Task.isCancelled else { return }
            review.eligible = eligible
            review.update(current)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in active = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in active = false }
    }

    private func content(_ state: Review) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text.title).font(.headline).accessibilityAddTraits(.isHeader)
            if state.hasShowingIcons || state.observation.isEmpty {
                Text(text.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if state.cannotCheck {
                note(state.rows.contains { state.status(for: $0) != nil } ? text.cannotCheckAll : text.cannotCheck)
            }
            if compact {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    rows(state)
                }
            } else {
                rows(state)
            }
            if state.hasShowingIcons || state.cannotCheck {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { settingsButton; note(text.restore) }
                    VStack(alignment: .leading, spacing: 5) { settingsButton; note(text.restore) }
                }
            }
            if let fallback = fallbackFixture ?? fallback { note(fallback) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rows(_ state: Review) -> some View {
        ForEach(state.rows) { icon in
            HStack(spacing: 8) {
                PanelIconChip(symbol: icon.section.symbolName, tint: icon.section.accent, size: 19)
                    .accessibilityHidden(true)
                Text(icon.title).font(.callout)
                Spacer(minLength: 4)
                if let status = state.status(for: icon) {
                    StatusPill(status: status == .showing ? .notAsked : .granted, label: status.rawValue)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var settingsButton: some View {
        Button(text.openSettings) {
            guard fixture == nil else { return }
            fallback = page.open(using: open)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
    }

    private func note(_ content: String) -> some View {
        Text(content).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
