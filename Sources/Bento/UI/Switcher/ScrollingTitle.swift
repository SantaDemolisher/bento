// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The window's name, scrolled instead of clipped while the pointer is on the
/// card.
struct ScrollingTitle: View {
    let text: String
    let weight: Font.Weight
    let width: CGFloat
    /// Where a name short enough to fit sits in its band: centred under a grid
    /// thumbnail, like every other label in the switcher, and on the leading
    /// edge in a column that carries controls beside it.
    let alignment: Alignment
    let scrolls: Bool

    @State private var began: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How wide a window's name is in the font a card draws it in.
    static func lineWidth(_ text: String, weight: Font.Weight) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: weight == .semibold ? .semibold : .regular)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    static func moves(_ text: String, weight: Font.Weight, width: CGFloat, isHovered: Bool,
                      reduceMotion: Bool) -> Bool {
        isHovered && !reduceMotion && width > 0 && lineWidth(text, weight: weight) > width
    }

    private static let size: CGFloat = 13
    private static let speed: CGFloat = 26
    private static let gap: CGFloat = 20
    /// Long enough that arriving on a card is a still frame, not a moving one.
    private static let startDelay: Double = 0.4
    private static let fade: CGFloat = 6

    var body: some View {
        Group {
            if Self.moves(text, weight: weight, width: width, isHovered: scrolls, reduceMotion: reduceMotion) {
                scrollingLine
            } else {
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .font(.system(size: Self.size, weight: weight))
        .frame(width: width, alignment: alignment)
    }

    /// Two copies a gap apart, slid left and wrapped, so the name reads
    /// continuously instead of snapping back at the end.
    private var scrollingLine: some View {
        let run = Self.lineWidth(text, weight: weight) + Self.gap
        let cycle = Double(run) / Double(Self.speed) + Self.startDelay
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
            let start = began ?? context.date
            let phase = context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: cycle)
            let travelled = max(0, phase - Self.startDelay)
            let moved = CGFloat(travelled) * Self.speed
            // The leading fade arrives with the movement.
            let lead = min(1, moved / Self.fade) * Self.fade / width
            HStack(spacing: Self.gap) {
                Text(text).lineLimit(1).fixedSize()
                Text(text).lineLimit(1).fixedSize()
            }
            .offset(x: -moved)
            .frame(width: width, alignment: .leading)
            .mask(
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: lead),
                    .init(color: .black, location: 1 - Self.fade / width),
                    .init(color: .clear, location: 1),
                ], startPoint: .leading, endPoint: .trailing)
            )
        }
        .frame(width: width, alignment: .leading)
        .clipped()
        .onAppear { began = Date() }
        .onChange(of: text) { _, _ in began = Date() }
    }
}
