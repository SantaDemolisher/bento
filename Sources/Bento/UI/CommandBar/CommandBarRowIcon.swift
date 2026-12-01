// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// A row's icon on the cards, with the dot that says it is on. The results
/// draw the same thing themselves (see `CommandBarRowPainter`).
struct CommandBarRowIcon: View {
    let icon: CommandBarEntry.Icon
    let isActive: Bool
    let hasWarning: Bool

    init(_ entry: CommandBarEntry) {
        icon = entry.icon
        isActive = entry.isActive
        if case .warning = entry.trouble { hasWarning = true } else { hasWarning = false }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // An app or file icon already has its own shape and padding, so a
            // plate behind it reads as a second frame; only glyphs get one.
            if case .symbol(let name) = icon { // Bento: final — a tinted chip per kind of action
                PanelIconChip(symbol: name, tint: PanelPalette.tint(forSymbol: name), size: 30,
                              filled: isActive)
            } else {
                image.frame(width: 30, height: 30)
            }
            if isActive {
                Circle()
                    .fill(hasWarning ? Color.orange : Color.green)
                    .frame(width: 7, height: 7)
                    // A ring keeps the dot legible on top of a colorful icon.
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.2))
                    .offset(x: 2.5, y: -2.5)
            }
        }
    }

    @ViewBuilder
    private var image: some View {
        switch icon {
        case .symbol:
            EmptyView()
        case .appIcon(let path), .filePath(let path):
            Image(nsImage: CommandBarIconCache.icon(forPath: path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
        case .clipboardImage(let name):
            ClipboardThumbnailImage(source: .stored(name: name), contentMode: .fill)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        case .color(let color):
            ColorSwatch(color: color, size: 22)
        }
    }
}
