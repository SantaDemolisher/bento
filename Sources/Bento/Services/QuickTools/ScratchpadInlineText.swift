// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// A line's words with their formatting apart from them, so an edit works on
/// what is read rather than on the marks around it. Written back, every mark
/// it opens is closed, whatever was cut, joined or restyled.
struct ScratchpadInlineText {
    struct Style: OptionSet, Hashable {
        let rawValue: Int
        static let bold = Style(rawValue: 1)
        static let italic = Style(rawValue: 2)
        static let strikethrough = Style(rawValue: 4)
        static let underline = Style(rawValue: 8)
        static let code = Style(rawValue: 16)
        /// Marks that Markdown will not open or close against a space.
        static let hugging: [Style] = [.bold, .italic, .strikethrough]
    }

    /// One UTF-16 unit that is read, not a mark.
    struct Atom: Equatable {
        var unit: UInt16
        var style: Style = []
        var link: Int?
        var isEscaped = false
        /// Where it sits in the line it came from; -1 for one just typed.
        var offset = -1

        var isSpace: Bool { unit == 0x20 || unit == 0x09 || unit == 0xA0 }
    }

    /// What stands before and after a link's words.
    struct Link: Equatable {
        let open: [UInt16]
        let close: [UInt16]
    }

    var atoms: [Atom] = []
    private var links: [Link] = []
    private var italicMark = UInt16(ascii: "*")
    private var boldMark = UInt16(ascii: "*")

    /// Reads `line` from `start`, where its words begin.
    init(_ line: [UInt16], from start: Int) {
        guard start < line.count else { return }
        var hidden = [Bool](repeating: false, count: line.count)
        var styles = [Style](repeating: [], count: line.count)
        var link = [Int?](repeating: nil, count: line.count)
        var escaped = Set<Int>()
        for span in ScratchpadInline.spans(in: line, from: start) {
            for mark in span.marks { for index in mark.location..<NSMaxRange(mark) { hidden[index] = true } }
            let text = span.text.location..<NSMaxRange(span.text)
            switch span.kind {
            case .escape:
                escaped.insert(span.text.location)
            case .link:
                guard !span.marks.isEmpty else { continue }
                links.append(Link(open: Array(line[span.range.location..<text.lowerBound]),
                                  close: Array(line[text.upperBound..<NSMaxRange(span.range)])))
                for index in text { link[index] = links.count - 1 }
            case .bold, .italic, .underline, .strikethrough, .code:
                let style = span.kind.style
                if style == .bold { boldMark = line[span.range.location] }
                if style == .italic { italicMark = line[span.range.location] }
                for index in text { styles[index].insert(style) }
            }
        }
        atoms = (start..<line.count).filter { !hidden[$0] }.map {
            Atom(unit: line[$0], style: styles[$0], link: link[$0], isEscaped: escaped.contains($0), offset: $0)
        }
    }

    // MARK: Writing

    private struct Written {
        var units: [UInt16] = []
        /// Where each atom starts and ends, inside its marks.
        var starts: [Int] = []
        var ends: [Int] = []
    }

    private enum Mark: Hashable {
        case link(Int), underline, strikethrough, bold, italic, code

        static let ofStyle: [(Style, Mark)] = [(.underline, .underline), (.strikethrough, .strikethrough), (.bold, .bold), (.italic, .italic), (.code, .code)]
    }

    private static func marks(of atom: Atom) -> [Mark] {
        (atom.link.map { [.link($0)] } ?? []) + Mark.ofStyle.filter { atom.style.contains($0.0) }.map(\.1)
    }

    /// The line with its marks, in the first spelling that reads back as meant,
    /// or nil when Markdown has none, as for bold brackets inside a word.
    private func readable() -> Written? {
        let underscore = UInt16(ascii: "_"), star = UInt16(ascii: "*")
        // Where marks change around a space, the space can go without any.
        var apart = self
        for index in atoms.indices where atoms[index].isSpace {
            let before = atoms[..<index].last { !$0.isSpace }, after = atoms[index...].first { !$0.isSpace }
            if before?.style != after?.style || before?.link != after?.link {
                for style in Style.hugging { apart.atoms[index].style.remove(style) }
            }
        }
        for escapes in [false, true] {
            for line in [self, apart] {
                for (bold, italic) in [(boldMark, italicMark), (star, underscore), (underscore, star), (star, star)] {
                    let result = line.written(bold: bold, italic: italic, escapes: escapes)
                    if reads(result.units) { return result }
                }
            }
        }
        return nil
    }

    private func written() -> Written {
        readable() ?? written(bold: boldMark, italic: italicMark, escapes: false)
    }

    private func reads(_ units: [UInt16]) -> Bool {
        let read = ScratchpadInlineText(units, from: 0).atoms
        return read.count == atoms.count && zip(read, atoms).allSatisfy {
            $0.unit == $1.unit && ($0.isSpace || $0.style == $1.style) && ($0.link == nil) == ($1.link == nil)
        }
    }

    private func written(bold: UInt16, italic: UInt16, escapes: Bool) -> Written {
        var result = Written()
        var open: [Mark] = []
        var ticks: (count: Int, pads: Bool) = (1, false)
        let marks = atoms.map(Self.marks)

        func extent(_ mark: Mark, from index: Int) -> Int {
            marks[index...].prefix { $0.contains(mark) }.count
        }
        func write(_ mark: Mark, opening: Bool) {
            switch mark {
            case .link(let index): result.units += opening ? links[index].open : links[index].close
            case .underline: result.units += Array((opening ? "<u>" : "</u>").utf16)
            case .strikethrough: result.units += [UInt16(ascii: "~"), UInt16(ascii: "~")]
            case .bold: result.units += [bold, bold]
            case .italic: result.units.append(italic)
            case .code:
                let fence = [UInt16](repeating: UInt16(ascii: "`"), count: ticks.count)
                let pad: [UInt16] = ticks.pads ? [0x20] : []
                result.units += opening ? fence + pad : pad + fence
            }
        }

        for index in atoms.indices {
            let wanted = marks[index]
            var kept = open.firstIndex { !wanted.contains($0) } ?? open.count
            // Nothing opens inside code, so code closes for it and opens again.
            if wanted.contains(where: { !open.contains($0) }), let code = open.firstIndex(of: .code) { kept = min(kept, code) }
            for mark in open[kept...].reversed() { write(mark, opening: false) }
            open.removeSubrange(kept...)
            // What lasts longest goes outside, and code goes inside everything.
            let missing = wanted.enumerated().filter { !open.contains($0.element) }
                .map { (mark: $0.element, order: $0.element == .code ? Int.max : $0.offset, extent: extent($0.element, from: index)) }
                .sorted { $0.order == Int.max || $1.order == Int.max ? $0.order < $1.order
                    : ($1.extent, $0.order) < ($0.extent, $1.order) }
            for mark in missing.map(\.mark) {
                if mark == .code {
                    let code = atoms[index...].prefix { $0.style == atoms[index].style && $0.link == atoms[index].link }.map(\.unit)
                    let tick = UInt16(ascii: "`")
                    ticks = ((code.split { $0 != tick }.map(\.count).max() ?? 0) + 1, code.first == tick || code.last == tick)
                }
                write(mark, opening: true)
                open.append(mark)
            }
            let atom = atoms[index]
            let isLiteral = !atom.style.contains(.code) && (atom.isEscaped || (escapes && Self.isSpecial(atom.unit)))
            if isLiteral { result.units.append(UInt16(ascii: "\\")) }
            result.starts.append(result.units.count)
            result.units.append(atom.unit)
            result.ends.append(result.units.count)
        }
        for mark in open.reversed() { write(mark, opening: false) }
        return result
    }

    private static func isSpecial(_ unit: UInt16) -> Bool {
        "*_~`[]<\\".utf16.contains(unit)
    }

    /// Bold, italic and strikethrough stop at the words, not at the spaces around them.
    private mutating func hugWords() {
        for style in Style.hugging {
            var index = 0
            while index < atoms.count {
                guard atoms[index].style.contains(style) else { index += 1; continue }
                var end = index
                while end < atoms.count, atoms[end].style.contains(style) { end += 1 }
                var low = index, high = end
                while low < high, atoms[low].isSpace { atoms[low].style.remove(style); low += 1 }
                while high > low, atoms[high - 1].isSpace { atoms[high - 1].style.remove(style); high -= 1 }
                index = end
            }
        }
    }

    private static func string(_ units: [UInt16]) -> String { String(decoding: units, as: UTF16.self) }

    // MARK: Edits

    /// The words before and after a caret, each with its marks closed, and how
    /// far into the second the caret goes to stay inside them. A line whose
    /// marks the cut does not cross comes back as it was written.
    static func split(_ line: [UInt16], from start: Int, at caret: Int) -> (head: String, tail: String, caret: Int) {
        guard ScratchpadInline.spans(in: line, from: start).contains(where: {
            $0.range.location < caret && caret < NSMaxRange($0.range)
        }) else { return (string(Array(line[start..<caret])), string(Array(line[caret...])), 0) }
        var head = ScratchpadInlineText(line, from: start), tail = head
        head.atoms.removeAll { $0.offset >= caret }
        tail.atoms.removeAll { $0.offset < caret }
        head.hugWords()
        tail.hugWords()
        let rest = tail.written()
        return (string(head.written().units), string(rest.units), rest.starts.first ?? 0)
    }

    /// Puts `style` on the selected words, or takes it off when they all have it.
    /// Each line is marked by itself, since a mark cannot reach past its line.
    static func toggle(_ style: Style, in string: String, selection: NSRange) -> ScratchpadMarkEdit? {
        let text = string as NSString
        guard selection.length > 0, NSMaxRange(selection) <= text.length else { return nil }
        struct Piece { var line: ScratchpadInlineText; let prefix: [UInt16]; let ending: String; let chosen: Range<Int> }
        var pieces: [Piece] = []
        let whole = text.paragraphRange(for: selection)
        var location = whole.location
        var fence = ScratchpadEditing.openFence(before: location, in: text)
        while location < NSMaxRange(whole) {
            let range = ScratchpadEditing.contents(at: location, in: text)
            let units = ScratchpadEditing.units(range, in: text)
            let read = ScratchpadLine(units, in: fence, inline: false)
            fence = read.fence
            let isWords = ![.code, .fence, .rule].contains(read.kind)
            let line = ScratchpadInlineText(units, from: isWords ? read.textStart : units.count)
            var chosen = line.atoms.indices.filter {
                NSLocationInRange(range.location + line.atoms[$0].offset, selection)
            }
            while let first = chosen.first, line.atoms[first].isSpace { chosen.removeFirst() }
            while let last = chosen.last, line.atoms[last].isSpace { chosen.removeLast() }
            let next = NSMaxRange(text.paragraphRange(for: NSRange(location: location, length: 0)))
            pieces.append(Piece(line: line, prefix: isWords ? Array(units[..<read.textStart]) : units,
                                ending: text.substring(with: NSRange(location: NSMaxRange(range), length: next - NSMaxRange(range))),
                                chosen: (chosen.first ?? 0)..<((chosen.last ?? -1) + 1)))
            location = max(next, location + 1)
        }
        let words = pieces.flatMap { piece in piece.line.atoms[piece.chosen].filter { !$0.isSpace } }
        guard !words.isEmpty else { return nil }
        let removes = words.allSatisfy { $0.style.contains(style) }

        var written = ""
        var low: Int?, high = 0
        for piece in pieces {
            var line = piece.line
            for index in piece.chosen {
                if removes { line.atoms[index].style.remove(style) } else { line.atoms[index].style.insert(style) }
                if style == .code { line.atoms[index].isEscaped = removes && isSpecial(line.atoms[index].unit) }
            }
            line.hugWords()
            // Better no change than stray stars in the note.
            guard let result = line.readable() ?? (removes ? line.written() : nil) else { return nil }
            let start = written.utf16.count + piece.prefix.count
            if !piece.chosen.isEmpty {
                low = low ?? start + result.starts[piece.chosen.lowerBound]
                high = start + result.ends[piece.chosen.upperBound - 1]
            }
            written += Self.string(piece.prefix + result.units) + piece.ending
        }
        return ScratchpadEditing.edit(whole, in: text, to: written, caret: low ?? 0, length: high - (low ?? 0))
    }

    /// The formatting a letter typed at `caret` takes on from the text around it.
    static func style(at caret: Int, in line: ScratchpadLine) -> Style {
        line.spans.reduce(into: Style()) { style, span in
            if span.text.location <= caret, caret <= NSMaxRange(span.text), span.range != span.text { style.formUnion(span.kind.style) }
        }
    }

    /// The formatting that all of the words in `range` share.
    func common(in range: Range<Int>) -> Style {
        let words = atoms.filter { range.contains($0.offset) && !$0.isSpace }
        return words.dropFirst().reduce(words.first?.style ?? []) { $0.intersection($1.style) }
    }

    /// The formatting the first word in `range` has.
    static func firstStyle(in range: NSRange, of text: NSString) -> Style {
        let (line, whole) = ScratchpadEditing.line(at: range.location, in: text, inline: false)
        return ScratchpadInlineText(ScratchpadEditing.units(whole, in: text), from: line.textStart).atoms
            .first { whole.location + $0.offset >= range.location }?.style ?? []
    }

    /// Where the words before `caret` end, inside any marks that close after them.
    static func wordEnd(before caret: Int, in line: ScratchpadLine) -> Int {
        var end = caret
        while let span = line.spans.last(where: { $0.range != $0.text && NSMaxRange($0.text) < end && end <= NSMaxRange($0.range) }) {
            end = NSMaxRange(span.text)
        }
        return end
    }

    /// Types `typed` at the caret in `style`, whatever is around it. A space at
    /// the end of bold words waits outside them until the next word pulls it in.
    static func typing(_ typed: String, style: Style, in string: String, at caret: Int) -> ScratchpadMarkEdit {
        let text = string as NSString
        let (line, range) = ScratchpadEditing.line(at: caret, in: text, inline: false)
        var words = ScratchpadInlineText(ScratchpadEditing.units(range, in: text), from: line.textStart)
        let index = words.atoms.firstIndex { range.location + $0.offset >= caret } ?? words.atoms.count
        let before = index > 0 ? words.atoms[index - 1] : nil
        let link = index < words.atoms.count && words.atoms[index].link == before?.link ? before?.link : nil
        words.atoms.insert(contentsOf: typed.utf16.map { Atom(unit: $0, style: style, link: link) }, at: index)
        var space = index
        while space > 0, words.atoms[space - 1].isSpace { space -= 1 }
        if space > 0 {
            let shared = words.atoms[space - 1].style.intersection(style).subtracting(.code)
            for between in space..<index { words.atoms[between].style.formUnion(shared) }
        }
        words.hugWords()
        let result = words.written()
        let prefix = text.substring(with: NSRange(location: range.location, length: line.textStart))
        return ScratchpadEditing.edit(range, in: text, to: prefix + Self.string(result.units),
                                      caret: line.textStart + (result.ends.isEmpty ? 0 : result.ends[index + typed.utf16.count - 1]))
    }

    /// Deletes `range` without leaving half a mark behind, or nil when no mark
    /// is cut and an ordinary deletion does.
    static func deleting(_ range: NSRange, in string: String) -> ScratchpadMarkEdit? {
        let text = string as NSString
        guard range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        let (first, firstRange) = ScratchpadEditing.line(at: range.location, in: text)
        let (last, lastRange) = ScratchpadEditing.line(at: NSMaxRange(range), in: text)
        let low = range.location - firstRange.location, high = NSMaxRange(range) - lastRange.location
        let isOneLine = firstRange.location == lastRange.location
        // Words joined to the line above come without the mark in front of them.
        let joins = !isOneLine && low > first.textStart && last.hasMarker && high < last.textStart
        let units = ScratchpadEditing.units(firstRange, in: text), lastUnits = ScratchpadEditing.units(lastRange, in: text)
        func cuts(_ line: ScratchpadLine, _ units: [UInt16], _ low: Int, _ high: Int) -> Bool {
            line.spans.contains { span in
                let whole = low <= span.range.location && NSMaxRange(span.range) <= high
                var inside = span.text.location <= low && high <= NSMaxRange(span.text) && high - low < span.text.length
                // Nor may what is left start or end in a space.
                if inside, low == span.text.location, units[high] == 0x20 { inside = false }
                if inside, high == NSMaxRange(span.text), units[low - 1] == 0x20 { inside = false }
                let apart = high <= span.range.location || NSMaxRange(span.range) <= low
                if case .link = span.kind, low >= NSMaxRange(span.text) { return false }
                return !(whole || inside || apart)
            }
        }
        guard low >= first.textStart, joins || cuts(first, units, low, isOneLine ? high : first.length)
                || (!isOneLine && cuts(last, lastUnits, 0, high)) else { return nil }
        var words = ScratchpadInlineText(units, from: first.textStart)
        var rest = ScratchpadInlineText(lastUnits, from: last.textStart)
        words.atoms.removeAll { $0.offset >= low }
        rest.atoms.removeAll { $0.offset < high }
        let kept = words.atoms.count
        for index in rest.atoms.indices { rest.atoms[index].link? += isOneLine ? 0 : words.links.count }
        if !isOneLine { words.links += rest.links }
        words.atoms += rest.atoms
        words.hugWords()
        let result = words.written()
        let whole = NSRange(location: firstRange.location, length: NSMaxRange(lastRange) - firstRange.location)
        let prefix = text.substring(with: NSRange(location: firstRange.location, length: first.textStart))
        let caret = kept > 0 ? result.ends[kept - 1] : result.starts.first ?? 0
        return ScratchpadEditing.edit(whole, in: text, to: prefix + Self.string(result.units), caret: first.textStart + caret)
    }

    /// The pair of marks one of which holds the character at `index`, taken
    /// off: deleting half of a mark deletes the formatting, not its spelling.
    static func unwrapping(at index: Int, in string: String) -> ScratchpadMarkEdit? {
        let text = string as NSString
        guard index >= 0, index < text.length else { return nil }
        let (line, range) = ScratchpadEditing.line(at: index, in: text)
        let offset = index - range.location
        guard let span = line.spans.last(where: { span in
            !span.kind.style.isEmpty && span.marks.contains { NSLocationInRange(offset, $0) }
        }) else { return nil }
        let words = text.substring(with: NSRange(location: range.location + span.text.location, length: span.text.length))
        return ScratchpadEditing.edit(NSRange(location: range.location + span.range.location, length: span.range.length), in: text,
                                      to: words, caret: offset < span.text.location ? 0 : words.utf16.count)
    }
}

extension ScratchpadSpan.Kind {
    /// The formatting this span gives its words; none for a link or an escape.
    var style: ScratchpadInlineText.Style {
        switch self {
        case .bold: return .bold
        case .italic: return .italic
        case .underline: return .underline
        case .strikethrough: return .strikethrough
        case .code: return .code
        case .link, .escape: return []
        }
    }
}
