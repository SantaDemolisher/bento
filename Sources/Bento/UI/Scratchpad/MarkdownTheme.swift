// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

extension NSAttributedString.Key {
    /// The `MarkdownLine` a paragraph was drawn from.
    static let markdownLine = NSAttributedString.Key("BentoMarkdownLine")
    /// Marks that take no room and are not drawn.
    static let markdownHidden = NSAttributedString.Key("BentoMarkdownHidden")
    /// Inline code, which gets a rounded ground of its own.
    static let markdownCode = NSAttributedString.Key("BentoMarkdownCode")
    /// The address behind a link's words.
    static let markdownLink = NSAttributedString.Key("BentoMarkdownLink")
}

/// A paragraph as it was last read. One object per paragraph, so its range is
/// the paragraph's own even beside another that reads the same.
final class MarkdownLine: NSObject {
    let line: ScratchpadLine
    /// The code block it starts in.
    let open: ScratchpadFence?

    init(line: ScratchpadLine, open: ScratchpadFence?) {
        self.line = line
        self.open = open
    }
}

/// How a note looks: every size steps from the one the pad is set to.
struct MarkdownTheme: Equatable {
    var size: CGFloat = 13
    var text: NSColor = .labelColor

    /// The island is always dark, whatever the Mac is set to.
    private var isIsland: Bool { text == .white }
    var secondary: NSColor { isIsland ? .white.withAlphaComponent(0.6) : .secondaryLabelColor }
    /// A mark that shows while the caret is on it.
    var faint: NSColor { isIsland ? .white.withAlphaComponent(0.35) : .tertiaryLabelColor }
    var ground: NSColor { isIsland ? .white.withAlphaComponent(0.1) : .labelColor.withAlphaComponent(0.07) }
    var bar: NSColor { isIsland ? .white.withAlphaComponent(0.25) : .labelColor.withAlphaComponent(0.18) }

    /// One column of indentation. A list item's words start two in, so what is
    /// nested under it lines up with them.
    var column: CGFloat { (size * 0.85).rounded() }
    var quoteStep: CGFloat { (size * 1.1).rounded() }
    var boxSize: CGFloat { size + 3 }
    var codeInset: CGFloat { 10 }

    /// Where a line's words start, from the edge of the text.
    func indent(of line: ScratchpadLine) -> CGFloat {
        let quote = CGFloat(line.quoteDepth) * quoteStep
        switch line.kind {
        case .bullet, .task: return quote + CGFloat(line.indent + 2) * column
        // Two digits fit where a bullet does; more push the words along.
        case .numbered(let number): return quote + CGFloat(line.indent + max(2, number.utf16.count - 1)) * column
        case .code, .fence: return codeInset
        case .body, .heading, .rule: return quote
        }
    }

    func font(for line: ScratchpadLine, _ style: ScratchpadInlineText.Style = []) -> NSFont {
        var size = size, weight = NSFont.Weight.regular
        if case .heading(let level) = line.kind {
            size += level == 1 ? 7 : level == 2 ? 4 : 1
            weight = level == 1 ? .bold : .semibold
        }
        let isCode = line.kind == .code || line.kind == .fence || style.contains(.code)
        // A point under the words, since monospace reads larger.
        var font = isCode
            ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: style.contains(.bold) ? .bold : weight)
            : NSFont.systemFont(ofSize: size, weight: style.contains(.bold) ? .bold : weight)
        if style.contains(.italic) {
            font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic)),
                          size: font.pointSize) ?? font
        }
        return font
    }

    /// What the whole line is set in, before anything inside it.
    func attributes(for line: ScratchpadLine) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = indent(of: line)
        paragraph.headIndent = paragraph.firstLineHeadIndent
        paragraph.lineSpacing = 2
        paragraph.paragraphSpacing = 2
        let font = font(for: line)
        var color = line.quoteDepth > 0 ? secondary : text
        switch line.kind {
        case .heading(let level):
            paragraph.paragraphSpacingBefore = level == 1 ? 6 : 5
        case .code:
            paragraph.tailIndent = -codeInset
            paragraph.paragraphSpacing = 0
        case .fence:
            paragraph.tailIndent = -codeInset
            paragraph.paragraphSpacing = line.fence == nil ? 4 : 1
            paragraph.paragraphSpacingBefore = line.fence == nil ? 0 : 4
            color = faint
        case .task(checked: true, _):
            color = secondary
        case .body, .bullet, .numbered, .task, .rule:
            break
        }
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }
}

/// Draws what the marks in front of a line stand for: bullets, numbers and
/// checkboxes, the bar beside a quote, the ground under code and the rule.
final class MarkdownLayoutManager: NSLayoutManager {
    var theme = MarkdownTheme()
    private var boxes: [Bool: NSImage] = [:]
    private var boxesSize: CGFloat = 0

    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, let container = textContainers.first, glyphs.length > 0 else {
            return super.drawBackground(forGlyphRange: glyphs, at: origin)
        }
        let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var lines: [(line: MarkdownLine, frame: NSRect, glyph: Int)] = []
        var location = characters.location
        while location < NSMaxRange(characters) {
            var paragraph = NSRange()
            guard let line = storage.attribute(.markdownLine, at: location, longestEffectiveRange: &paragraph,
                                               in: NSRange(location: 0, length: storage.length)) as? MarkdownLine else {
                location += 1
                continue
            }
            let range = glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
            let frame = lineFragmentRect(forGlyphAt: range.location, effectiveRange: nil)
                .union(lineFragmentRect(forGlyphAt: max(range.location, NSMaxRange(range) - 1), effectiveRange: nil))
            lines.append((line, frame.offsetBy(dx: origin.x, dy: origin.y), range.location))
            location = max(NSMaxRange(paragraph), location + 1)
        }

        let left = origin.x + container.lineFragmentPadding, right = origin.x + container.size.width - container.lineFragmentPadding
        drawCodeBlocks(lines.map { ($0.line, $0.frame) }, from: left, to: right, endsNote: NSMaxRange(characters) == storage.length)
        drawInlineCode(in: characters, storage: storage, container: container, at: origin)
        super.drawBackground(forGlyphRange: glyphs, at: origin)
        drawQuoteBars(lines.map { ($0.line.line.quoteDepth, $0.frame) }, from: left)
        for (line, frame, glyph) in lines {
            let baseline = frame.minY + self.location(forGlyphAt: glyph).y
            drawMark(of: line.line, at: left + theme.indent(of: line.line), baseline: baseline)
            if line.line.kind == .rule, storage.attribute(.markdownHidden, at: characterIndexForGlyph(at: glyph), effectiveRange: nil) != nil {
                theme.bar.setFill()
                let start = left + theme.indent(of: line.line)
                NSRect(x: start, y: (baseline - theme.size * 0.3).rounded(), width: right - start, height: 1).fill()
            }
        }
    }

    /// Where a task's checkbox is drawn, for the click on it.
    func boxFrame(of line: ScratchpadLine, words: CGFloat, baseline: CGFloat) -> NSRect {
        let size = theme.boxSize
        return NSRect(x: words - 2 * theme.column, y: (baseline - theme.size * 0.36 - size / 2).rounded(), width: size, height: size)
    }

    private func drawMark(of line: ScratchpadLine, at words: CGFloat, baseline: CGFloat) {
        let middle = words - 2 * theme.column + theme.boxSize / 2
        switch line.kind {
        case .bullet:
            // Dot, ring, square: the depth shows without counting.
            let size: CGFloat = max(4, (theme.size * 0.36).rounded())
            let dot = NSRect(x: middle - size / 2, y: baseline - theme.size * 0.26 - size / 2, width: size, height: size)
            theme.secondary.set()
            if line.indent == 0 {
                NSBezierPath(ovalIn: dot).fill()
            } else if line.indent < 4 {
                NSBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5)).stroke()
            } else {
                NSBezierPath(rect: dot.insetBy(dx: 0.25, dy: 0.25)).fill()
            }
        case .numbered(let number):
            let font = NSFont.monospacedDigitSystemFont(ofSize: theme.size, weight: .regular)
            let text = NSAttributedString(string: number, attributes: [.font: font, .foregroundColor: theme.secondary])
            text.draw(at: NSPoint(x: words - theme.column * 0.5 - text.size().width, y: baseline - font.ascender))
        case .task(let checked, _):
            box(checked)?.draw(in: boxFrame(of: line, words: words, baseline: baseline), from: .zero,
                               operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        case .body, .heading, .rule, .fence, .code:
            break
        }
    }

    /// The circles the formatted reading draws, so a task looks the same in both.
    private func box(_ checked: Bool) -> NSImage? {
        if boxesSize != theme.boxSize { (boxes, boxesSize) = ([:], theme.boxSize) }
        if let image = boxes[checked] { return image }
        let configuration = NSImage.SymbolConfiguration(pointSize: theme.boxSize, weight: .regular)
            .applying(checked ? .init(paletteColors: [.white, .controlAccentColor]) : .init(hierarchicalColor: theme.faint))
        let image = NSImage(systemSymbolName: checked ? "checkmark.circle.fill" : "circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = false
        boxes[checked] = image
        return image
    }

    /// One bar down all the lines of a quote, for each quote around them.
    private func drawQuoteBars(_ lines: [(depth: Int, frame: NSRect)], from left: CGFloat) {
        theme.bar.setFill()
        for depth in 0..<(lines.map(\.depth).max() ?? 0) {
            for run in lines.split(whereSeparator: { $0.depth <= depth }) {
                guard let first = run.first, let last = run.last else { continue }
                let bar = NSRect(x: left + CGFloat(depth) * theme.quoteStep, y: first.frame.minY, width: 3, height: last.frame.maxY - first.frame.minY)
                NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }

    /// One ground behind each block. Where only part of a block is being
    /// drawn, the ground runs on past the cut, so no corner shows there.
    private func drawCodeBlocks(_ lines: [(line: MarkdownLine, frame: NSRect)], from left: CGFloat, to right: CGFloat, endsNote: Bool) {
        var index = 0
        while index < lines.count {
            defer { index += 1 }
            guard [.code, .fence].contains(lines[index].line.line.kind) else { continue }
            let opens = lines[index].line.open == nil, top = lines[index].frame.minY
            while lines[index].line.line.fence != nil, index + 1 < lines.count { index += 1 }
            let closes = lines[index].line.line.fence == nil || (endsNote && index == lines.count - 1)
            let block = NSRect(x: left, y: top, width: right - left, height: lines[index].frame.maxY - top)
            NSGraphicsContext.saveGraphicsState()
            block.clip()
            theme.ground.setFill()
            NSBezierPath(roundedRect: NSRect(x: left, y: opens ? top : top - 20, width: block.width,
                                             height: block.height + (opens ? 0 : 20) + (closes ? 0 : 20)), xRadius: 7, yRadius: 7).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func drawInlineCode(in characters: NSRange, storage: NSTextStorage, container: NSTextContainer, at origin: NSPoint) {
        storage.enumerateAttribute(.markdownCode, in: characters) { value, range, _ in
            guard value != nil else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0, let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
            let baseline = location(forGlyphAt: glyphs.location).y
            theme.ground.setFill()
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                    in: container) { rect, _ in
                let line = NSRect(x: rect.minX + origin.x - 2, y: rect.minY + origin.y + baseline - font.ascender - 1,
                                  width: rect.width + 4, height: font.ascender - font.descender + 2)
                NSBezierPath(roundedRect: line, xRadius: 4, yRadius: 4).fill()
            }
        }
    }
}
