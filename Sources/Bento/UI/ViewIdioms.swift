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

/// A button that is one symbol, in a box of its own size when it needs one.
struct SymbolButton: View {
    enum Hit { case symbol, box }

    private let symbol: String
    private let font: Font?
    private let color: AnyShapeStyle?
    private let width: CGFloat?
    private let height: CGFloat?
    private let hit: Hit
    private let role: ButtonRole?
    private let action: () -> Void

    init(_ symbol: String, _ size: CGFloat? = nil, _ weight: Font.Weight? = nil, box: CGFloat? = nil,
         width: CGFloat? = nil, height: CGFloat? = nil, hit: Hit = .symbol, role: ButtonRole? = nil,
         action: @escaping () -> Void) {
        self.init(symbol, size, weight, nil, box ?? width, box ?? height, hit, role, action)
    }

    init(_ symbol: String, _ size: CGFloat, _ weight: Font.Weight, _ color: some ShapeStyle, box: CGFloat? = nil,
         width: CGFloat? = nil, height: CGFloat? = nil, hit: Hit = .symbol, role: ButtonRole? = nil,
         action: @escaping () -> Void) {
        self.init(symbol, size, weight, AnyShapeStyle(color), box ?? width, box ?? height, hit, role, action)
    }

    init(_ symbol: String, _ size: CGFloat, _ color: some ShapeStyle, box: CGFloat? = nil,
         width: CGFloat? = nil, height: CGFloat? = nil, hit: Hit = .symbol, role: ButtonRole? = nil,
         action: @escaping () -> Void) {
        self.init(symbol, size, nil, AnyShapeStyle(color), box ?? width, box ?? height, hit, role, action)
    }

    private init(_ symbol: String, _ size: CGFloat?, _ weight: Font.Weight?, _ color: AnyShapeStyle?,
                 _ width: CGFloat?, _ height: CGFloat?, _ hit: Hit, _ role: ButtonRole?,
                 _ action: @escaping () -> Void) {
        self.symbol = symbol
        font = size.map { .system(size: $0, weight: weight) }
        self.color = color
        self.width = width
        self.height = height
        self.hit = hit
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            if hit == .box { image.contentShape(Rectangle()) } else { image }
        }
    }

    private var image: some View {
        Group { if let color { sized.foregroundStyle(color) } else { sized } }.frame(width: width, height: height)
    }

    private var sized: some View {
        Image(systemName: symbol).transformEnvironment(\.font) { if let font { $0 = font } }
    }
}

/// A button with a symbol and a title in a size of its own.
struct LabelButton: View {
    private let title: String
    private let symbol: String
    private let font: Font
    private let lines: Int?
    private let role: ButtonRole?
    private let action: () -> Void

    init(_ title: String, _ symbol: String, _ size: CGFloat, _ weight: Font.Weight? = nil, lines: Int? = nil,
         role: ButtonRole? = nil, action: @escaping () -> Void) {
        (self.title, self.symbol, self.lines, self.role, self.action) = (title, symbol, lines, role, action)
        font = .system(size: size, weight: weight)
    }

    var body: some View {
        Button(role: role, action: action) {
            Label(title, systemImage: symbol)
                .font(font)
                .transformEnvironment(\.lineLimit) { if let lines { $0 = lines } }
        }
    }
}
