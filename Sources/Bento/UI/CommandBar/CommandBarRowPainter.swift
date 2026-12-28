// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Everything a result shows. Two equal ones draw the same pixels.
struct CommandBarRowContent: Equatable {
    enum Subtitle: Equatable {
        case none
        case plain(String)
        case warning(String, lines: Int)
    }

    enum Accessory: Equatable {
        case none
        /// Holding Command turns the list into nine numbered rows.
        case number(Int)
        /// Bento: launcher — which browser, how long ago.
        case caption(String)
        case value(String)
        case shortcut(String)
    }

    let id: String
    let title: String
    /// The characters that matched what was typed, so a row shows why it is here.
    let marked: Set<Int>
    let isAnswer: Bool
    let isColor: Bool
    let subtitle: Subtitle
    let icon: CommandBarEntry.Icon
    let isActive: Bool
    let hasWarning: Bool
    let accessory: Accessory
    /// Bento: site-search — the row's own colour, in place of the accent.
    var tint: ColorValue? = nil
}

/// Draws one result. SwiftUI rebuilt and measured every row twice for each
/// key, which cost more than the search. Drawing them costs very little.
enum CommandBarRowPainter {
    private static let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let markedFont = NSFont.systemFont(ofSize: 13, weight: .bold)
    private static let answerFont = rounded(17, .semibold)
    private static let tabularAnswerFont = tabular(answerFont)
    private static let subtitleFont = NSFont.systemFont(ofSize: 10.5)
    private static let valueFont = tabular(rounded(12, .semibold))
    private static let keyFont = rounded(10, .semibold)
    private static let headingFont = NSFont.systemFont(ofSize: 9, weight: .bold)

    private static let iconSize: CGFloat = 30
    private static let inset: CGFloat = 9
    private static let gap: CGFloat = 10
    private static let titleHeight: CGFloat = 16
    private static let answerHeight: CGFloat = 20
    private static let subtitleLine: CGFloat = 13
    private static let subtitleGap: CGFloat = 1.5

    static func height(isAnswer: Bool, subtitleLines: Int) -> CGFloat {
        let text = (isAnswer ? answerHeight : titleHeight)
            + (subtitleLines > 0 ? subtitleGap + subtitleLine * CGFloat(subtitleLines) : 0)
        return max(iconSize, text) + (isAnswer ? 18 : 14)
    }

    /// How many lines a warning takes, up to the two a row has room for.
    static func warningLines(_ text: String, rowWidth: CGFloat) -> Int {
        let available = rowWidth - inset * 2 - iconSize - gap - trailingWidth - gap * 2 - 12
        let height = string(text, subtitleFont, .systemOrange, wraps: true).boundingRect(
            with: NSSize(width: available, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin]).height
        return height > subtitleLine * 1.5 ? 2 : 1
    }

    static func drawHeading(_ title: String, in rect: NSRect) {
        let text = NSAttributedString(string: title.uppercased(), attributes: [
            .font: headingFont, .kern: 0.5, .foregroundColor: NSColor.tertiaryLabelColor,
            .paragraphStyle: paragraph(.byTruncatingTail)])
        draw(text, in: NSRect(x: rect.minX + 8, y: rect.minY + 6, width: rect.width - 16, height: 11))
    }

    static func draw(_ content: CommandBarRowContent, in rect: NSRect, isSelected: Bool, isPressed: Bool) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        // A layer only for the pressed row: making one for every row on every
        // key cost more than drawing them.
        if isPressed {
            context.setAlpha(0.75)
            context.beginTransparencyLayer(in: rect.insetBy(dx: -8, dy: -8), auxiliaryInfo: nil)
        }
        defer { if isPressed { context.endTransparencyLayer() } }

        if isSelected {
            let accent = content.tint.map(nsColor) ?? NSColor.controlAccentColor
            accent.withAlphaComponent(0.14).setFill()
            shape(rect, radius: 10).fill()
            // The fill alone drowns on the island's solid black, so the
            // selected row also carries the outline the active category
            // chip wears.
            accent.withAlphaComponent(0.45).setStroke()
            shape(rect.insetBy(dx: 0.5, dy: 0.5), radius: 9.5).stroke()
        }

        drawIcon(content, in: NSRect(x: rect.minX + inset, y: rect.midY - iconSize / 2,
                                     width: iconSize, height: iconSize))

        // The return glyph's room is always kept: without it every row
        // shifted as the selection moved.
        var right = rect.maxX - inset - trailingWidth
        if isSelected, let image = returnGlyph {
            let box = NSRect(x: rect.maxX - inset - image.size.width, y: rect.midY - image.size.height / 2,
                             width: image.size.width, height: image.size.height)
            context.beginTransparencyLayer(in: box, auxiliaryInfo: nil)
            drawImage(image, in: box)
            NSColor.tertiaryLabelColor.setFill()
            box.fill(using: .sourceIn)
            context.endTransparencyLayer()
        }
        let left = rect.minX + inset + iconSize + gap
        let accessoryWidth = drawAccessory(content.accessory, right: right - gap, midY: rect.midY,
                                           limit: (right - left) * 0.5)
        if accessoryWidth > 0 { right -= gap + accessoryWidth }
        drawText(content, in: NSRect(x: left, y: rect.minY, width: max(0, right - gap * 2 - 12 - left),
                                     height: rect.height))
    }

    // MARK: Text

    private static func drawText(_ content: CommandBarRowContent, in rect: NSRect) {
        let titleHeight = content.isAnswer ? answerHeight : titleHeight
        let subtitle: (text: NSAttributedString, lines: CGFloat)?
        switch content.subtitle {
        case .none:
            subtitle = nil
        case .plain(let text):
            subtitle = (string(text, subtitleFont, .secondaryLabelColor, .byTruncatingMiddle), 1)
        case .warning(let text, let lines):
            subtitle = (string(text, subtitleFont, .systemOrange, .byTruncatingTail, wraps: lines > 1), CGFloat(lines))
        }
        let total = titleHeight + (subtitle.map { subtitleGap + subtitleLine * $0.lines } ?? 0)
        let top = rect.midY - total / 2
        draw(title(content), in: NSRect(x: rect.minX, y: top, width: rect.width, height: titleHeight))
        if let subtitle {
            let place = NSRect(x: rect.minX, y: top + titleHeight + subtitleGap, width: rect.width,
                               height: subtitleLine * subtitle.lines)
            if subtitle.lines > 1 { drawLaidOut(subtitle.text, in: place) } else { draw(subtitle.text, in: place) }
        }
    }

    private static func title(_ content: CommandBarRowContent) -> NSAttributedString {
        if content.isAnswer {
            // Tabular digits keep a sum steady while typing; in a color value
            // they leave gaps between letters and digits.
            return string(content.title, content.isColor ? answerFont : tabularAnswerFont,
                          .labelColor, .byTruncatingMiddle)
        }
        let text = string(content.title, titleFont, .labelColor, .byTruncatingTail)
        guard !content.marked.isEmpty else { return text }
        let marked = NSMutableAttributedString(attributedString: text)
        var location = 0
        for (offset, character) in content.title.enumerated() {
            let length = character.utf16.count
            if content.marked.contains(offset) {
                marked.addAttributes([.font: markedFont, .foregroundColor: NSColor.controlAccentColor],
                                     range: NSRange(location: location, length: length))
            }
            location += length
        }
        return marked
    }

    /// Returns the width it took.
    private static func drawAccessory(_ accessory: CommandBarRowContent.Accessory, right: CGFloat, midY: CGFloat,
                                      limit: CGFloat) -> CGFloat {
        let text: NSAttributedString
        var plate: NSColor?
        switch accessory {
        case .none:
            return 0
        case .number(let number):
            text = string("⌘\(number)", keyFont, .controlAccentColor)
            plate = NSColor.controlAccentColor.withAlphaComponent(0.12)
        case .caption(let caption):
            text = string(caption, subtitleFont, .tertiaryLabelColor, .byTruncatingTail)
        case .value(let value):
            text = string(value, valueFont, .controlAccentColor, .byTruncatingTail)
        case .shortcut(let shortcut):
            text = string(shortcut, keyFont, .secondaryLabelColor)
            plate = NSColor.labelColor.withAlphaComponent(0.06)
        }
        let size = size(text)
        let padding: CGFloat = plate == nil ? 0 : 6
        let width = min(ceil(size.width), limit - padding * 2)
        let height = ceil(size.height)
        let box = NSRect(x: right - width - padding * 2, y: midY - height / 2 - (plate == nil ? 0 : 2.5),
                         width: width + padding * 2, height: height + (plate == nil ? 0 : 5))
        if let plate {
            plate.setFill()
            shape(box, radius: 5).fill()
        }
        draw(text, in: NSRect(x: box.minX + padding, y: midY - height / 2, width: width, height: height))
        return box.width
    }

    /// One line of text. AppKit lays text out again each time it draws it,
    /// which was most of what a key cost, so a line that fits is kept.
    private static func draw(_ text: NSAttributedString, in rect: NSRect) {
        let line = line(text)
        guard let glyphs = line.glyphs, line.width <= rect.width,
              let context = NSGraphicsContext.current?.cgContext else { return drawLaidOut(text, in: rect) }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: rect.minX, y: rect.minY + line.baseline)
        CTLineDraw(glyphs, context)
    }

    private static func drawLaidOut(_ text: NSAttributedString, in rect: NSRect) {
        text.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private struct Line {
        /// Nil for text only AppKit places right: another font's characters
        /// move the baseline, and right-to-left text starts at the far end.
        var glyphs: CTLine?
        var width: CGFloat = 0
        var baseline: CGFloat = 0
    }

    /// Lines drawn lately, in the colors they were drawn in.
    private static var lines: [NSAttributedString: Line] = [:]
    private static var accessorySizes: [NSAttributedString: NSSize] = [:]
    private static var colors: [NSColor: CGColor] = [:]
    private static var look: (appearance: NSAppearance.Name, accent: CGColor)?

    /// Called before a round of drawing: what was kept holds only for the
    /// appearance and accent color it was drawn in.
    static func prepare() {
        let appearance = NSAppearance.currentDrawing().name, accent = NSColor.controlAccentColor.cgColor
        if look?.appearance != appearance || look?.accent != accent {
            look = (appearance, accent)
            colors.removeAll(keepingCapacity: true)
            lines.removeAll(keepingCapacity: true)
        } else if lines.count > 400 {
            lines.removeAll(keepingCapacity: true)
        }
        if accessorySizes.count > 400 { accessorySizes.removeAll(keepingCapacity: true) }
    }

    private static func line(_ text: NSAttributedString) -> Line {
        if let known = lines[text] { return known }
        let made = makeLine(text)
        lines[text] = made
        return made
    }

    private static func makeLine(_ text: NSAttributedString) -> Line {
        guard text.length > 0, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        else { return Line() }
        let colored = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { color, range, _ in
            guard let color = color as? NSColor else { return }
            colored.addAttribute(glyphColor, value: fixed(color), range: range)
        }
        let glyphs = CTLineCreateWithAttributedString(colored)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(glyphs, &ascent, &descent, nil)
        let isPlain = (CTLineGetGlyphRuns(glyphs) as? [CTRun])?.allSatisfy {
            !CTRunGetStatus($0).contains(.rightToLeft)
        } ?? false
        guard isPlain, abs(ascent - font.ascender) < 0.01, abs(descent + font.descender) < 0.01 else { return Line() }
        return Line(glyphs: glyphs, width: width, baseline: font.ascender.rounded())
    }

    private static let glyphColor = NSAttributedString.Key(kCTForegroundColorAttributeName as String)

    /// A system color as it looks now. Asking for one is slow.
    private static func fixed(_ color: NSColor) -> CGColor {
        if let known = colors[color] { return known }
        let made = color.cgColor
        colors[color] = made
        return made
    }

    private static func size(_ text: NSAttributedString) -> NSSize {
        if let known = accessorySizes[text] { return known }
        let made = text.size()
        accessorySizes[text] = made
        return made
    }

    private static func string(_ text: String, _ font: NSFont, _ color: NSColor,
                               _ mode: NSLineBreakMode = .byClipping, wraps: Bool = false) -> NSAttributedString {
        // A line break would end a one-line row's text early.
        let line = wraps ? text : text.replacingOccurrences(of: "\n", with: " ")
        return NSAttributedString(string: line, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph(wraps ? .byWordWrapping : mode)])
    }

    private static func paragraph(_ mode: NSLineBreakMode) -> NSParagraphStyle {
        if let known = paragraphs[mode.rawValue] { return known }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = mode
        paragraphs[mode.rawValue] = style
        return style
    }
    private static var paragraphs: [UInt: NSParagraphStyle] = [:]

    private static func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }

    private static func tabular(_ font: NSFont) -> NSFont {
        let descriptor = font.fontDescriptor.addingAttributes([.featureSettings: [[
            NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
            NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
        ]]])
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    // MARK: Icons

    private static let returnGlyph = NSImage(systemSymbolName: "return", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold)
            .applying(.init(paletteColors: [.black])))
    private static let trailingWidth = returnGlyph?.size.width ?? 12

    /// Symbol chips by everything their look depends on.
    private static let chips: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        return cache
    }()

    private static func drawIcon(_ content: CommandBarRowContent, in rect: NSRect) {
        switch content.icon {
        case .symbol(let name):
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let image = chip(name, filled: content.isActive, dark: dark, tint: content.tint)
            drawIcon(image, in: rect.insetBy(dx: -chipMargin, dy: -chipMargin))
        case .appIcon(let path), .filePath(let path):
            // Its room stays empty until it has been read.
            if let icon = CommandBarIconCache.cached(path) { drawIcon(icon, in: rect.insetBy(dx: 1, dy: 1)) }
        case .clipboardImage(let name):
            drawThumbnail(ClipboardImageStore.cachedThumbnail(.stored(name: name)), in: rect.insetBy(dx: 1, dy: 1))
        case .color(let color):
            let box = rect.insetBy(dx: 4, dy: 4)
            NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha).setFill()
            shape(box, radius: 5.5).fill()
            NSColor.labelColor.withAlphaComponent(0.22).setStroke()
            let border = shape(box.insetBy(dx: 0.25, dy: 0.25), radius: 5.25)
            border.lineWidth = 0.5
            border.stroke()
        }
        guard content.isActive else { return }
        let dot = NSRect(x: rect.maxX - 7 + 2.5, y: rect.minY - 2.5, width: 7, height: 7)
        (content.hasWarning ? NSColor.systemOrange : NSColor.systemGreen).setFill()
        NSBezierPath(ovalIn: dot).fill()
        // A ring keeps the dot legible on top of a colorful icon.
        NSColor.windowBackgroundColor.setStroke()
        let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.6, dy: 0.6))
        ring.lineWidth = 1.2
        ring.stroke()
    }

    /// Icons kept as one bitmap go straight to Core Graphics. Picking the
    /// best representation again for each row cost more than drawing it.
    private static func drawIcon(_ image: NSImage, in rect: NSRect) {
        guard image.representations.count == 1,
              let bitmap = (image.representations[0] as? NSBitmapImageRep)?.cgImage,
              let context = NSGraphicsContext.current?.cgContext else { return drawImage(image, in: rect) }
        context.saveGState()
        defer { context.restoreGState() }
        context.interpolationQuality = .high
        // The list is flipped, and Core Graphics draws images from the bottom up.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(bitmap, in: CGRect(origin: .zero, size: rect.size))
    }

    private static func drawImage(_ image: NSImage, in rect: NSRect) {
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                   hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
    }

    private static func drawThumbnail(_ image: NSImage?, in rect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        shape(rect, radius: 7).addClip()
        guard let image, image.size.width > 0, image.size.height > 0 else {
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            rect.fill()
            return
        }
        let scale = max(rect.width / image.size.width, rect.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        drawImage(image, in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                    width: size.width, height: size.height))
    }

    /// Room around a chip for an active one's glow.
    private static let chipMargin: CGFloat = 8

    /// `PanelIconChip` at 30 points, drawn once into a bitmap: an image that
    /// draws itself runs its drawing again every time it is drawn.
    private static func nsColor(_ color: ColorValue) -> NSColor {
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    private static func chip(_ name: String, filled: Bool, dark: Bool, tint custom: ColorValue? = nil) -> NSImage {
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let tintKey = custom.map { "\($0.red),\($0.green),\($0.blue)" } ?? ""
        let key = "\(name)|\(filled)|\(dark)|\(scale)|\(tintKey)" as NSString
        if let cached = chips.object(forKey: key) { return cached }
        let side = iconSize + chipMargin * 2
        let drawing = NSImage(size: NSSize(width: side, height: side), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let rect = bounds.insetBy(dx: chipMargin, dy: chipMargin)
            let tint = custom.map(nsColor) ?? NSColor(PanelPalette.tint(forSymbol: name))
            let plate = shape(rect, radius: iconSize * 0.28)
            if filled {
                context.saveGState()
                context.setShadow(offset: CGSize(width: 0, height: 1), blur: 6,
                                  color: tint.withAlphaComponent(dark ? 0.45 : 0.30).cgColor)
                tint.setFill()
                plate.fill()
                context.restoreGState()
            }
            context.saveGState()
            plate.addClip()
            if filled { context.clear(rect) }
            gradient(tint, filled ? 0.85 : (dark ? 0.30 : 0.20), filled ? 1 : (dark ? 0.14 : 0.08), in: rect, context)
            context.restoreGState()

            let configuration = NSImage.SymbolConfiguration(pointSize: iconSize * 0.5, weight: .semibold)
                .applying(.init(paletteColors: [filled ? .white : .black]))
            guard let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) else { return true }
            let box = NSRect(x: rect.midX - glyph.size.width / 2, y: rect.midY - glyph.size.height / 2,
                             width: glyph.size.width, height: glyph.size.height)
            context.beginTransparencyLayer(in: box, auxiliaryInfo: nil)
            glyph.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            if !filled {
                context.setBlendMode(.sourceIn)
                gradient(tint, 0.8, 1, in: box, context)
            }
            context.endTransparencyLayer()
            return true
        }
        let pixels = Int(side * scale)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return drawing }
        // Sized before the context is made, which takes its scale from it.
        bitmap.size = drawing.size
        guard let target = NSGraphicsContext(bitmapImageRep: bitmap) else { return drawing }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = target
        drawing.draw(in: NSRect(origin: .zero, size: drawing.size))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: drawing.size)
        image.addRepresentation(bitmap)
        chips.setObject(image, forKey: key)
        return image
    }

    private static func gradient(_ tint: NSColor, _ from: CGFloat, _ to: CGFloat, in rect: NSRect,
                                 _ context: CGContext) {
        let colors = [tint.withAlphaComponent(from).cgColor, tint.withAlphaComponent(to).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors,
                                        locations: [0, 1]) else { return }
        context.drawLinearGradient(gradient, start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// The same continuous corners SwiftUI draws.
    private static func shape(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(cgPath: RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath)
    }
}
