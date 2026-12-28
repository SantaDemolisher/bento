// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// What Return, Tab and Delete do in a note, where the list marks in front of
/// the words are drawn rather than shown. Each answers with one replacement,
/// or nil where the key means what it always does.
enum ScratchpadEditing {
    // MARK: Lines

    /// The line at `location` and where it is, without its line ending.
    static func line(at location: Int, in text: NSString,
                     inline: Bool = true) -> (line: ScratchpadLine, range: NSRange) {
        let range = contents(at: location, in: text)
        return (ScratchpadLine(units(range, in: text), in: openFence(before: range.location, in: text), inline: inline), range)
    }

    static func contents(at location: Int, in text: NSString) -> NSRange {
        var start = 0, end = 0
        text.getParagraphStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: location, length: 0))
        return NSRange(location: start, length: end - start)
    }

    static func units(_ range: NSRange, in text: NSString) -> [UInt16] {
        [UInt16](unsafeUninitializedCapacity: range.length) { buffer, count in
            if let base = buffer.baseAddress, range.length > 0 { text.getCharacters(base, range: range) }
            count = range.length
        }
    }

    /// The code block a line starting at `location` is inside. Only lines that
    /// hold a fence can change the answer, so a note without one costs a search.
    static func openFence(before location: Int, in text: NSString) -> ScratchpadFence? {
        var open: ScratchpadFence?
        var from = 0
        while from < location {
            let rest = NSRange(location: from, length: location - from)
            let hits = ["```", "~~~"].map { text.range(of: $0, options: .literal, range: rest).location }
            guard let hit = hits.min(), hit != NSNotFound else { break }
            let range = contents(at: hit, in: text)
            open = ScratchpadLine(units(range, in: text), in: open, inline: false).fence
            from = max(NSMaxRange(range), hit + 3)
        }
        return open
    }

    // MARK: Return

    /// The next item of a list, with the numbers below it moving on; an empty
    /// item steps out of the list. Bold and the rest close on the line that is
    /// left and open again on the new one.
    static func returnKey(in string: String, at location: Int) -> ScratchpadMarkEdit? {
        let text = string as NSString
        guard location <= text.length else { return nil }
        let (line, range) = line(at: location, in: text)
        let caret = location - range.location
        switch line.kind {
        case .fence, .rule:
            return nil
        case .code:
            // Code keeps its indentation.
            let lead = units(range, in: text).prefix(caret).prefix { $0 == 0x20 || $0 == 0x09 }
            return lead.isEmpty ? nil : replacing(NSRange(location: location, length: 0),
                                                  "\n" + String(decoding: lead, as: UTF16.self))
        case .body, .heading, .bullet, .numbered, .task:
            break
        }
        guard caret >= line.textStart else { return nil }
        let (head, tail, inset) = ScratchpadInlineText.split(units(range, in: text), from: line.textStart, at: caret)
        let prefix = text.substring(with: NSRange(location: range.location, length: line.textStart))
        let isEmpty = isBlank(head) && isBlank(tail)

        if line.isListItem {
            if isEmpty {
                if line.indent > 0 { return indent(in: string, selection: NSRange(location: location, length: 0), outdent: true) }
                let marks = String(prefix.utf16.prefix(line.indentStart)) ?? ""
                return edit(range, in: text, to: marks, caret: marks.utf16.count)
            }
            guard var list = List(around: NSRange(location: location, length: 0), in: text) else { return nil }
            list.split(head: head, tail: tail, caret: inset)
            return list.edit(in: text)
        }
        if line.quoteDepth > 0 {
            let marks = isEmpty ? outerQuote(of: prefix) : String(prefix.utf16.prefix(line.indentStart)) ?? ""
            let left = isEmpty ? marks : prefix + head + "\n" + marks
            return edit(range, in: text, to: left + tail, caret: left.utf16.count + inset)
        }
        if case .heading = line.kind, head.isEmpty, !tail.isEmpty {
            // Room above a heading, which stays one.
            return edit(range, in: text, to: "\n" + prefix + tail, caret: 1 + prefix.utf16.count)
        }
        // With nothing to close, an ordinary Return typed the ordinary way.
        let isPlain = (prefix + head).utf16.count == caret && caret + tail.utf16.count == range.length
        return isPlain ? nil : edit(range, in: text, to: prefix + head + "\n" + tail,
                                    caret: (prefix + head).utf16.count + 1 + inset)
    }

    // MARK: Tab

    /// Moves the list items the selection touches, and what is nested in them,
    /// in under the item above or back out beside their parent. Nil when no
    /// item is touched; an edit that changes nothing when there is nowhere to go.
    static func indent(in string: String, selection: NSRange, outdent: Bool) -> ScratchpadMarkEdit? {
        let text = string as NSString
        guard NSMaxRange(selection) <= text.length, var list = List(around: selection, in: text) else { return nil }
        list.shift(outdent: outdent)
        return list.edit(in: text)
    }

    // MARK: Delete

    /// Delete with the caret in front of a line's words takes its mark off: the
    /// item, heading or quote becomes ordinary text.
    static func deleteBackward(in string: String, at caret: Int) -> ScratchpadMarkEdit? {
        let text = string as NSString
        guard caret <= text.length else { return nil }
        let (line, range) = line(at: caret, in: text, inline: false)
        guard line.hasMarker, line.textStart > 0, caret - range.location <= line.textStart else { return nil }
        let prefix = text.substring(with: NSRange(location: range.location, length: line.textStart))
        let kept = line.markerStart < line.textStart
            ? text.substring(with: NSRange(location: range.location, length: line.indentStart)) : outerQuote(of: prefix)
        return edit(NSRange(location: range.location, length: line.textStart), in: text, to: kept, caret: kept.utf16.count)
    }

    /// Forward delete at the end of a line brings the next line's words up
    /// without the mark in front of them.
    static func deleteForward(in string: String, at caret: Int) -> ScratchpadMarkEdit? {
        let text = string as NSString
        guard caret < text.length else { return nil }
        let end = NSMaxRange(contents(at: caret, in: text))
        guard caret == end else { return nil }
        var next = 0
        text.getParagraphStart(nil, end: &next, contentsEnd: nil, for: NSRange(location: caret, length: 0))
        let (line, _) = line(at: next, in: text, inline: false)
        guard line.hasMarker, line.textStart > 0 else { return nil }
        return ScratchpadMarkEdit(range: NSRange(location: caret, length: next + line.textStart - caret), replacement: "",
                                  selection: NSRange(location: caret, length: 0))
    }

    // MARK: Caret

    /// Keeps the caret out of marks that are drawn rather than shown: stepping
    /// left from the words goes to the line above, and anything else lands in
    /// front of the words. The ends of a selection take the mark whole or not at all.
    static func snapped(_ proposed: NSRange, from old: NSRange, steppingLeft: Bool, in text: NSString,
                        line lineAt: (Int) -> (line: ScratchpadLine, start: Int)?) -> NSRange {
        func hidden(_ location: Int) -> NSRange? {
            guard let (line, start) = lineAt(location), line.hasMarker, line.textStart > 0 else { return nil }
            let range = NSRange(location: start, length: line.textStart)
            return location >= start && location < NSMaxRange(range) ? range : nil
        }
        if proposed.length == 0 {
            guard let mark = hidden(proposed.location) else { return proposed }
            guard steppingLeft, old.location == NSMaxRange(mark), mark.location > 0 else { return NSRange(location: NSMaxRange(mark), length: 0) }
            return NSRange(location: NSMaxRange(contents(at: mark.location - 1, in: text)), length: 0)
        }
        var start = proposed.location, end = NSMaxRange(proposed)
        if let mark = hidden(start), start > mark.location {
            start = start < old.location ? mark.location : NSMaxRange(mark)
        }
        if let mark = hidden(end), end > mark.location {
            end = end < NSMaxRange(old) ? mark.location : NSMaxRange(mark)
        }
        return NSRange(location: start, length: max(0, end - start))
    }

    // MARK: Edits

    static func replacing(_ range: NSRange, _ replacement: String) -> ScratchpadMarkEdit {
        ScratchpadMarkEdit(range: range, replacement: replacement,
                           selection: NSRange(location: range.location + replacement.utf16.count, length: 0))
    }

    /// `range` rewritten as `new`, narrowed to what differs, so undo and the
    /// editor only deal with what changed. `caret` counts from the range's start.
    static func edit(_ range: NSRange, in text: NSString, to new: String, caret: Int, length: Int = 0) -> ScratchpadMarkEdit {
        let old = units(range, in: text), next = Array(new.utf16)
        let shared = min(old.count, next.count)
        var front = 0
        while front < shared, old[front] == next[front] { front += 1 }
        var back = 0
        while back < shared - front, old[old.count - 1 - back] == next[next.count - 1 - back] { back += 1 }
        // Never between the halves of one character.
        if front > 0, UTF16.isLeadSurrogate(next[front - 1]) { front -= 1 }
        if back > 0, UTF16.isTrailSurrogate(next[next.count - back]) { back -= 1 }
        return ScratchpadMarkEdit(
            range: NSRange(location: range.location + front, length: old.count - front - back),
            replacement: String(decoding: next[front..<(next.count - back)], as: UTF16.self),
            selection: NSRange(location: range.location + caret, length: length))
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// `> > ` without its innermost mark.
    private static func outerQuote(of marks: String) -> String {
        guard let last = marks.lastIndex(of: ">") else { return "" }
        return String(marks[..<last])
    }
}

// MARK: - Lists

extension ScratchpadEditing {
    /// The run of list items around a selection, as rows that can move.
    private struct List {
        struct Row {
            /// Quote marks, which every row of the run shares.
            var quote: String
            var lead: String
            var indent: Int
            var marker: String
            var number: Int?
            var text: String
            var ending: String
            var isItem: Bool
            var moved = false

            var textColumn: Int { indent + (number == nil ? 2 : marker.prefix { !$0.isWhitespace }.count + 1) }

            mutating func move(to column: Int) {
                guard column != indent else { return }
                indent = max(0, column)
                lead = String(repeating: " ", count: indent)
            }

            mutating func renumber(_ next: Int) {
                marker = "\(next)" + marker.drop { $0.isNumber }
                number = next
            }

            /// The mark a new item beside this one starts with.
            var fresh: Row {
                var row = self
                if let box = row.marker.firstIndex(of: "[") { row.marker = String(row.marker[..<box]) + "[ ] " }
                return row
            }

            var written: String { quote + lead + marker + text + ending }
        }

        var rows: [Row]
        let range: NSRange
        /// The rows the selection starts and ends in, and how far into their
        /// words; -1 is the very start of the line.
        var first: (row: Int, offset: Int)
        var last: (row: Int, offset: Int)

        init?(around selection: NSRange, in text: NSString) {
            let (line, start) = ScratchpadEditing.line(at: selection.location, in: text, inline: false)
            // A selection that ends where a line starts leaves that line alone.
            var end = NSMaxRange(selection)
            if selection.length > 0, end > start.location, ScratchpadEditing.contents(at: end, in: text).location == end,
               end > NSMaxRange(start) { end -= 1 }
            let depth = line.quoteDepth
            var low = start.location, high = 0
            text.getParagraphStart(nil, end: &high, contentsEnd: nil, for: NSRange(location: selection.location, length: 0))

            func row(at location: Int) -> (row: Row, range: NSRange, next: Int, textStart: Int)? {
                var from = 0, next = 0, contentsEnd = 0
                text.getParagraphStart(&from, end: &next, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
                let units = ScratchpadEditing.units(NSRange(location: from, length: contentsEnd - from), in: text)
                let line = ScratchpadLine(units, inline: false)
                let words = line.isListItem ? line.textStart : line.markerStart
                guard line.quoteDepth == depth, line.isListItem || (line.indent > 0 && line.kind == .body && words < units.count)
                else { return nil }
                func string(_ low: Int, _ high: Int) -> String { String(decoding: units[low..<high], as: UTF16.self) }
                var number: Int?
                if case .numbered(let written) = line.kind { number = Int(written.dropLast()) }
                let marker = string(line.markerStart, words)
                return (Row(quote: string(0, line.indentStart), lead: string(line.indentStart, line.markerStart),
                            indent: line.indent, marker: marker, number: number, text: string(words, units.count),
                            ending: text.substring(with: NSRange(location: contentsEnd, length: next - contentsEnd)),
                            isItem: line.isListItem),
                        NSRange(location: from, length: contentsEnd - from), next, words)
            }

            guard line.fence == nil, line.kind != .code, row(at: selection.location) != nil else { return nil }
            while low > 0, row(at: low - 1) != nil {
                low = ScratchpadEditing.contents(at: low - 1, in: text).location
            }
            while high < text.length, let next = row(at: high) { high = max(next.next, high + 1) }

            rows = []
            first = (0, 0)
            last = (0, 0)
            var at = low
            var hasItem = false
            while at < high || rows.isEmpty, at <= text.length, let next = row(at: at) {
                func offset(_ location: Int) -> Int {
                    location == next.range.location && next.textStart > 0 ? -1 : max(0, location - next.range.location - next.textStart)
                }
                if selection.location >= next.range.location { first = (rows.count, offset(selection.location)) }
                if end >= next.range.location {
                    last = (rows.count, offset(end))
                    hasItem = hasItem || (selection.location <= NSMaxRange(next.range) && next.row.isItem)
                }
                rows.append(next.row)
                guard next.next > at else { break }
                at = next.next
            }
            guard hasItem else { return nil }
            range = NSRange(location: low, length: min(high, text.length) - low)
        }

        /// Cuts the first selected row in two. The box stays with its words.
        mutating func split(head: String, tail: String, caret: Int) {
            var above = rows[first.row], below = above.fresh
            if head.isEmpty { swap(&above, &below) }
            let ending = rows[last.row].ending
            above.text = head
            above.ending = above.ending.isEmpty ? "\n" : above.ending
            below.text = tail
            below.ending = ending
            rows.replaceSubrange(first.row...last.row, with: [above, below])
            first = (first.row + 1, caret)
            last = first
            renumber()
        }

        mutating func shift(outdent: Bool) {
            var index = first.row
            while index <= last.row {
                let indent = rows[index].indent
                let above = rows[..<index].last { $0.isItem && (outdent ? $0.indent < indent : $0.indent <= indent) }
                var target = indent
                if rows[index].isItem {
                    // In under the item beside it, or out beside the item it is under.
                    if outdent { target = above?.indent ?? 0 } else if let above, above.indent == indent { target = above.textColumn }
                }
                let nested = rows[(index + 1)...].prefix { $0.indent > indent }.count
                if target != indent {
                    for row in index...(index + nested) { rows[row].move(to: rows[row].indent + target - indent) }
                    rows[index].moved = true
                }
                index += rows[index].isItem ? nested + 1 : 1
            }
            renumber()
        }

        /// Every numbered list counts on from its first item.
        private mutating func renumber() {
            var levels: [(indent: Int, number: Int?)] = []
            for index in rows.indices where rows[index].isItem {
                let indent = rows[index].indent
                while let level = levels.last, level.indent > indent { levels.removeLast() }
                let above = levels.last?.indent == indent ? levels.removeLast().number : nil
                if let number = rows[index].number {
                    let next = min(above.map { $0 + 1 } ?? (rows[index].moved ? 1 : number), 999_999_999)
                    if next != number {
                        // A wider number carries what is nested under it along.
                        let nested = rows[(index + 1)...].prefix { $0.indent > indent }.count
                        let wider = "\(next)".count - "\(number)".count
                        rows[index].renumber(next)
                        if wider != 0, nested > 0 {
                            for row in (index + 1)...(index + nested) { rows[row].move(to: max(indent + 1, rows[row].indent + wider)) }
                        }
                    }
                }
                levels.append((indent, rows[index].number))
            }
        }

        func edit(in text: NSString) -> ScratchpadMarkEdit {
            var written = ""
            var caret = 0, end = 0
            for (index, row) in rows.enumerated() {
                let start = written.utf16.count
                let words = start + (row.quote + row.lead + row.marker).utf16.count
                if index == first.row { caret = first.offset < 0 ? start : words + first.offset }
                if index == last.row { end = last.offset < 0 ? start : words + last.offset }
                written += row.written
            }
            return ScratchpadEditing.edit(range, in: text, to: written, caret: caret, length: max(0, end - caret))
        }
    }
}
