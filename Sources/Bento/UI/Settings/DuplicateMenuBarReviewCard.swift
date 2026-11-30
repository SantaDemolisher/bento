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
    /// What was seen is out of date once the person can change it elsewhere.
    @State private var current = false

    var visible = true
    var compact = false
    var fixture: Review? = nil
    var fallbackFixture: String? = nil
    var onCheck: (_ hasContent: Bool) -> Void = { _ in }

    private var text: FeatureStrings.DuplicateMenuBarStrings { FeatureStrings.duplicateMenuBar(l10n.language) }
    private var isCurrent: Bool { current || fixture != nil }
    private var page: Review.SettingsPage { .init(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) }

    var body: some View {
        let state = fixture ?? review
        // Not a Group: SwiftUI never runs a task on an empty one.
        VStack(alignment: .leading, spacing: 0) {
            if !state.eligible.isEmpty {
                if state.isEmpty {
                    if isCurrent, !compact { Text(text.empty).font(.callout).foregroundStyle(.secondary) }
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
            current = false
            guard visible, active, fixture == nil else { return }
            let eligible = await Review.Icon.eligibleIcons()
            let observation = await DuplicateMenuBarObservation.read(eligible)
            guard !Task.isCancelled else { return }
            review.eligible = eligible
            review.update(observation)
            current = true
            onCheck(!review.isEmpty)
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
            if isCurrent, state.cannotCheck {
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
                if isCurrent, let status = state.status(for: icon) {
                    StatusPill(status: status == .showing ? .notAsked : .granted, label: status.rawValue)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var settingsButton: some View {
        Button(text.openSettings) {
            guard fixture == nil else { return }
            fallback = page.open { NSWorkspace.shared.open($0) }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
    }

    private func note(_ content: String) -> some View {
        Text(content).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
