// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// The pinned quota readout: each provider's small mark followed by its
/// percentage, drawn as one template image so the menu bar tints it for
/// light and dark bars alike.
enum AgentMenuBarReadout {
    static let glyphSize: CGFloat = 13
    static let height: CGFloat = 18

    static func image(_ readings: [(provider: AgentProvider, value: String)]) -> NSImage? {
        guard !readings.isEmpty else { return nil }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let glyphGap: CGFloat = 3, itemGap: CGFloat = 8
        let texts = readings.map { NSAttributedString(string: $0.value, attributes: attributes) }
        let width = zip(readings, texts).reduce(CGFloat(0)) { sum, pair in
            sum + glyphSize + glyphGap + ceil(pair.1.size().width)
        } + itemGap * CGFloat(readings.count - 1)
        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (reading, text) in zip(readings, texts) {
                let glyphRect = NSRect(x: x, y: (height - glyphSize) / 2, width: glyphSize, height: glyphSize)
                if let glyph = AgentProviderGlyph.image(reading.provider) {
                    glyph.draw(in: glyphRect)
                } else if let symbol = NSImage(systemSymbolName: reading.provider.symbol, accessibilityDescription: nil) {
                    symbol.draw(in: glyphRect)
                }
                x += glyphSize + glyphGap
                let size = text.size()
                text.draw(at: NSPoint(x: x, y: (height - size.height) / 2 + 0.5))
                x += ceil(size.width) + itemGap
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = readings.map { "\($0.provider.displayName) \($0.value)" }.joined(separator: ", ")
        return image
    }
}
