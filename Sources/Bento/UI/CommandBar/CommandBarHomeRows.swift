// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

// The launcher's fixed rows. Each says when it changed, so a key that only
// changes the results leaves them alone.

/// A row that stays built while it is folded away. Home's buttons were most
/// of the cost of opening the bar or clearing the field when they were made
/// again each time. Hidden inside a view of their own, they cost a key nothing.
struct CommandBarFoldingRow<Content: View & Equatable>: NSViewRepresentable {
    let content: Content
    let isFolded: Bool
    /// The island and its drop are black in both appearances.
    let alwaysDark: Bool

    final class Row: NSView {
        fileprivate let host: NSHostingView<Content>
        fileprivate var height: CGFloat = 0

        override var isFlipped: Bool { true }

        fileprivate init(_ content: Content) {
            host = NSHostingView(rootView: content)
            super.init(frame: NSRect(x: 0, y: 0, width: CommandBarView.width, height: 0))
            clipsToBounds = true
            addSubview(host)
            measure()
        }

        required init?(coder: NSCoder) { nil }

        fileprivate func show(_ content: Content) {
            guard host.rootView != content else { return }
            host.rootView = content
            measure()
        }

        /// The buttons keep their own height, so folding never lays them out.
        private func measure() {
            host.sizingOptions = .intrinsicContentSize
            height = host.fittingSize.height
            host.sizingOptions = []
            host.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
            host.autoresizingMask = .width
        }

        /// Home always starts at its first chip.
        fileprivate func rewind() { Self.scroller(in: host)?.contentView.scroll(to: .zero) }

        private static func scroller(in view: NSView) -> NSScrollView? {
            for child in view.subviews {
                if let found = child as? NSScrollView ?? scroller(in: child) { return found }
            }
            return nil
        }
    }

    func makeNSView(context: Context) -> Row {
        let row = Row(content)
        row.isHidden = isFolded
        return row
    }

    func updateNSView(_ row: Row, context: Context) {
        row.appearance = alwaysDark ? NSAppearance(named: .darkAqua) : nil
        row.show(content)
        guard row.isHidden != isFolded else { return }
        row.isHidden = isFolded
        if !isFolded { row.rewind() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView row: Row, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? CommandBarView.width, height: isFolded ? 0 : row.height)
    }
}

/// The categories, one tap deep: the same drill-in the launchers people
/// know. "All" is home; Esc always walks back to it.
struct CommandBarCategoryChips: View, Equatable {
    let sources: [CommandBarSource]
    let active: CommandBarSource?
    let language: AppLanguage

    private static let homeChipID = "category.all"

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            row
        }
    }

    private var row: some View {
        ScrollViewReader { chips in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    chip(nil, label: FeatureStrings.commandBar(language).categoryAll)
                        .id(Self.homeChipID)
                    ForEach(sources, id: \.self) { source in
                        chip(source, label: CommandBarService.shared.categoryTitle(source))
                            .id(source.rawValue)
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, 36)
                .padding(.vertical, 9)
            }
            // Bento: polish — a row that runs past the edge fades out there
            // instead of cutting a chip in half, which reads as "scrolls".
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 36)
                }
            }
            .onChange(of: active) { _, category in
                // The arrow keys can walk past the edge of the row.
                withAnimation(.easeOut(duration: 0.12)) {
                    chips.scrollTo(category?.rawValue ?? Self.homeChipID)
                }
            }
        }
    }

    private func chip(_ source: CommandBarSource?, label: String) -> some View {
        let isActive = active == source
        return Button {
            CommandBarService.shared.setCategory(source)
        } label: {
            HStack(spacing: 3) {
                if let source {
                    Image(systemName: source.symbolName)
                        .font(.system(size: 8.5, weight: .semibold))
                }
                Text(label)
                    .font(.system(size: 10, weight: isActive ? .semibold : .regular))
            }
            // Tinted, never filled: white on a pale accent (yellow, orange in
            // light appearance) leaves the label invisible, and every other
            // selected surface in the panel is already accent at low opacity.
            .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(isActive
                                       ? Color.accentColor.opacity(0.18)
                                       : Color.primary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(isActive ? 0.45 : 0),
                                            lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}

/// A list of commands never says the bar can add up, convert or reach into
/// another app's menus. Examples do, and clicking one fills the field so it
/// can be tried on the spot.
struct CommandBarExamplesRow: View, Equatable {
    let language: AppLanguage

    var body: some View {
        let text = FeatureStrings.commandBar(language)
        HStack(spacing: 5) {
            Text(text.tryTheseLabel)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(.tertiary)
            ForEach(CommandBarView.examples(text), id: \.self) { example in
                Button {
                    CommandBarService.shared.query = example
                } label: {
                    Text(example)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }
}

/// The keys that work right now, and what Return does.
struct CommandBarSearchFooter: View, Equatable {
    let language: AppLanguage
    let opensActions: Bool
    let showsArrows: Bool
    let reuses: Bool
    let primary: String?
    var shortcut = GlobalShortcut.saved(for: DefaultsKey.commandBarShortcut, fallback: .commandBarDefault).displayString

    var body: some View {
        let text = FeatureStrings.commandBar(language)
        HStack(spacing: 5) {
            Image(systemName: "keyboard")
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
            Text(shortcut)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.tertiary)
            Spacer()
            if opensActions {
                Text("⌘K")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                Text(text.actionsHint)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(.trailing, 4)
            }
            Text(showsArrows ? "⌃P ⌃N ↑↓ ←→" : "⌃P ⌃N ↑↓")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.tertiary)
            if reuses {
                Text("⇥")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                Text(text.reuseHint)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            if let primary {
                Text(primary)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 4)
            }
            Image(systemName: "return")
                .font(.system(size: 8))
                .foregroundStyle(.tertiary)
            Text("Esc")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
