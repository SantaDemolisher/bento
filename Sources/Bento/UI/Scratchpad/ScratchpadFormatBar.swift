// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The formatting row, written once for both pads. The floating pad and the
/// island draw their controls differently and nothing else about the row
/// differs, so the appearance is a parameter and the row itself is shared:
/// a mark added here shows up in both, labelled and ordered the same way.
struct ScratchpadFormatBar: View {
    enum Style {
        /// A window, on the system's own material.
        case pad
        /// The island, white on dark chrome.
        case island

        var buttonSize: CGFloat { self == .pad ? 26 : 28 }
        var cornerRadius: CGFloat { self == .pad ? 6 : 9 }
        var isDark: Bool { self == .island }
    }

    let style: Style
    /// The island and the dropdown edit through their own text view, asked for
    /// at the click since it is made after this row; the floating pad lets the
    /// service find the one belonging to its panel.
    private let editor: () -> NSTextView?

    @ObservedObject private var service = ScratchpadService.shared
    @ObservedObject private var formatting = MarkdownFormatting.shared
    @ObservedObject private var l10n = L10n.shared

    init(style: Style, editor: @escaping @autoclosure () -> NSTextView? = nil) {
        self.style = style
        self.editor = editor
    }

    private var text: ScratchpadFeatureStrings { FeatureStrings.scratchpad(l10n.language) }
    private var tint: Color { style.isDark ? .white.opacity(0.55) : .secondary }
    private var activeTint: Color { style.isDark ? .white : .accentColor }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(ScratchpadMark.allCases, id: \.self) { mark in
                    // Words, lines, then code and links.
                    if mark == .heading || mark == .code {
                        Rectangle().fill(tint.opacity(0.35)).frame(width: 1, height: 14).padding(.horizontal, 3)
                    }
                    markButton(mark)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func markButton(_ mark: ScratchpadMark) -> some View {
        let isActive = formatting.marks.contains(mark)
        let label = text.label(for: mark)
        return Button { service.apply(mark, through: editor()) } label: {
            Group {
                // A letter where one says the thing better than any glyph: every
                // symbol for a heading reads as font size instead.
                if let glyph = mark.glyph {
                    Text(verbatim: glyph).font(.system(size: 13, weight: .semibold))
                } else {
                    Image(systemName: mark.symbol).font(.system(size: 12, weight: .medium))
                }
            }
            .foregroundStyle(isActive ? activeTint : tint)
            .frame(width: style.buttonSize, height: style.buttonSize - 2)
            .background(activeTint.opacity(isActive ? 0.15 : 0),
                        in: RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(label) (\(mark.shortcutLabel))")
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
