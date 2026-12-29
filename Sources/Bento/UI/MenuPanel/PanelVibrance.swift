// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// Bento: pin — the panel's colour language on top of the per-area accents:
/// readings fill with a gradient of their colour, headers carry their area's
/// tint, and values move instead of jumping. Every colour here reads on the
/// light card, the dark card and the island's black.
enum PanelVibrance {
    /// The spring every level (bar, slider fill, progress) moves with.
    static let levelAnimation = Animation.spring(response: 0.45, dampingFraction: 0.86)

    /// A level's fill: `colors` left to right, or the tint deepening toward
    /// the value's end when only one is given.
    static func fill(_ colors: [Color]) -> LinearGradient {
        let stops = colors.count > 1 ? colors : [colors.first?.opacity(0.62) ?? .accentColor, colors.first ?? .accentColor]
        return LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
    }

    /// Battery charge: warm when low, green to mint while healthy, and a
    /// livelier green while charging.
    static func batteryColors(percent: Int, charging: Bool) -> [Color] {
        if charging { return [Color(red: 0.20, green: 0.78, blue: 0.35), Color(red: 0.25, green: 0.85, blue: 0.75)] }
        if percent < 20 { return [Color(red: 1.0, green: 0.45, blue: 0.25), Color(red: 0.95, green: 0.22, blue: 0.27)] }
        if percent < 40 { return [Color(red: 1.0, green: 0.80, blue: 0.20), Color(red: 1.0, green: 0.58, blue: 0.10)] }
        return [Color(red: 0.25, green: 0.80, blue: 0.55), Color(red: 0.18, green: 0.74, blue: 0.36)]
    }

    static let focusColors = [Color(red: 0.42, green: 0.36, blue: 0.95), Color(red: 0.72, green: 0.36, blue: 0.93)]

    /// An area's accent at a weight legible as small header text: the pale
    /// accents (yellow, mint, cyan) step to a deeper relative on light cards.
    static func headerTint(_ section: PanelSectionID, colorScheme: ColorScheme, island: Bool) -> Color {
        let accent = section.accent
        guard colorScheme == .light, !island else { return accent }
        switch section {
        case .brightness, .home: return PanelPalette.deepAmber
        case .fanControl, .system: return PanelPalette.deepTeal
        case .network: return PanelPalette.deepCyan
        case .weather: return PanelPalette.deepSky
        default: return accent
        }
    }
}

/// A slim level bar: a quiet track and a gradient fill with a soft sheen,
/// springing to new values.
struct PanelLevelBar: View {
    let fraction: Double
    var colors: [Color]
    var height: CGFloat = 5
    /// A tick on the track (a charge limit, a goal), as a fraction.
    var marker: Double?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .light ? 0.08 : 0.12))
                Capsule()
                    .fill(PanelVibrance.fill(colors))
                    .overlay(
                        Capsule().fill(LinearGradient(colors: [.white.opacity(colorScheme == .light ? 0.30 : 0.18), .clear],
                                                      startPoint: .top, endPoint: .bottom))
                    )
                    .frame(width: max(height, proxy.size.width * clamped))
                    .shadow(color: (colors.last ?? .accentColor).opacity(colorScheme == .light ? 0.22 : 0.35), radius: 3)
                if let marker {
                    Capsule()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: 2, height: height + 4)
                        .offset(x: proxy.size.width * min(max(marker, 0), 1) - 1)
                }
            }
            .animation(PanelVibrance.levelAnimation, value: clamped)
        }
        .frame(height: height)
        // The fill moves with its track when rows above it appear.
        .geometryGroup()
        .accessibilityHidden(true)
    }
}

/// A section header: the area's glyph and its name in the area's tint.
struct PanelSectionHeaderTitle: View {
    let id: PanelSectionID
    let title: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notchPresentation) private var notchPresentation

    var body: some View {
        let tint = PanelVibrance.headerTint(id, colorScheme: colorScheme, island: notchPresentation)
        HStack(spacing: 5) {
            Image(systemName: id.symbolName)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .topLeading,
                                                endPoint: .bottomTrailing))
                .accessibilityHidden(true)
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .kerning(0.5)
                .foregroundStyle(tint.opacity(colorScheme == .light && !notchPresentation ? 0.95 : 0.9))
        }
    }
}
