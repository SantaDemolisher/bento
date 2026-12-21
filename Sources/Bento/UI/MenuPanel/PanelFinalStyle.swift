// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// Bento: final — the few colours the system palette lacks, and the deeper
/// relatives pale accents step to as small text on light cards.
enum PanelPalette {
    static let amber = Color(red: 1.0, green: 0.71, blue: 0.0)
    static let slate = Color(red: 0.44, green: 0.52, blue: 0.64)
    static let coral = Color(red: 0.98, green: 0.45, blue: 0.36)
    static let steel = Color(red: 0.29, green: 0.60, blue: 0.86)
    static let magenta = Color(red: 0.86, green: 0.36, blue: 0.78)
    static let sky = Color(red: 0.31, green: 0.67, blue: 0.98)
    static let deepSky = Color(red: 0.05, green: 0.47, blue: 0.84)
    static let deepAmber = Color(red: 0.86, green: 0.52, blue: 0.0)
    static let deepTeal = Color(red: 0.0, green: 0.55, blue: 0.56)
    static let deepCyan = Color(red: 0.0, green: 0.56, blue: 0.74)

    private static let rules: [([String], Color)] = [
        (["trash", "xmark", "stop", "power", "eject"], .red),
        (["camera", "viewfinder", "record", "video", "photo", "screenshot", "rectangle.dashed"], .pink),
        (["speaker", "music", "mic", "waveform", "headphones", "airpods", "play"], .pink),
        (["bolt", "battery", "leaf", "charge"], .green),
        (["moon", "zzz", "bed", "circle.lefthalf"], .indigo),
        (["wifi", "antenna", "dot.radiowaves"], .blue),
        (["network", "globe", "link", "safari", "arrow.up.arrow.down"], .cyan),
        (["clock", "timer", "calendar", "alarm", "hourglass"], .orange),
        (["doc", "clipboard", "text", "note", "pencil", "character", "list"], .orange),
        (["eyedropper", "paintpalette", "paintbrush", "swatch", "wand", "sparkles"], .purple),
        (["scope", "target", "brain", "eye"], .purple),
        (["lock", "key", "shield", "hand.raised"], .teal),
        (["cpu", "memorychip", "gauge", "chart", "fan"], .teal),
        (["internaldrive", "externaldrive", "folder", "archivebox", "tray", "shippingbox"], slate),
        (["gear", "wrench", "hammer", "slider", "switch", "command", "keyboard"], steel),
        (["window", "macwindow", "rectangle", "square.grid", "dock", "menubar", "uiwindow"], .blue),
        (["magnifyingglass", "app", "house", "sun", "lightbulb"], amber),
        (["cursorarrow", "hand.point", "computermouse"], coral),
    ]

    /// A colour for a bare SF Symbol (launcher rows, settings steps): the
    /// area it belongs to when the name says so, else a steady pick from the
    /// palette so the same glyph always wears the same colour.
    static func tint(forSymbol name: String) -> Color {
        for (words, tint) in rules where words.contains(where: { name.contains($0) }) {
            return tint
        }
        let palette: [Color] = [.blue, .purple, .pink, .orange, .green, .teal, .indigo, coral, amber]
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[hash % palette.count]
    }
}

/// A rounded square holding an area's glyph in a soft gradient of its tint:
/// the one icon treatment every tab, row and settings step uses.
struct PanelIconChip: View {
    let symbol: String
    var tint: Color
    var size: CGFloat = 22
    /// Solid fill with a white glyph, for heroes and "done" states.
    var filled = false
    var variableValue: Double?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notchPresentation) private var notchPresentation

    var body: some View {
        let dark = colorScheme == .dark || notchPresentation
        Group {
            if let variableValue {
                Image(systemName: symbol, variableValue: variableValue)
            } else {
                Image(systemName: symbol)
            }
        }
        .font(.system(size: size * 0.5, weight: .semibold))
        .foregroundStyle(filled ? AnyShapeStyle(Color.white)
                         : AnyShapeStyle(LinearGradient(colors: [tint.opacity(0.8), tint],
                                                        startPoint: .topLeading, endPoint: .bottomTrailing)))
        .frame(width: size, height: size)
        .background(
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(filled
                      ? LinearGradient(colors: [tint.opacity(0.85), tint], startPoint: .topLeading,
                                       endPoint: .bottomTrailing)
                      : LinearGradient(colors: [tint.opacity(dark ? 0.30 : 0.20), tint.opacity(dark ? 0.14 : 0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: filled ? tint.opacity(dark ? 0.45 : 0.30) : .clear, radius: 3, y: 1)
        )
        .animation(.easeOut(duration: 0.25), value: variableValue)
        .animation(.easeOut(duration: 0.2), value: filled)
        .accessibilityHidden(true)
    }
}

/// A small caption over a group of rows inside a card ("Nearby networks").
struct PanelCardCaption: View {
    let title: String
    var tint: Color = .secondary
    var trailing: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .kerning(0.45)
                .foregroundStyle(tint)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct PanelHeroCardModifier: ViewModifier {
    let tint: Color
    var active: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notchPresentation) private var notchPresentation

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark || notchPresentation
        content
            .panelCard()
            .background(alignment: .topLeading) {
                // A wash of the area's colour behind the card's own fill,
                // brighter while the thing it shows is on.
                RoundedRectangle(cornerRadius: notchPresentation ? 18 : 10, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(active ? (dark ? 0.30 : 0.18) : (dark ? 0.12 : 0.07)),
                                                  tint.opacity(0.0)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .allowsHitTesting(false)
            }
            .overlay {
                RoundedRectangle(cornerRadius: notchPresentation ? 18 : 10, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [tint.opacity(active ? 0.45 : 0.20), tint.opacity(0.05)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing),
                                  lineWidth: 0.8)
                    .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.25), value: active)
    }
}

extension View {
    /// The first card of a tab: a regular panel card washed with the area's
    /// tint, stronger while the state it shows is on.
    func panelHeroCard(tint: Color, active: Bool = true) -> some View {
        modifier(PanelHeroCardModifier(tint: tint, active: active))
    }
}
