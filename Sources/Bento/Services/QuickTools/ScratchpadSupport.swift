// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// How long each scratchpad keeps text that nobody edits. The check runs only
/// when the panel opens, against the stored edit dates, so the feature needs
/// no timer at all.
enum ScratchpadRetention: String, CaseIterable {
    case never
    case day
    case week
    case month

    /// Seconds the text may sit unedited before it clears; nil keeps forever.
    var maxIdleInterval: TimeInterval? {
        switch self {
        case .never: return nil
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        }
    }

    /// Corrupt or unknown stored values fall back to keeping the text.
    static func sanitized(_ rawValue: String?) -> ScratchpadRetention {
        guard let rawValue,
              let retention = ScratchpadRetention(rawValue: rawValue) else {
            return .never
        }
        return retention
    }
}

struct ScratchpadMarkdownBlock: Equatable {
    enum Kind: Equatable {
        case paragraph
        case heading(Int)
        case unorderedListItem(depth: Int)
        /// A `- [ ]` or `- [x]` item; `box` is the UTF-16 offset of its `[`
        /// in the text, so a click edits the very box it was drawn from.
        case taskListItem(depth: Int, checked: Bool, box: Int)
        case orderedListItem(ordinal: Int, depth: Int)
        case quote(depth: Int)
        case code
        case thematicBreak
    }

    let kind: Kind
    let containerID: Int?
    let text: AttributedString
    /// The quotes around a list item, which its reading keeps ahead of its
    /// marker; a quote's own paragraphs carry their depth in `kind`.
    var quoteDepth = 0
}

struct ScratchpadPad: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var text: String
    var modifiedAt: Date?
}

/// The whole scratchpad state travels as one small document. Stable ids keep
/// selection independent from names, while array order is the tab order.
struct ScratchpadDocument: Codable, Equatable {
    /// Keeps the tab strip and Settings backup deliberately small without
    /// imposing a limit on the text inside any pad.
    static let maximumPadCount = 12
    static let maximumNameLength = 40

    var pads: [ScratchpadPad]
    var selectedID: UUID

    static func initial(defaultName: String,
                        id: UUID = UUID(),
                        text: String = "",
                        modifiedAt: Date? = nil) -> ScratchpadDocument {
        let name = ScratchpadSupport.nextPadName(defaultName: defaultName, existingNames: [])
        let pad = ScratchpadPad(id: id,
                                name: name,
                                text: text,
                                modifiedAt: text.isEmpty ? nil : modifiedAt)
        return ScratchpadDocument(pads: [pad], selectedID: pad.id)
    }

    static func decoded(_ data: Data?, defaultName: String) -> ScratchpadDocument? {
        guard let data,
              let decoded = try? JSONDecoder().decode(ScratchpadDocument.self, from: data)
        else { return nil }
        return decoded.sanitized(defaultName: defaultName)
    }

    func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    func sanitized(defaultName: String) -> ScratchpadDocument {
        var seen = Set<UUID>()
        var cleanPads: [ScratchpadPad] = []
        for pad in pads.prefix(Self.maximumPadCount) where seen.insert(pad.id).inserted {
            let fallback = ScratchpadSupport.nextPadName(defaultName: defaultName,
                                                         existingNames: cleanPads.map(\.name))
            let name = ScratchpadSupport.sanitizedPadName(pad.name)
            cleanPads.append(ScratchpadPad(id: pad.id,
                                           name: name.isEmpty ? fallback : name,
                                           text: pad.text,
                                           modifiedAt: pad.text.isEmpty ? nil : pad.modifiedAt))
        }
        guard !cleanPads.isEmpty else { return .initial(defaultName: defaultName) }
        let selection = cleanPads.contains(where: { $0.id == selectedID })
            ? selectedID : cleanPads[0].id
        return ScratchpadDocument(pads: cleanPads, selectedID: selection)
    }

    func addingPad(defaultName: String, id: UUID = UUID()) -> ScratchpadDocument? {
        guard pads.count < Self.maximumPadCount else { return nil }
        var next = self
        let name = ScratchpadSupport.nextPadName(defaultName: defaultName,
                                                 existingNames: pads.map(\.name))
        next.pads.append(ScratchpadPad(id: id, name: name, text: "", modifiedAt: nil))
        next.selectedID = id
        return next
    }

    func selecting(_ id: UUID) -> ScratchpadDocument? {
        guard pads.contains(where: { $0.id == id }) else { return nil }
        var next = self
        next.selectedID = id
        return next
    }

    func renaming(_ id: UUID, to proposedName: String) -> ScratchpadDocument? {
        let name = ScratchpadSupport.sanitizedPadName(proposedName)
        guard !name.isEmpty, let index = pads.firstIndex(where: { $0.id == id }) else { return nil }
        var next = self
        next.pads[index].name = name
        return next
    }

    func removing(_ id: UUID) -> ScratchpadDocument? {
        guard pads.count > 1, let index = pads.firstIndex(where: { $0.id == id }) else { return nil }
        var next = self
        next.pads.remove(at: index)
        if selectedID == id {
            next.selectedID = next.pads[min(index, next.pads.count - 1)].id
        }
        return next
    }

    mutating func updateSelectedText(_ text: String, modifiedAt: Date) {
        guard let index = pads.firstIndex(where: { $0.id == selectedID }),
              pads[index].text != text else { return }
        pads[index].text = text
        pads[index].modifiedAt = text.isEmpty ? nil : modifiedAt
    }

    mutating func applyRetention(_ retention: ScratchpadRetention, now: Date) {
        for index in pads.indices where ScratchpadSupport.shouldClear(
            lastEdited: pads[index].modifiedAt, now: now, retention: retention
        ) {
            pads[index].text = ""
            pads[index].modifiedAt = nil
        }
    }
}

/// What the keyboard means while the pad has focus. Tabs mirror the browser:
/// Command-T opens one and Command-W closes one, or hides the pad when only the
/// last tab remains. Command-F is the system's own find, which the text view
/// already knows how to run, and Command-G and Shift-Command-G step through
/// its matches, since no menu in the app carries them. One table, so both
/// pads answer the same keys. `commandOnly` is Command without Control or
/// Option; Shift is its own flag because only G takes it.
enum ScratchpadFocusedShortcut {
    enum Action: Equatable {
        case createPad
        case closeSelectedPad
        case hidePad
        case find
        case findNext
        case findPrevious
    }

    static func action(charactersIgnoringModifiers: String?,
                       commandOnly: Bool,
                       shift: Bool = false,
                       canCreatePad: Bool,
                       canClosePad: Bool) -> Action? {
        guard commandOnly else { return nil }
        switch charactersIgnoringModifiers?.lowercased() {
        case "g":
            return shift ? .findPrevious : .findNext
        case _ where shift:
            return nil
        case "t":
            return canCreatePad ? .createPad : nil
        case "w":
            return canClosePad ? .closeSelectedPad : .hidePad
        case "f":
            return .find
        default:
            return nil
        }
    }
}

enum ScratchpadSupport {
    /// The fill sits over the existing material: zero preserves the familiar
    /// frosted pad, while one fully covers what is behind the window.
    static let backgroundOpacityRange: ClosedRange<Double> = 0...1

    /// The size the whole pad draws at, for anyone who finds the editor's own
    /// 13 small to live in. It is a preference rather than a mark: plain text cannot carry a
    /// point size, so one selection cannot differ from another, and the heading
    /// levels are the format's own way of making words bigger. They step up
    /// from whatever this is set to. Untouched, the pad keeps the 13 it drew
    /// at before there was a choice.
    static let defaultTextSize: Double = 13
    static let textSizeRange: ClosedRange<Double> = 10...22

    static func sanitizedTextSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultTextSize }
        return min(max(value.rounded(), textSizeRange.lowerBound), textSizeRange.upperBound)
    }

    static func sanitizedBackgroundOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return backgroundOpacityRange.upperBound }
        return min(max(value, backgroundOpacityRange.lowerBound), backgroundOpacityRange.upperBound)
    }

    static func dismissesOnOutsideClick(isPinned: Bool, exportModalActive: Bool) -> Bool {
        !isPinned && !exportModalActive
    }

    /// Rendering is on demand and never changes the stored plain text. Native
    /// presentation intents keep headings, lists and quotes semantic without a
    /// second Markdown parser or any work while the preview is closed.
    static func markdownPreview(_ text: String) -> [ScratchpadMarkdownBlock] {
        guard !text.isEmpty else { return [] }
        // Source positions say where each task's box sits in the text. They
        // leave the blocks once read, so the reading never carries them.
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible,
            appliesSourcePositionAttributes: true)
        guard let parsed = try? AttributedString(markdown: text, options: options) else {
            return [ScratchpadMarkdownBlock(kind: .paragraph,
                                            containerID: nil,
                                            text: AttributedString(text))]
        }

        var blocks: [ScratchpadMarkdownBlock] = []
        var currentID: Int?
        var currentKind = ScratchpadMarkdownBlock.Kind.paragraph
        var currentContainerID: Int?
        var currentQuoteDepth = 0
        var currentText = AttributedString()

        func finishBlock() {
            guard currentID != nil else { return }
            if currentKind == .code {
                while currentText.characters.last?.isNewline == true {
                    currentText.characters.removeLast()
                }
            }
            blocks.append(ScratchpadMarkdownBlock(kind: currentKind,
                                                  containerID: currentContainerID,
                                                  text: currentText,
                                                  quoteDepth: currentQuoteDepth))
            currentText = AttributedString()
        }

        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            let blockID = components.first?.identity ?? 0
            if blockID != currentID {
                finishBlock()
                currentID = blockID
                let presentation = markdownBlockPresentation(components)
                currentKind = presentation.kind
                currentContainerID = presentation.containerID
                currentQuoteDepth = presentation.quoteDepth
            }
            currentText.append(AttributedString(parsed[run.range]))
        }
        finishBlock()
        let lineStarts = lineStarts(in: text)
        blocks = blocks.map { withTask($0, in: text, lineStarts: lineStarts) }

        return blocks.isEmpty
            ? [ScratchpadMarkdownBlock(kind: .paragraph,
                                       containerID: nil,
                                       text: AttributedString(text))]
            : blocks
    }

    /// The checkbox opening a list item's text: `[ ]`, `[x]` or `[X]`, and
    /// the bare `[]` that is easy to type, followed by a space or the end.
    private static func taskMarker(in text: String) -> (checked: Bool, length: Int)? {
        let characters = Array(text.prefix(4))
        func closes(_ at: Int) -> Bool { characters.count == at || characters[at] == " " || characters[at] == "\t" }
        guard characters.first == "[" else { return nil }
        if characters.count > 1, characters[1] == "]", closes(2) { return (false, 2) }
        if characters.count > 2, characters[2] == "]", closes(3) {
            if characters[1] == " " { return (false, 3) }
            if characters[1] == "x" || characters[1] == "X" { return (true, 3) }
        }
        return nil
    }

    /// Turns a list item that opens with a checkbox into a task that knows
    /// where its box is in `source`: the parser's own position of the item's
    /// first run, so the reading and a click can never disagree about which
    /// line a box belongs to. Source positions leave the block here.
    private static func withTask(_ block: ScratchpadMarkdownBlock, in source: String,
                                 lineStarts: [String.Index]) -> ScratchpadMarkdownBlock {
        var text = block.text
        let first = text.runs.first
        text.markdownSourcePosition = nil
        let plain = ScratchpadMarkdownBlock(kind: block.kind, containerID: block.containerID, text: text,
                                            quoteDepth: block.quoteDepth)
        // The box has to open the item as plain text: `[ ]` in code or
        // emphasis is only text, and so is an escaped or encoded bracket,
        // which reads the same but leaves no box where its run starts.
        guard case .unorderedListItem(let depth) = block.kind,
              let first, first.inlinePresentationIntent == nil, first.link == nil,
              let position = first.markdownSourcePosition,
              // The parser's line and UTF-8 column, read against lines
              // counted here. Foundation's own conversion slips a line after
              // a lazy continuation line or a NUL, and its NSRange variant
              // after every CRLF.
              position.startLine >= 1, position.startLine <= lineStarts.count, position.startColumn >= 1,
              let start = source.utf8.index(lineStarts[position.startLine - 1],
                                            offsetBy: position.startColumn - 1,
                                            limitedBy: source.utf8.endIndex),
              let marker = taskMarker(in: String(text.characters))
        else { return plain }
        // A position that still lands elsewhere, as one after a NUL on the
        // item's own line does, must not reach a box of the same shape, so
        // the text there has to read as the run does, up to the first escape
        // or entity the parser resolved.
        let run = String(block.text[first.range].characters)
        guard run.hasPrefix(source[start...].prefix(run.count).prefix { !"\\&\u{0}".contains($0) })
        else { return plain }
        let box = NSRange(start..<start, in: source).location
        guard let written = taskBox(at: box, in: source),
              written.checked == marker.checked, written.length == marker.length else { return plain }
        let opening = text.characters.startIndex
        var end = text.characters.index(opening, offsetBy: marker.length)
        if end < text.characters.endIndex, text.characters[end] == " " || text.characters[end] == "\t" {
            end = text.characters.index(after: end)
        }
        text.removeSubrange(opening..<end)
        return ScratchpadMarkdownBlock(kind: .taskListItem(depth: depth, checked: marker.checked, box: box),
                                       containerID: block.containerID, text: text, quoteDepth: block.quoteDepth)
    }

    /// Where each line of `text` starts, ending lines at \n, \r\n and a lone
    /// \r, as the Markdown parser does.
    private static func lineStarts(in text: String) -> [String.Index] {
        let bytes = text.utf8
        var starts = [bytes.startIndex]
        var index = bytes.startIndex
        while index < bytes.endIndex {
            let byte = bytes[index]
            index = bytes.index(after: index)
            guard byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") else { continue }
            if byte == UInt8(ascii: "\r"), index < bytes.endIndex, bytes[index] == UInt8(ascii: "\n") {
                index = bytes.index(after: index)
            }
            starts.append(index)
        }
        return starts
    }

    /// The box whose `[` sits at UTF-16 offset `box` of `text`: `[ ]`, `[x]`,
    /// `[X]` or the bare `[]`, or nil when no box starts there.
    private static func taskBox(at box: Int, in text: String) -> (checked: Bool, length: Int)? {
        let text = text as NSString
        func character(_ offset: Int) -> String? {
            box + offset < text.length ? text.substring(with: NSRange(location: box + offset, length: 1)) : nil
        }
        guard box >= 0, character(0) == "[" else { return nil }
        if character(1) == "]" { return (false, 2) }
        guard let mark = character(1), [" ", "x", "X"].contains(mark), character(2) == "]" else { return nil }
        return (mark != " ", 3)
    }

    static let taskScheme = "bento-task"

    /// The edit that checks or unchecks the box whose `[` sits at UTF-16
    /// offset `box`, or nil when the text holds no box there any more.
    static func taskToggleEdit(box: Int, in text: String) -> (range: NSRange, replacement: String)? {
        guard let current = taskBox(at: box, in: text) else { return nil }
        if current.length == 2 { return (NSRange(location: box + 1, length: 0), "x") }
        return (NSRange(location: box + 1, length: 1), current.checked ? " " : "x")
    }

    /// Whether `before`, the text of a line up to the caret, ends with the
    /// `[` of a list item's checkbox, so that a `]` typed next closes an
    /// empty box: `- [`, `  * [`, `> - [`.
    static func completesEmptyTaskBox(before: String) -> Bool {
        guard before.hasSuffix("["), let marker = taskLine else { return false }
        let box = before + " ]"
        return marker.firstMatch(in: box, range: NSRange(box.startIndex..., in: box)) != nil
    }

    private static let taskLine = try? NSRegularExpression(pattern: #"^[\s>]*[-*+][ \t]+\[( |x|X)?\]([ \t]|$)"#)

    private static func markdownBlockPresentation(
        _ components: [PresentationIntent.IntentType]
    ) -> (kind: ScratchpadMarkdownBlock.Kind, containerID: Int?, quoteDepth: Int) {
        var listDepth = 0
        var listIsOrdered: Bool?
        var listOrdinal = 1
        var quoteDepth = 0
        // Components run from the innermost out, so a quote met after a list
        // holds that list, and its items keep the quote around their marker.
        var listQuoteDepth = 0
        var containerID: Int?

        for component in components {
            switch component.kind {
            case .header(let level):
                return (.heading(level), nil, 0)
            case .codeBlock:
                return (.code, nil, 0)
            case .thematicBreak:
                return (.thematicBreak, nil, 0)
            case .listItem(let ordinal):
                if listDepth == 0 { listOrdinal = ordinal }
            case .orderedList:
                listDepth += 1
                if listIsOrdered == nil { listIsOrdered = true }
                containerID = component.identity
            case .unorderedList:
                listDepth += 1
                if listIsOrdered == nil { listIsOrdered = false }
                containerID = component.identity
            case .blockQuote:
                quoteDepth += 1
                if listDepth > 0 { listQuoteDepth += 1 }
                containerID = component.identity
            case .paragraph, .table, .tableHeaderRow, .tableRow, .tableCell:
                break
            @unknown default:
                break
            }
        }

        if listIsOrdered == true {
            return (.orderedListItem(ordinal: listOrdinal, depth: max(1, listDepth)), containerID, listQuoteDepth)
        }
        if listIsOrdered == false {
            return (.unorderedListItem(depth: max(1, listDepth)), containerID, listQuoteDepth)
        }
        if quoteDepth > 0 { return (.quote(depth: quoteDepth), containerID, 0) }
        return (.paragraph, nil, 0)
    }

    static func sanitizedPadName(_ name: String) -> String {
        let words = name.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return String(words.joined(separator: " ").prefix(ScratchpadDocument.maximumNameLength))
    }

    static func nextPadName(defaultName: String, existingNames: [String]) -> String {
        let base = sanitizedPadName(defaultName)
        let safeBase = base.isEmpty ? "Scratchpad" : base
        let used = Set(existingNames)
        let firstName = "\(safeBase) 1"
        guard used.contains(safeBase) || used.contains(firstName) else { return firstName }
        for number in 2...ScratchpadDocument.maximumPadCount where !used.contains("\(safeBase) \(number)") {
            return "\(safeBase) \(number)"
        }
        return "\(safeBase) \(existingNames.count + 1)"
    }

    static func requiresCloseConfirmation(_ pad: ScratchpadPad) -> Bool {
        !pad.text.isEmpty
    }

    /// Whether the saved text expired: it only clears when a retention period
    /// is chosen and the last edit is older than that period. No saved text
    /// (or a clock that moved backwards) never clears.
    static func shouldClear(lastEdited: Date?, now: Date, retention: ScratchpadRetention) -> Bool {
        guard let limit = retention.maxIdleInterval, let lastEdited else { return false }
        let idle = now.timeIntervalSince(lastEdited)
        return idle > limit
    }

    /// Suggested name for the exported file, like "Scratchpad 2026-07-17.txt".
    static func exportFileName(title: String, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let safeTitle = sanitizedPadName(title)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return "\(safeTitle) \(formatter.string(from: date)).txt"
    }
}

/// A mark the formatting toolbar can apply. Each one is written as the
/// Markdown a user would have typed by hand, so the pad stays plain text and
/// the preview parser needs nothing new to understand it.
enum ScratchpadMark: String, CaseIterable {
    case bold, italic, underline, strikethrough
    case heading, bullet, numbered, task, quote
    case code, link

    /// Inline marks go around the selected words.
    var style: ScratchpadInlineText.Style? {
        switch self {
        case .bold: return .bold
        case .italic: return .italic
        case .underline: return .underline
        case .strikethrough: return .strikethrough
        case .code: return .code
        case .heading, .bullet, .numbered, .task, .quote, .link: return nil
        }
    }

    /// Line marks prefix every line the selection touches, and clicking steps
    /// along this list before coming back off. A bullet is only on or off, but
    /// a heading has levels, and the preview draws each at its own size, so the
    /// button walks down them rather than stranding everyone on the largest.
    var lineCycle: [String] {
        switch self {
        case .heading: return ["# ", "## ", "### "]
        case .bullet: return ["- "]
        case .numbered: return ["1. "]
        case .task: return ["- [ ] "]
        case .quote: return ["> "]
        case .bold, .italic, .underline, .strikethrough, .code, .link: return []
        }
    }

    /// The keys Notes and Mail use for the same thing, always with Command.
    private static let shortcuts: [(mark: ScratchpadMark, key: String, shift: Bool)] = [
        (.bold, "b", false), (.italic, "i", false), (.underline, "u", false), (.strikethrough, "x", true),
        (.heading, "h", true), (.bullet, "7", true), (.numbered, "9", true), (.task, "l", true),
        (.quote, "'", false), (.code, "e", false), (.link, "k", false)
    ]

    /// `keys` holds the key as it reads with and without Shift, since some
    /// layouts need Shift for a digit.
    static func shortcut(_ keys: [String], shift: Bool) -> ScratchpadMark? {
        shortcuts.first { entry in entry.shift == shift && keys.contains { $0.lowercased() == entry.key } }?.mark
    }

    var shortcutLabel: String {
        Self.shortcuts.first { $0.mark == self }.map { ($0.shift ? "⇧⌘" : "⌘") + $0.key.uppercased() } ?? ""
    }

    /// Ordered items are numbered as they are written, so the prefix a line
    /// ends up with is not the prefix the line after it gets.
    var isNumbered: Bool { self == .numbered }

    /// A letter drawn in place of the symbol, where one says the thing better.
    var glyph: String? { self == .heading ? "H" : nil }

    var symbol: String {
        switch self {
        case .bold: return "bold"
        case .italic: return "italic"
        case .underline: return "underline"
        case .strikethrough: return "strikethrough"
        // Never reached while `glyph` answers for headings, and kept honest in
        // case it stops: every symbol for this reads as font size, which is a
        // different thing, and not one plain Markdown can say.
        case .heading: return "textformat.size"
        case .bullet: return "list.bullet"
        case .numbered: return "list.number"
        case .task: return "checklist"
        case .quote: return "text.quote"
        case .code: return "chevron.left.slash.chevron.right"
        case .link: return "link"
        }
    }
}

/// One replacement, ready for the text view: what to swap out, what to put
/// there, and where the selection belongs afterwards.
struct ScratchpadMarkEdit: Equatable {
    /// Both ranges are in UTF-16 units, the same units NSTextView selections
    /// use, so nothing has to be converted on the way in or out.
    let range: NSRange
    let replacement: String
    let selection: NSRange
}

extension ScratchpadSupport {
    /// Every mark toggles: applying one to text that already carries it takes
    /// it back off, so a second click on the same button undoes the first.
    static func edit(applying mark: ScratchpadMark,
                     to text: String,
                     selection: NSRange) -> ScratchpadMarkEdit {
        let ns = text as NSString
        let location = min(max(selection.location, 0), ns.length)
        let length = min(max(selection.length, 0), ns.length - location)
        let safe = NSRange(location: location, length: length)
        if mark == .link {
            return linkEdit(in: ns, selection: safe)
        }
        if mark == .code, let block = codeBlockEdit(in: ns, selection: safe) { return block }
        if let style = mark.style {
            // Nothing selected, or nothing Markdown can mark: the text stays.
            return ScratchpadInlineText.toggle(style, in: text, selection: safe)
                ?? ScratchpadMarkEdit(range: NSRange(location: safe.location, length: 0), replacement: "", selection: safe)
        }
        return linePrefixEdit(mark: mark, in: ns, selection: safe)
    }

    /// Code over several lines goes in a block of its own, and code inside one
    /// comes back out. Nil for a selection that stays within a line.
    private static func codeBlockEdit(in ns: NSString, selection: NSRange) -> ScratchpadMarkEdit? {
        let lines = ns.paragraphRange(for: selection)
        // Both fences are looked for from the first line selected, which may be
        // the opening one. The last may be past the block, among words that stay.
        let first = ns.paragraphRange(for: NSRange(location: selection.location, length: 0))
        if [first.location, NSMaxRange(first)].contains(where: { ScratchpadEditing.openFence(before: $0, in: ns) != nil }) {
            var start = first, end = first
            while start.location > 0, ScratchpadEditing.openFence(before: start.location, in: ns) != nil {
                start = ns.paragraphRange(for: NSRange(location: start.location - 1, length: 0))
            }
            while NSMaxRange(end) < ns.length, ScratchpadEditing.openFence(before: NSMaxRange(end), in: ns) != nil {
                end = ns.paragraphRange(for: NSRange(location: NSMaxRange(end), length: 0))
            }
            guard NSMaxRange(selection) <= NSMaxRange(end) else {
                return ScratchpadMarkEdit(range: NSRange(location: selection.location, length: 0), replacement: "",
                                          selection: selection)
            }
            // An unfinished block runs to the end, with no closing line to drop.
            let closes = ScratchpadEditing.openFence(before: NSMaxRange(end), in: ns) == nil
                || ScratchpadEditing.line(at: end.location, in: ns).line.kind == .fence
            let whole = NSUnionRange(start, end)
            let inside = NSRange(location: NSMaxRange(start), length: max(0, (closes ? end.location : NSMaxRange(end)) - NSMaxRange(start)))
            // What stays selected is the part of it that stays in the text.
            let kept = [selection.location, NSMaxRange(selection)].map { min(max($0, inside.location), NSMaxRange(inside)) }
            return ScratchpadMarkEdit(range: whole, replacement: ns.substring(with: inside),
                                      selection: NSRange(location: kept[0] - start.length, length: kept[1] - kept[0]))
        }
        guard ns.substring(with: selection).trimmingCharacters(in: .newlines).contains(where: \.isNewline) else { return nil }
        let block = ns.substring(with: lines), ending = block.last?.isNewline == true
        // A block that is already in there takes a longer fence around it.
        var fence = "```"
        while block.contains(fence) { fence += "`" }
        return ScratchpadMarkEdit(range: lines, replacement: fence + "\n" + block + (ending ? fence + "\n" : "\n" + fence),
                                  selection: NSRange(location: selection.location + fence.utf16.count + 1, length: selection.length))
    }

    /// What a link needs next is the address, so it goes in as a placeholder
    /// that arrives selected: the first keystroke after the click replaces it.
    /// Asking for the address up front would need a dialog the pad has no room
    /// for, and would stop anyone pasting a link they have not copied yet.
    static let linkPlaceholder = "url"

    private static func linkEdit(in ns: NSString, selection: NSRange) -> ScratchpadMarkEdit {
        // A second click means here what it means for every other mark: take it
        // back off. The first click leaves the address selected, not the whole
        // link, so the link has to be recognised from anywhere inside it.
        if let existing = enclosingLink(in: ns, selection: selection) {
            if existing.isImage {
                return ScratchpadMarkEdit(range: selection,
                                          replacement: ns.substring(with: selection),
                                          selection: selection)
            }
            let label = ns.substring(with: existing.label)
            return ScratchpadMarkEdit(
                range: existing.whole,
                replacement: label,
                selection: NSRange(location: existing.whole.location,
                                   length: (label as NSString).length))
        }
        let selected = ns.substring(with: selection)
        let opening = (selected as NSString).length + 3   // "[" + text + "]("
        return ScratchpadMarkEdit(
            range: selection,
            replacement: "[\(selected)](\(linkPlaceholder))",
            selection: NSRange(location: selection.location + opening,
                               length: (linkPlaceholder as NSString).length))
    }

    /// An address pasted over words links them. Nil for anything else, which
    /// pastes as text: more than an address, or over an address or a link.
    static func linkEdit(pasting pasted: String, over selection: NSRange, in text: String) -> ScratchpadMarkEdit? {
        let ns = text as NSString
        guard selection.length > 0, NSMaxRange(selection) <= ns.length else { return nil }
        let address = pasted.trimmingCharacters(in: .whitespacesAndNewlines), words = ns.substring(with: selection)
        func isAddress(_ text: String) -> Bool {
            let line = ScratchpadLine(text)
            guard line.spans.count == 1, case .link = line.spans[0].kind else { return false }
            return line.spans[0].text == NSRange(location: 0, length: text.utf16.count)
        }
        guard isAddress(address), !isAddress(words), !words.contains(where: \.isNewline), !words.contains("]"),
              enclosingLink(in: ns, selection: selection) == nil,
              ScratchpadEditing.openFence(before: ns.paragraphRange(for: selection).location, in: ns) == nil else { return nil }
        return ScratchpadEditing.replacing(selection, "[\(words)](\(address))")
    }

    /// The address behind a link's words, as it opens. Written without a
    /// scheme it means the web.
    static func linkURL(_ address: String) -> URL? {
        let address = address.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        if let url = URL(string: address), url.scheme != nil { return url }
        return address.contains(".") ? URL(string: "https://" + address) : nil
    }

    /// The link the selection sits in, with the range of its words. A caret has
    /// to be strictly inside one: resting it against either edge is where
    /// someone is about to write a new link, not undo the one behind them.
    private static func enclosingLink(in ns: NSString,
                                      selection: NSRange) -> (whole: NSRange, label: NSRange, isImage: Bool)? {
        var start = 0
        while start < ns.length {
            defer { start += 1 }
            guard ns.character(at: start) == 91, !isEscaped(start, in: ns) else { continue }
            var labelEnd = start + 1
            var brackets = 1
            while labelEnd < ns.length, brackets > 0 {
                if !isEscaped(labelEnd, in: ns) {
                    if ns.character(at: labelEnd) == 91 { brackets += 1 }
                    if ns.character(at: labelEnd) == 93 { brackets -= 1 }
                }
                labelEnd += 1
            }
            guard brackets == 0, labelEnd < ns.length,
                  ns.character(at: labelEnd) == 40 else { continue }
            var end = labelEnd + 1
            var parentheses = 1
            while end < ns.length, parentheses > 0 {
                if !isEscaped(end, in: ns) {
                    if ns.character(at: end) == 40 { parentheses += 1 }
                    if ns.character(at: end) == 41 { parentheses -= 1 }
                }
                end += 1
            }
            guard parentheses == 0 else { continue }
            let whole = NSRange(location: start, length: end - start)
            if selection.length == 0 {
                guard selection.location > whole.location, selection.location < end else { continue }
            } else {
                guard selection.location >= whole.location,
                      selection.location + selection.length <= end else { continue }
            }
            let isImage = start > 0 && ns.character(at: start - 1) == 33
                && !isEscaped(start - 1, in: ns)
            return (whole, NSRange(location: start + 1, length: labelEnd - start - 2), isImage)
        }
        return nil
    }

    private static func isEscaped(_ index: Int, in ns: NSString) -> Bool {
        var cursor = index
        while cursor > 0, ns.character(at: cursor - 1) == 92 { cursor -= 1 }
        return (index - cursor) % 2 == 1
    }

    private static func linePrefixEdit(mark: ScratchpadMark,
                                       in ns: NSString,
                                       selection: NSRange) -> ScratchpadMarkEdit {
        let cycle = mark.lineCycle
        guard !cycle.isEmpty else {
            return ScratchpadMarkEdit(range: selection, replacement: "", selection: selection)
        }
        let lineRange = ns.lineRange(for: selection)
        let block = ns.substring(with: lineRange)
        // lineRange keeps the line terminator. Splitting with it still attached
        // invents a trailing empty line that would collect a prefix of its own.
        let terminator = block.hasSuffix("\n") ? "\n" : ""
        let body = terminator.isEmpty ? block : String(block.dropLast())
        let lines = body.components(separatedBy: "\n")

        // Indentation is what nests a list, so the mark goes after it and the
        // line keeps its depth rather than growing "-   - text".
        func indent(of line: String) -> Substring { line.prefix(while: { $0 == " " || $0 == "\t" }) }
        // Blank lines are skipped rather than marked, except in a pad that is
        // blank altogether, where the click is how the first line gets started.
        let written = lines.map { String($0.dropFirst(indent(of: $0).count)) }.filter { !$0.isEmpty }
        // Where the lines already sit in the cycle, and so what the click
        // means. Past the last step the mark comes off, so a button clicked
        // until something looks right always has an empty rung to land on.
        let step: Int?
        if mark.isNumbered {
            step = !written.isEmpty && written.allSatisfy { numberedPrefix(of: $0) != nil } ? 0 : nil
        } else {
            step = cycle.firstIndex { prefix in
                !written.isEmpty && written.allSatisfy { line in
                    // A task is written as a bullet, and is not one.
                    let isTask = taskPrefix(of: line) != nil
                    return mark == .task ? isTask : line.hasPrefix(prefix) && !isTask
                }
            }
        }
        let next = step.map { $0 + 1 < cycle.count ? cycle[$0 + 1] : "" } ?? cycle[0]
        var ordinal = 0
        let updated: [String] = lines.map { line in
            let lead = String(indent(of: line))
            let rest = String(line.dropFirst(lead.count))
            if rest.isEmpty, lines.count > 1 { return line }
            let body = strippingLineMark(from: rest)
            guard !next.isEmpty else { return lead + body }
            guard mark.isNumbered else { return lead + next + body }
            ordinal += 1
            return lead + "\(ordinal). " + body
        }

        let replacement = updated.joined(separator: "\n") + terminator
        let firstDelta = (updated[0] as NSString).length - (lines[0] as NSString).length
        let totalDelta = (replacement as NSString).length - (block as NSString).length
        // Both ends move with the prefixes before them. The start is held at
        // the line's start when a removed prefix would pull it past that, and
        // the end is worked out on its own so that hold is not added to the
        // length, which ran the selection into the text after the lines.
        let start = max(lineRange.location, selection.location + firstDelta)
        let end = max(start, selection.location + selection.length + totalDelta)
        return ScratchpadMarkEdit(
            range: lineRange,
            replacement: replacement,
            selection: NSRange(location: start, length: end - start))
    }

    /// A line already carrying a line mark has it replaced rather than
    /// stacked, whichever mark it was: a heading cannot grow into "# ## text",
    /// and asking a bullet for a heading gives a heading, not "# - text".
    private static func strippingLineMark(from line: String) -> String {
        let hashes = line.prefix(while: { $0 == "#" })
        if !hashes.isEmpty, hashes.count <= 6, line.dropFirst(hashes.count).hasPrefix(" ") {
            return String(line.dropFirst(hashes.count + 1))
        }
        if let task = taskPrefix(of: line) { return String(line.dropFirst(task.count)) }
        if let first = line.first, "-*+>".contains(first), line.dropFirst().hasPrefix(" ") {
            return String(line.dropFirst(2))
        }
        if let numbered = numberedPrefix(of: line) {
            return String(line.dropFirst(numbered.count))
        }
        return line
    }

    /// "- [ ] ", checked or not.
    private static func taskPrefix(of line: String) -> String? {
        let read = ScratchpadLine(Array(line.utf16), inline: false)
        guard case .task = read.kind else { return nil }
        return String(line.utf16.prefix(read.textStart))
    }

    /// "12. " and the like, however many digits the list has run to.
    private static func numberedPrefix(of line: String) -> String? {
        let digits = line.prefix(while: { $0.isNumber })
        guard !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        return String(line.prefix(digits.count + 2))
    }
}
