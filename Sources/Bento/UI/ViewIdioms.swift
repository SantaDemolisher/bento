// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

// The looks Bento's screens repeat, each written once.
extension View {
    /// Size, weight and colour of a text or symbol.
    func typeset(_ size: CGFloat, _ weight: Font.Weight, _ color: some ShapeStyle) -> some View {
        font(.system(size: size, weight: weight)).foregroundStyle(color)
    }

    func typeset(_ size: CGFloat, _ color: some ShapeStyle) -> some View {
        font(.system(size: size)).foregroundStyle(color)
    }

    func typeset(_ size: CGFloat, _ weight: Font.Weight, _ color: some ShapeStyle, lines: Int) -> some View {
        typeset(size, weight, color).lineLimit(lines)
    }

    func typeset(_ size: CGFloat, _ color: some ShapeStyle, lines: Int) -> some View {
        typeset(size, color).lineLimit(lines)
    }

    /// A filled rounded rectangle behind the view.
    func plate(_ fill: some ShapeStyle, corner: CGFloat) -> some View {
        background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(fill))
    }

    /// A line just inside the view's rounded edge.
    func outline(_ color: some ShapeStyle, corner: CGFloat, width: CGFloat = 1) -> some View {
        overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(color, lineWidth: width))
    }
}
