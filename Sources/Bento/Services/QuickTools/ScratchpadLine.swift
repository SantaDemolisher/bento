// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// A styled run inside a line of a note: `range` with its marks, `text`
/// without them. Offsets are UTF-16 units from the start of the line.
struct ScratchpadSpan: Equatable {
    enum Kind: Equatable {
        case bold, italic, underline, strikethrough, code
        case link(String)
        /// A backslash and the character it keeps as plain text.
        case escape
    }

    let kind: Kind
    let range: NSRange
    let text: NSRange

    /// The marks on either side of the text; empty for a bare address.
    var marks: [NSRange] {
        [NSRange(location: range.location, length: text.location - range.location),
         NSRange(location: NSMaxRange(text), length: NSMaxRange(range) - NSMaxRange(text))].filter { $0.length > 0 }
    }
}

/// The ``` or ~~~ that opened a code block. Only as many of the same mark
/// close it again.
struct ScratchpadFence: Equatable {
    let mark: UInt16
    let count: Int
}

/// One line of a note, read the way the editor draws it. A line stands by
/// itself, so an edit only ever needs the lines it touches read again; the one
/// thing a line has to be told is whether a code block is open above it.
struct ScratchpadLine: Equatable {
    enum Kind: Equatable {
        case body
        case heading(Int)
        case bullet
        /// The number as written, "12." or "3)".
        case numbered(String)
        /// `box` is where the `[` sits in the line.
        case task(checked: Bool, box: Int)
        case rule
        /// The ``` line that opens or closes a code block.
        case fence
        case code
    }

    var kind: Kind
    /// The code block still open once this line ends.
    var fence: ScratchpadFence?
    var quoteDepth = 0
    /// Where the line's own indentation starts, after the quote marks.
    var indentStart = 0
    /// Its width in columns, a tab reaching the next multiple of four.
    var indent = 0
    /// Where the bullet, number or `#` sits: after quote marks and indentation.
    var markerStart = 0
    /// Where the words start: after quote marks, indentation and marker.
    var textStart = 0
    var length = 0
    var spans: [ScratchpadSpan] = []

    var isListItem: Bool {
        switch kind {
        case .bullet, .numbered, .task: return true
        case .body, .heading, .rule, .fence, .code: return false
        }
    }

    /// Whether the line has a mark in front of its words that the editor
    /// draws instead of showing.
    var hasMarker: Bool {
        if isListItem || quoteDepth > 0 { return true }
        if case .heading = kind { return true }
        return false
    }

    /// Columns up to the words of a list item, where an item nested under it starts.
    var textColumn: Int {
        switch kind {
        case .bullet, .task: return indent + 2
        case .numbered(let number): return indent + number.utf16.count + 1
        default: return indent
        }
    }

    init(_ text: String, in open: ScratchpadFence? = nil) {
        self.init(Array(text.utf16), in: open)
    }

    /// `line` without its line ending. `inline` off skips the bold, italic and
    /// links, for callers that only move lines about.
    init(_ line: [UInt16], in open: ScratchpadFence? = nil, inline: Bool = true) {
        length = line.count
        kind = .body
        var index = 0
        // `>`, each with one space of its own.
        while open == nil {
            var next = index
            while next < line.count, Self.isBlank(line[next]) { next += 1 }
            guard next < line.count, line[next] == UInt16(ascii: ">") else { break }
            quoteDepth += 1
            index = next + 1
            if index < line.count, line[index] == UInt16(ascii: " ") { index += 1 }
        }
        indentStart = index
        while index < line.count, Self.isBlank(line[index]) {
            indent = line[index] == UInt16(ascii: "\t") ? (indent / 4 + 1) * 4 : indent + 1
            index += 1
        }
        markerStart = index
        if let open {
            let closes = Self.fence(line, from: index).map {
                $0.mark == open.mark && $0.count >= open.count
                    && line[(index + $0.count)...].allSatisfy(Self.isBlank)
            } ?? false
            kind = closes ? .fence : .code
            fence = closes ? nil : open
            (indent, indentStart, markerStart) = (0, 0, 0)
            return
        }
        if let opened = Self.fence(line, from: index) {
            kind = .fence
            fence = opened
            return
        }
        if let heading = Self.heading(line, from: index) {
            kind = .heading(heading)
            textStart = index + heading + 1
        } else if Self.isRule(line, from: index) {
            kind = .rule
            textStart = index
            return
        } else if let item = Self.listItem(line, from: index) {
            kind = item.kind
            textStart = item.textStart
        } else {
            // Leading space in ordinary text is the writer's own.
            textStart = quoteDepth > 0 ? indentStart : 0
        }
        if inline { spans = ScratchpadInline.spans(in: line, from: textStart) }
    }

    // MARK: Blocks

    private static func isBlank(_ unit: UInt16) -> Bool { unit == 0x20 || unit == 0x09 }

    private static func isDigit(_ unit: UInt16) -> Bool { (0x30...0x39).contains(unit) }

    /// Three backticks or tildes; a backtick later on makes it inline code.
    private static func fence(_ line: [UInt16], from index: Int) -> ScratchpadFence? {
        guard index < line.count, line[index] == UInt16(ascii: "`") || line[index] == UInt16(ascii: "~") else { return nil }
        let mark = line[index]
        let count = line[index...].prefix { $0 == mark }.count
        guard count >= 3, mark != UInt16(ascii: "`") || !line[(index + count)...].contains(mark) else { return nil }
        return ScratchpadFence(mark: mark, count: count)
    }

    private static func heading(_ line: [UInt16], from index: Int) -> Int? {
        let hashes = line[index...].prefix { $0 == UInt16(ascii: "#") }.count
        let after = index + hashes
        guard (1...6).contains(hashes), after < line.count, isBlank(line[after]) else { return nil }
        return hashes
    }

    private static func isRule(_ line: [UInt16], from index: Int) -> Bool {
        guard index < line.count, let mark = line[index...].first,
              [UInt16(ascii: "-"), UInt16(ascii: "*"), UInt16(ascii: "_")].contains(mark) else { return false }
        var count = 0
        for unit in line[index...] {
            if unit == mark { count += 1 } else if !isBlank(unit) { return false }
        }
        return count >= 3
    }

    private static func listItem(_ line: [UInt16], from index: Int) -> (kind: Kind, textStart: Int)? {
        guard index < line.count else { return nil }
        if [UInt16(ascii: "-"), UInt16(ascii: "*"), UInt16(ascii: "+")].contains(line[index]) {
            guard index + 1 < line.count, isBlank(line[index + 1]) else { return nil }
            let start = index + 2
            if let box = box(line, from: start) {
                return (.task(checked: box.checked, box: start), box.end)
            }
            return (.bullet, start)
        }
        let digits = line[index...].prefix(while: isDigit)
        let after = index + digits.count
        guard (1...9).contains(digits.count), after + 1 < line.count, isBlank(line[after + 1]),
              line[after] == UInt16(ascii: ".") || line[after] == UInt16(ascii: ")") else { return nil }
        return (.numbered(String(decoding: line[index...after], as: UTF16.self)), after + 2)
    }

    /// `[ ]`, `[x]`, `[X]` or `[]`, then a space or the end of the line.
    private static func box(_ line: [UInt16], from index: Int) -> (checked: Bool, end: Int)? {
        guard index + 1 < line.count, line[index] == UInt16(ascii: "[") else { return nil }
        var close = index + 1
        var checked = false
        if line[close] != UInt16(ascii: "]") {
            let mark = line[close]
            checked = mark == UInt16(ascii: "x") || mark == UInt16(ascii: "X")
            guard checked || mark == 0x20 else { return nil }
            close += 1
        }
        guard close < line.count, line[close] == UInt16(ascii: "]") else { return nil }
        guard close + 1 < line.count else { return (checked, close + 1) }
        return isBlank(line[close + 1]) ? (checked, close + 2) : nil
    }
}

/// The inline half of Markdown: bold, italic, strikethrough, code, links and
/// `<u>`, by CommonMark's own rules, so the editor and the formatted reading
/// agree on what a star means.
enum ScratchpadInline {
    private struct Delimiter {
        let mark: UInt16
        var low: Int
        var high: Int
        let original: Int
        let opens: Bool
        let closes: Bool
        var count: Int { high - low }
    }

    private struct Bracket {
        let position: Int
        let isImage: Bool
        let delimiters: Int
        var isActive = true
    }

    static func spans(in line: [UInt16], from start: Int) -> [ScratchpadSpan] {
        var spans: [ScratchpadSpan] = []
        var delimiters: [Delimiter] = []
        var brackets: [Bracket] = []
        var underlines: [Int] = []
        var index = start

        func add(_ kind: ScratchpadSpan.Kind, _ low: Int, _ textLow: Int, _ textHigh: Int, _ high: Int) {
            spans.append(ScratchpadSpan(kind: kind, range: NSRange(location: low, length: high - low),
                                        text: NSRange(location: textLow, length: textHigh - textLow)))
        }

        while index < line.count {
            let unit = line[index]
            switch unit {
            case UInt16(ascii: "\\"):
                if index + 1 < line.count, isASCIIPunctuation(line[index + 1]) {
                    add(.escape, index, index + 1, index + 2, index + 2)
                    index += 2
                } else {
                    index += 1
                }
            case UInt16(ascii: "`"):
                let length = run(of: unit, in: line, from: index)
                var search = index + length
                var close: Int?
                while search < line.count {
                    guard line[search] == unit else { search += 1; continue }
                    let closing = run(of: unit, in: line, from: search)
                    if closing == length { close = search; break }
                    search += closing
                }
                if let close {
                    add(.code, index, index + length, close, close + length)
                    index = close + length
                } else {
                    index += length
                }
            case UInt16(ascii: "<"):
                if matches("<u>", line, index) {
                    underlines.append(index)
                    index += 3
                } else if matches("</u>", line, index) {
                    if let open = underlines.popLast(), index > open + 3 { add(.underline, open, open + 3, index, index + 4) }
                    index += 4
                } else if let end = line[index...].firstIndex(of: UInt16(ascii: ">")),
                          isAddress(line, index + 1), !line[index..<end].contains(where: isWhitespace) {
                    add(.link(string(line, index + 1, end)), index, index + 1, end, end + 1)
                    index = end + 1
                } else {
                    index += 1
                }
            case UInt16(ascii: "["):
                brackets.append(Bracket(position: index, isImage: index > start && line[index - 1] == UInt16(ascii: "!"),
                                        delimiters: delimiters.count))
                index += 1
            case UInt16(ascii: "]"):
                guard let open = brackets.popLast(), open.isActive, let link = destination(line, from: index + 1) else {
                    index += 1
                    continue
                }
                if !open.isImage, index > open.position + 1 {
                    var inside = Array(delimiters[open.delimiters...])
                    emphasis(&inside, into: &spans)
                    add(.link(link.url), open.position, open.position + 1, index, link.end)
                    // A link holds no other link.
                    for other in brackets.indices { brackets[other].isActive = false }
                }
                delimiters.removeSubrange(open.delimiters...)
                index = link.end
            case UInt16(ascii: "*"), UInt16(ascii: "_"), UInt16(ascii: "~"):
                let length = run(of: unit, in: line, from: index)
                delimiters.append(delimiter(line, index, length, from: start))
                index += length
            case UInt16(ascii: "h"), UInt16(ascii: "H"):
                if isAddress(line, index), index == start || !isWord(line[index - 1]), let end = addressEnd(line, from: index) {
                    add(.link(string(line, index, end)), index, index, end, end)
                    index = end
                } else {
                    index += 1
                }
            default:
                index += 1
            }
        }
        emphasis(&delimiters, into: &spans)
        return spans.sorted {
            ($0.range.location, -$0.range.length) < ($1.range.location, -$1.range.length)
        }
    }

    // MARK: Emphasis

    private static func delimiter(_ line: [UInt16], _ index: Int, _ length: Int, from start: Int) -> Delimiter {
        // `~~` next to `**` is looked through, so one can wrap the other.
        let tilde = UInt16(ascii: "~"), isTilde = line[index] == tilde
        let before = line[start..<index].last { isTilde || $0 != tilde }
        let after = line[(index + length)...].first { isTilde || $0 != tilde }
        let blankBefore = before.map(isWhitespace) ?? true, blankAfter = after.map(isWhitespace) ?? true
        let markBefore = before.map(isPunctuation) ?? false, markAfter = after.map(isPunctuation) ?? false
        let left = !blankAfter && (!markAfter || blankBefore || markBefore)
        let right = !blankBefore && (!markBefore || blankAfter || markAfter)
        let mark = line[index]
        // An underscore inside a word is part of the word.
        let isUnderscore = mark == UInt16(ascii: "_")
        return Delimiter(mark: mark, low: index, high: index + length, original: length,
                         opens: isUnderscore ? left && (!right || markBefore) : left,
                         closes: isUnderscore ? right && (!left || markAfter) : right)
    }

    /// CommonMark's "process emphasis": each closer takes the nearest opener
    /// it can pair with, and what sat between them unpaired is plain text.
    private static func emphasis(_ delimiters: inout [Delimiter], into spans: inout [ScratchpadSpan]) {
        // Where the search for an opener stops, by mark, closer length and
        // whether the closer also opens, so a long line stays quick.
        var bottoms: [Int: Int] = [:]
        var closer = 0
        while closer < delimiters.count {
            let close = delimiters[closer]
            guard close.closes, close.count > 0 else { closer += 1; continue }
            let key = Int(close.mark) * 8 + (close.original % 3) * 2 + (close.opens ? 1 : 0)
            let bottom = bottoms[key] ?? 0
            var opener = closer - 1
            var found = false
            while opener >= bottom {
                let open = delimiters[opener]
                if open.mark == close.mark, open.opens, open.count > 0 {
                    if close.mark == UInt16(ascii: "~") {
                        found = open.count == close.count && close.count <= 2
                    } else {
                        let odd = (open.closes || close.opens) && (open.original + close.original) % 3 == 0
                            && !(open.original % 3 == 0 && close.original % 3 == 0)
                        found = !odd
                    }
                    if found { break }
                }
                opener -= 1
            }
            guard found else {
                bottoms[key] = closer
                closer += 1
                continue
            }
            let isStrike = close.mark == UInt16(ascii: "~")
            let used = isStrike ? close.count : min(delimiters[opener].count, close.count) >= 2 ? 2 : 1
            let low = delimiters[opener].high - used, high = close.low + used
            spans.append(ScratchpadSpan(kind: isStrike ? .strikethrough : used == 2 ? .bold : .italic,
                                        range: NSRange(location: low, length: high - low),
                                        text: NSRange(location: low + used, length: high - low - used * 2)))
            delimiters[opener].high -= used
            delimiters[closer].low += used
            for between in (opener + 1)..<closer { delimiters[between].high = delimiters[between].low }
            if delimiters[closer].count == 0 { closer += 1 }
        }
    }

    // MARK: Links

    /// `(address)` or `(address "title")` right after a label.
    private static func destination(_ line: [UInt16], from index: Int) -> (url: String, end: Int)? {
        guard index < line.count, line[index] == UInt16(ascii: "(") else { return nil }
        var cursor = index + 1
        while cursor < line.count, isWhitespace(line[cursor]) { cursor += 1 }
        let low = cursor
        var depth = 0
        while cursor < line.count, !isWhitespace(line[cursor]) {
            if line[cursor] == UInt16(ascii: "\\"), cursor + 1 < line.count { cursor += 2; continue }
            if line[cursor] == UInt16(ascii: "(") { depth += 1 }
            if line[cursor] == UInt16(ascii: ")") {
                if depth == 0 { break }
                depth -= 1
            }
            cursor += 1
        }
        guard depth == 0, cursor <= line.count else { return nil }
        let url = string(line, low, min(cursor, line.count))
        while cursor < line.count, isWhitespace(line[cursor]) { cursor += 1 }
        if cursor < line.count, line[cursor] == UInt16(ascii: "\"") || line[cursor] == UInt16(ascii: "'") {
            let quote = line[cursor]
            guard let close = line[(cursor + 1)...].firstIndex(of: quote) else { return nil }
            cursor = close + 1
            while cursor < line.count, isWhitespace(line[cursor]) { cursor += 1 }
        }
        guard cursor < line.count, line[cursor] == UInt16(ascii: ")") else { return nil }
        return (url, cursor + 1)
    }

    private static func isAddress(_ line: [UInt16], _ index: Int) -> Bool {
        matches("https://", line, index) || matches("http://", line, index)
    }

    /// A bare address ends before the punctuation of the sentence it is in,
    /// and before a bracket it did not open.
    private static func addressEnd(_ line: [UInt16], from index: Int) -> Int? {
        var end = index
        while end < line.count, !isWhitespace(line[end]), line[end] != UInt16(ascii: "<") { end += 1 }
        trimming: while end > index {
            switch line[end - 1] {
            case UInt16(ascii: ")"):
                let address = line[index..<end]
                guard address.filter({ $0 == UInt16(ascii: ")") }).count > address.filter({ $0 == UInt16(ascii: "(") }).count
                else { break trimming }
                end -= 1
            case UInt16(ascii: "."), UInt16(ascii: ","), UInt16(ascii: ";"), UInt16(ascii: ":"), UInt16(ascii: "!"),
                 UInt16(ascii: "?"), UInt16(ascii: "'"), UInt16(ascii: "\""), UInt16(ascii: "*"), UInt16(ascii: "_"),
                 UInt16(ascii: "~"), UInt16(ascii: "]"):
                end -= 1
            default:
                break trimming
            }
        }
        let scheme = matches("https://", line, index) ? 8 : 7
        return end > index + scheme ? end : nil
    }

    // MARK: Characters

    private static func run(of unit: UInt16, in line: [UInt16], from index: Int) -> Int {
        var end = index
        while end < line.count, line[end] == unit { end += 1 }
        return end - index
    }

    /// `text` is lower case ASCII; the line may use either case.
    private static func matches(_ text: StaticString, _ line: [UInt16], _ index: Int) -> Bool {
        let count = text.utf8CodeUnitCount
        guard index >= 0, index + count <= line.count else { return false }
        return text.withUTF8Buffer { bytes in
            for offset in 0..<count {
                var unit = line[index + offset]
                if (0x41...0x5A).contains(unit) { unit += 0x20 }
                if unit != UInt16(bytes[offset]) { return false }
            }
            return true
        }
    }

    private static func string(_ line: [UInt16], _ low: Int, _ high: Int) -> String {
        String(decoding: line[low..<max(low, high)], as: UTF16.self)
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == 0x20 || (0x09...0x0D).contains(unit) || unit == 0xA0 || (0x2000...0x200A).contains(unit)
            || unit == 0x202F || unit == 0x205F || unit == 0x3000 || unit == 0x1680
    }

    private static func isASCIIPunctuation(_ unit: UInt16) -> Bool {
        (0x21...0x2F).contains(unit) || (0x3A...0x40).contains(unit) || (0x5B...0x60).contains(unit)
            || (0x7B...0x7E).contains(unit)
    }

    private static func isPunctuation(_ unit: UInt16) -> Bool {
        if unit < 0x80 { return isASCIIPunctuation(unit) }
        guard let scalar = Unicode.Scalar(unit) else { return false }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
             .finalPunctuation, .otherPunctuation: return true
        default: return false
        }
    }

    private static func isWord(_ unit: UInt16) -> Bool {
        (0x30...0x39).contains(unit) || (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit) || unit >= 0x80
    }
}

extension UInt16 {
    init(ascii scalar: Unicode.Scalar) { self = UInt16(UInt8(ascii: scalar)) }
}
