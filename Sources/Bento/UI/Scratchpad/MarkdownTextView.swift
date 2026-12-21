// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The formatting where the caret is, for the format bar to light up.
final class MarkdownFormatting: ObservableObject {
    static let shared = MarkdownFormatting()
    @Published fileprivate(set) var marks: Set<ScratchpadMark> = []
}

/// A note edited as it reads. The text stays the plain Markdown that is
/// stored: only how each line is drawn changes, as it is typed. Marks in front
/// of a line become its bullet, number or checkbox; marks inside one are out
/// of sight until the caret is on them. An edit restyles the lines it touches
/// and no others, so a long note types as fast as a short one.
final class MarkdownTextView: NSTextView, NSTextStorageDelegate, NSLayoutManagerDelegate {
    var theme = MarkdownTheme() {
        didSet {
            guard theme != oldValue else { return }
            manager.theme = theme
            insertionPointColor = theme.text
            edited = NSRange(location: 0, length: storage.length)
            restyleEdited()
            updateTypingAttributes()
        }
    }

    private let manager = MarkdownLayoutManager()
    private var storage: NSTextStorage { textStorage! }
    /// What changed since the lines were last read.
    private var edited: NSRange?
    /// Where the paragraph whose marks show starts, and which of them do.
    private var shown: (start: Int, spans: [Int])?
    /// Marks only show where someone is writing.
    private var showsMarks = false
    /// Formatting chosen for what is typed next, when the text around the
    /// caret would give it another.
    private var chosenStyle: ScratchpadInlineText.Style?
    private var isSteppingLeft = false
    /// Where a checkbox just completed itself, so the space typed after it out
    /// of habit does not become part of the task.
    private var completedBox: Int?
    private var pointerArea: NSTrackingArea?

    // MARK: Setup

    /// Built on the older text system, whose layout can leave marks out and
    /// draw in the margin.
    static func scrollable() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        let view = MarkdownTextView(usingTextLayoutManager: false)
        view.setUp()
        view.frame = NSRect(origin: .zero, size: scroll.contentSize)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        scroll.documentView = view
        return scroll
    }

    private func setUp() {
        textContainer?.replaceLayoutManager(manager)
        textContainer?.widthTracksTextView = true
        manager.delegate = self
        storage.delegate = self
        updateTypingAttributes()
    }

    private var text: NSString { storage.mutableString }

    // MARK: Styling

    /// Only notes what changed. AppKit is still placing the caret from the
    /// range it edited, which styling the whole line here would widen.
    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        let replaced = NSMaxRange(range) - delta
        if let start = shown?.start {
            if start >= replaced { shown?.start += delta } else if start >= range.location { shown = nil }
        }
        let before = edited ?? range
        let low = min(before.location, range.location)
        let high = max(edited == nil ? 0 : NSMaxRange(before) + delta, NSMaxRange(range))
        edited = NSRange(location: low, length: max(0, high - low))
    }

    /// An input method that is still composing keeps its letters as they are;
    /// they are styled once they stay.
    private func restyleEdited() {
        guard let edited, !hasMarkedText() else { return }
        self.edited = nil
        storage.beginEditing()
        restyle(edited, caret: showsMarks ? selectedRange().location : nil)
        storage.endEditing()
    }

    override var string: String {
        get { super.string }
        set {
            super.string = newValue
            restyleEdited()
        }
    }

    /// Reads the lines `edited` touches again, and on from there for as long
    /// as a code block they open or close changes the lines below.
    private func restyle(_ edited: NSRange, caret: Int? = nil) {
        let text = text
        guard text.length > 0 else { return }
        // One past the edit, so a line that a Return cut off is read too.
        let low = min(edited.location, text.length), high = min(NSMaxRange(edited) + 1, text.length)
        let whole = text.paragraphRange(for: NSRange(location: low, length: high - low))
        var location = whole.location
        var open = location > 0 ? line(at: location - 1)?.line.fence : nil
        while location < text.length {
            if location >= NSMaxRange(whole), let line = line(at: location), line.open == open { break }
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            open = style(paragraph, in: open, caret: caret)
            location = NSMaxRange(paragraph)
        }
    }

    private func line(at location: Int) -> MarkdownLine? {
        guard location >= 0, location < storage.length else { return nil }
        return storage.attribute(.markdownLine, at: location, effectiveRange: nil) as? MarkdownLine
    }

    /// Dresses one paragraph, showing the marks `caret` is on.
    @discardableResult
    private func style(_ paragraph: NSRange, in open: ScratchpadFence?, caret: Int?) -> ScratchpadFence? {
        let contents = ScratchpadEditing.contents(at: paragraph.location, in: text)
        let line = ScratchpadLine(ScratchpadEditing.units(contents, in: text), in: open)
        let start = paragraph.location
        let isHere = caret.map { $0 >= start && $0 <= NSMaxRange(contents) } ?? false
        func range(_ range: NSRange) -> NSRange { NSRange(location: start + range.location, length: range.length) }
        func hide(_ hidden: NSRange) { if hidden.length > 0 { storage.addAttribute(.markdownHidden, value: true, range: range(hidden)) } }

        var attributes = theme.attributes(for: line)
        attributes[.markdownLine] = MarkdownLine(line: line, open: open)
        storage.setAttributes(attributes, range: paragraph)
        switch line.kind {
        case .rule where isHere, .fence where isHere:
            storage.addAttribute(.foregroundColor, value: theme.faint, range: contents)
        case .rule:
            hide(NSRange(location: 0, length: contents.length))
        case .fence:
            // Out of the way the fences are only the block's own margin, with
            // the language named in it.
            let marks = ScratchpadEditing.units(contents, in: text).prefix { [0x20, 0x09, 0x60, 0x7E].contains($0) }.count
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: theme.size * 0.62, weight: .medium), range: paragraph)
            hide(NSRange(location: 0, length: marks))
        case .task(checked: true, _):
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                                 range: range(NSRange(location: line.textStart, length: contents.length - line.textStart)))
        case .body, .heading, .bullet, .numbered, .task, .code:
            break
        }
        if line.hasMarker { hide(NSRange(location: 0, length: line.textStart)) }

        let touched = isHere ? Self.touched(line.spans, by: (caret ?? start) - start) : []
        for (index, span) in line.spans.enumerated() {
            let around = line.spans[..<index].filter { NSMaxRange($0.range) >= NSMaxRange(span.range) }
            let style = around.reduce(span.kind.style) { $0.union($1.kind.style) }
            let words = range(span.text)
            if !span.kind.style.isEmpty { storage.addAttribute(.font, value: theme.font(for: line, style), range: words) }
            switch span.kind {
            case .underline:
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: words)
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: words)
                storage.addAttribute(.foregroundColor, value: theme.secondary, range: words)
            case .code:
                storage.addAttribute(.markdownCode, value: true, range: words)
                // Room for the edges of the ground on either side.
                for index in [span.range.location - 1, NSMaxRange(span.text) - 1] where index >= line.textStart {
                    storage.addAttribute(.kern, value: 2.5, range: range(NSRange(location: index, length: 1)))
                }
            case .link(let address):
                storage.addAttributes([.foregroundColor: NSColor.controlAccentColor, .markdownLink: address], range: words)
            case .bold, .italic, .escape:
                break
            }
            for mark in span.marks {
                if touched.contains(index) {
                    storage.addAttributes([.foregroundColor: theme.faint, .font: theme.font(for: line)], range: range(mark))
                    storage.removeAttribute(.markdownCode, range: range(mark))
                } else {
                    hide(mark)
                }
            }
        }
        if isHere { shown = (start, touched) }
        return line.fence
    }

    /// The spans the caret is in or right beside.
    private static func touched(_ spans: [ScratchpadSpan], by caret: Int) -> [Int] {
        spans.indices.filter { spans[$0].range.location <= caret && caret <= NSMaxRange(spans[$0].range) }
    }

    /// Shows the marks where the caret has come to and hides those it left.
    private func updateShownMarks() {
        guard !hasMarkedText(), edited == nil, storage.length > 0 else { return }
        let caret = selectedRange().location
        var next: (start: Int, spans: [Int])?
        if showsMarks {
            let paragraph = text.paragraphRange(for: NSRange(location: caret, length: 0))
            // A selection over several lines is being moved or copied, not written in.
            if paragraph.length > 0, NSMaxRange(selectedRange()) <= NSMaxRange(paragraph), let line = line(at: paragraph.location)?.line {
                next = (paragraph.location, Self.touched(line.spans, by: caret - paragraph.location))
            }
        }
        if shown?.start == next?.start, shown?.spans == next?.spans { return }
        let left = shown.flatMap { $0.start < storage.length && $0.start != next?.start ? $0.start : nil }
        shown = nil
        storage.beginEditing()
        for (start, caret) in [(left, nil), (next?.start, caret)] {
            guard let start else { continue }
            style(text.paragraphRange(for: NSRange(location: start, length: 0)), in: line(at: start)?.open, caret: caret)
        }
        storage.endEditing()
        needsDisplay = true
    }

    // MARK: Layout

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>,
                       font: NSFont, forGlyphRange range: NSRange) -> Int {
        var changed: [NSLayoutManager.GlyphProperty]?
        var index = 0
        while index < range.length {
            var run = NSRange()
            let hidden = storage.attribute(.markdownHidden, at: characterIndexes[index], effectiveRange: &run) != nil
            repeat {
                if hidden {
                    if changed == nil { changed = Array(UnsafeBufferPointer(start: properties, count: range.length)) }
                    changed?[index] = .controlCharacter
                }
                index += 1
            } while index < range.length && NSLocationInRange(characterIndexes[index], run)
        }
        guard let changed else { return 0 }
        layoutManager.setGlyphs(glyphs, properties: changed, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
        return range.length
    }

    /// A hidden mark keeps its place in the text and takes no room in the line.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt index: Int) -> NSLayoutManager.ControlCharacterAction {
        storage.attribute(.markdownHidden, at: index, effectiveRange: nil) == nil ? action : .zeroAdvancement
    }

    // MARK: Selection

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        // AppKit sets the selection while the text system is still being put together.
        guard textStorage != nil else { return super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting) }
        var ranges = ranges
        if ranges.count == 1, !hasMarkedText() {
            let proposed = ranges[0].rangeValue
            if NSMaxRange(proposed) <= storage.length {
                ranges = [NSValue(range: ScratchpadEditing.snapped(proposed, from: selectedRange(), steppingLeft: isSteppingLeft, in: text) {
                    guard let line = line(at: $0) else { return nil }
                    return (line.line, text.paragraphRange(for: NSRange(location: $0, length: 0)).location)
                })]
            }
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !stillSelecting, !hasMarkedText() else { return }
        chosenStyle = nil
        completedBox = nil
        selectionSettled()
    }

    private func selectionSettled() {
        updateShownMarks()
        updateTypingAttributes()
        publishMarks()
    }

    /// Plain text in the line's own size, so the caret on an empty item or
    /// heading is as tall as what will be typed there.
    private func updateTypingAttributes() {
        typingAttributes = theme.attributes(for: caretLine)
    }

    /// The line the caret is on; at the end of a note it may have nothing in it yet.
    private var caretLine: ScratchpadLine {
        let start = caretLineStart
        return line(at: start)?.line ?? ScratchpadLine([], in: line(at: start - 1)?.line.fence)
    }

    private var caretLineStart: Int {
        let caret = min(selectedRange().location, storage.length)
        return text.paragraphRange(for: NSRange(location: caret, length: 0)).location
    }

    override func didChangeText() {
        super.didChangeText()
        // After AppKit is done with the edit. Styling before that makes it lay
        // out everything below again, which a long note feels on every key.
        restyleEdited()
        if !hasMarkedText() { selectionSettled() }
        // Bullets and grounds are drawn outside the letters AppKit repaints.
        needsDisplay = true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        showsMarks = true
        selectionSettled()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        showsMarks = false
        updateShownMarks()
        return true
    }

    private func steppingLeft(_ move: () -> Void) {
        isSteppingLeft = true
        move()
        isSteppingLeft = false
    }

    override func moveLeft(_ sender: Any?) { steppingLeft { super.moveLeft(sender) } }
    override func moveBackward(_ sender: Any?) { steppingLeft { super.moveBackward(sender) } }
    override func moveWordLeft(_ sender: Any?) { steppingLeft { super.moveWordLeft(sender) } }
    override func moveWordBackward(_ sender: Any?) { steppingLeft { super.moveWordBackward(sender) } }

    // MARK: Formatting

    /// The formatting a letter typed now would get.
    private var typingStyle: ScratchpadInlineText.Style { chosenStyle ?? surroundingStyle }

    private var surroundingStyle: ScratchpadInlineText.Style {
        ScratchpadInlineText.style(at: selectedRange().location - caretLineStart, in: caretLine)
    }

    private func chooseStyle(_ style: ScratchpadInlineText.Style) {
        chosenStyle = style == surroundingStyle ? nil : style
        publishMarks()
    }

    /// What a button in the format bar or its shortcut does. Words that are
    /// selected change; with none, what is typed next does.
    func apply(_ mark: ScratchpadMark) {
        if hasMarkedText() { unmarkText() }
        let selection = selectedRange()
        if let style = mark.style, selection.length == 0, ![.code, .fence].contains(caretLine.kind) {
            chooseStyle(typingStyle.symmetricDifference(style))
            return
        }
        perform(ScratchpadSupport.edit(applying: mark, to: string, selection: selection))
    }

    private func publishMarks() {
        guard showsMarks else { return }
        let marks = activeMarks
        // The caret can move while SwiftUI is updating, when nothing may publish.
        DispatchQueue.main.async {
            if MarkdownFormatting.shared.marks != marks { MarkdownFormatting.shared.marks = marks }
        }
    }

    /// The marks on the caret's line and on its words, or on all of the words selected.
    var activeMarks: Set<ScratchpadMark> {
        let start = caretLineStart, line = caretLine
        var marks: Set<ScratchpadMark> = line.quoteDepth > 0 ? [.quote] : []
        switch line.kind {
        case .heading: marks.insert(.heading)
        case .bullet: marks.insert(.bullet)
        case .numbered: marks.insert(.numbered)
        case .task: marks.insert(.task)
        case .code, .fence: marks.insert(.code)
        case .body, .rule: break
        }
        let selection = selectedRange()
        let caret = selection.location - start, end = caret + selection.length
        var style = typingStyle
        if selection.length > 0 {
            style = end <= line.length
                ? ScratchpadInlineText(ScratchpadEditing.units(NSRange(location: start, length: line.length), in: text), from: line.textStart)
                    .common(in: caret..<end) : []
        }
        for mark in ScratchpadMark.allCases { if let own = mark.style, style.contains(own) { marks.insert(mark) } }
        if line.spans.contains(where: { span in
            guard case .link = span.kind, !span.marks.isEmpty else { return false }
            return span.range.location < end && caret < NSMaxRange(span.range)
        }) { marks.insert(.link) }
        return marks
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.type == .keyDown, isEditable,
           event.modifierFlags.intersection([.command, .option, .control]) == .command,
           let mark = ScratchpadMark.shortcut([event.characters(byApplyingModifiers: []), event.charactersIgnoringModifiers].compactMap { $0 },
                                              shift: event.modifierFlags.contains(.shift)) {
            apply(mark)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Editing

    /// One edit, one step of undo, with the caret back where it was on either side of it.
    @discardableResult
    func perform(_ edit: ScratchpadMarkEdit) -> Bool {
        guard isEditable, NSMaxRange(edit.range) <= storage.length else { return false }
        if text.substring(with: edit.range) != edit.replacement {
            breakUndoCoalescing()
            keepSelection(selectedRange(), whenUndoing: true)
            guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return false }
            storage.replaceCharacters(in: edit.range, with: edit.replacement)
            didChangeText()
            keepSelection(edit.selection, whenUndoing: false)
            breakUndoCoalescing()
        }
        setSelectedRange(edit.selection)
        scrollRangeToVisible(edit.selection)
        return true
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typed = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        if hasMarkedText() {
            // A composition lands in the formatting chosen for it.
            let style = chosenStyle, start = markedRange().location
            super.insertText(string, replacementRange: replacementRange)
            guard let style, start != NSNotFound, !typed.isEmpty, NSMaxRange(selectedRange()) == start + typed.utf16.count else { return }
            super.insertText("", replacementRange: NSRange(location: start, length: typed.utf16.count))
            insert(typed, style: style)
            return
        }
        guard replacementRange.location == NSNotFound, !typed.isEmpty, isEditable else {
            return super.insertText(string, replacementRange: replacementRange)
        }
        if selectedRange().length > 0, let edit = ScratchpadInlineText.deleting(selectedRange(), in: self.string) {
            // What replaces bold words is bold too.
            let style = ScratchpadInlineText.firstStyle(in: selectedRange(), of: text)
            perform(edit)
            chooseStyle(style)
        }
        if selectedRange().length == 0, typeSpecially(typed) { return }
        super.insertText(string, replacementRange: replacementRange)
    }

    private func insert(_ typed: String, style: ScratchpadInlineText.Style) {
        perform(ScratchpadInlineText.typing(typed, style: style, in: string, at: selectedRange().location))
        chooseStyle(style)
    }

    /// Typing that means more than the character itself.
    private func typeSpecially(_ typed: String) -> Bool {
        let caret = selectedRange().location, start = caretLineStart
        let line = caretLine
        let before = text.substring(with: NSRange(location: start, length: caret - start))
        let isLineEnd = caret - start == line.length
        switch typed {
        case " " where completedBox == caret:
            completedBox = nil
            return true
        case " " where line.kind == .body && ["[]", "[ ]"].contains(before):
            return perform(ScratchpadEditing.replacing(NSRange(location: start, length: caret - start), "- [ ] "))
        case "]" where isLineEnd && (ScratchpadSupport.completesEmptyTaskBox(before: before)
                || (" xX".contains(before.last ?? "-") && ScratchpadSupport.completesEmptyTaskBox(before: String(before.dropLast())))):
            super.insertText(before.hasSuffix("[") ? " ] " : "] ", replacementRange: NSRange(location: NSNotFound, length: 0))
            completedBox = selectedRange().location
            return true
        case "`" where before == "``" && isLineEnd:
            return typeFence(at: start, closes: line.kind == .code)
        default:
            break
        }
        let offset = caret - start
        // Typing a mark that is already there steps over it.
        if typed.utf16.count == 1, offset < line.length, let unit = typed.utf16.first, text.character(at: caret) == unit,
           line.spans.contains(where: { !$0.kind.style.isEmpty && offset >= NSMaxRange($0.text) && offset < NSMaxRange($0.range) }) {
            setSelectedRange(NSRange(location: caret + 1, length: 0))
            return true
        }
        guard line.kind != .code, line.kind != .fence, line.kind != .rule else { return false }
        // A space cannot end bold words, so it waits outside them.
        let waits = typed.allSatisfy(\.isWhitespace) && line.spans.contains { span in
            NSMaxRange(span.text) == offset && ScratchpadInlineText.Style.hugging.contains(span.kind.style)
        }
        guard chosenStyle != nil || waits else { return false }
        insert(typed, style: typingStyle)
        return true
    }

    /// The third ` opens a code block that is already closed below, so the
    /// rest of the note never turns to code; or finishes the one it is in.
    private func typeFence(at start: Int, closes: Bool) -> Bool {
        let line = NSRange(location: start, length: 2)
        guard closes else {
            perform(ScratchpadMarkEdit(range: line, replacement: "```\n```", selection: NSRange(location: start + 3, length: 0)))
            return true
        }
        guard start + 3 < text.length else { return false }
        let next = ScratchpadEditing.contents(at: start + 3, in: text)
        guard self.line(at: next.location)?.line.kind == .fence else { return false }
        return perform(ScratchpadMarkEdit(range: NSRange(location: start, length: next.location - start), replacement: "",
                                          selection: NSRange(location: start + next.length, length: 0)))
    }

    override func insertNewline(_ sender: Any?) {
        guard !hasMarkedText() else { return super.insertNewline(sender) }
        if selectedRange().length > 0 { deleteBackward(sender) }
        let style = typingStyle.subtracting(.code)
        if let edit = ScratchpadEditing.returnKey(in: string, at: selectedRange().location) { perform(edit) } else { super.insertNewline(sender) }
        chooseStyle(style)
    }

    /// Shift-Return: a new line that is not a new item.
    func insertPlainNewline() {
        if selectedRange().length > 0 { deleteBackward(nil) }
        super.insertNewline(nil)
    }

    override func insertTab(_ sender: Any?) { indent(outdent: false) { super.insertTab(sender) } }
    override func insertBacktab(_ sender: Any?) { indent(outdent: true) {} }

    private func indent(outdent: Bool, otherwise: () -> Void) {
        guard !hasMarkedText(), let edit = ScratchpadEditing.indent(in: string, selection: selectedRange(), outdent: outdent)
        else { return otherwise() }
        perform(edit)
    }

    override func deleteBackward(_ sender: Any?) {
        guard !hasMarkedText(), isEditable else { return super.deleteBackward(sender) }
        let selection = selectedRange(), style = typingStyle
        if selection.length > 0 {
            guard let edit = ScratchpadInlineText.deleting(selection, in: string) else { return super.deleteBackward(sender) }
            perform(edit)
            return
        }
        guard selection.location > 0 else { return super.deleteBackward(sender) }
        if let edit = ScratchpadEditing.deleteBackward(in: string, at: selection.location) { perform(edit); return }
        if chosenStyle == nil, let edit = ScratchpadInlineText.unwrapping(at: selection.location - 1, in: string) { perform(edit); return }
        let start = caretLineStart, isLineStart = selection.location == start
        var end = selection.location
        // Words still being written are deleted from inside the marks they closed.
        if !isLineStart, chosenStyle != nil {
            end = start + ScratchpadInlineText.wordEnd(before: end - start, in: caretLine)
            setSelectedRange(NSRange(location: end, length: 0))
        }
        let character = text.rangeOfComposedCharacterSequence(at: max(0, end - 1))
        if let edit = ScratchpadInlineText.deleting(character, in: string) { perform(edit) } else { super.deleteBackward(sender) }
        // Words typed again in place of what went keep its formatting.
        if !isLineStart { chooseStyle(style) }
    }

    override func deleteForward(_ sender: Any?) {
        let selection = selectedRange()
        guard !hasMarkedText(), isEditable, selection.length == 0, selection.location < storage.length else { return deleteSelection { super.deleteForward(sender) } }
        let character = text.rangeOfComposedCharacterSequence(at: selection.location)
        if let edit = ScratchpadEditing.deleteForward(in: string, at: selection.location)
            ?? ScratchpadInlineText.unwrapping(at: selection.location, in: string)
            ?? ScratchpadInlineText.deleting(character, in: string) { perform(edit) } else { super.deleteForward(sender) }
    }

    private func deleteSelection(otherwise: () -> Void) {
        guard !hasMarkedText(), isEditable, let edit = ScratchpadInlineText.deleting(selectedRange(), in: string) else { return otherwise() }
        perform(edit)
    }

    override func delete(_ sender: Any?) { deleteSelection { super.delete(sender) } }

    override func cut(_ sender: Any?) {
        guard selectedRange().length > 0, let edit = ScratchpadInlineText.deleting(selectedRange(), in: string) else { return super.cut(sender) }
        copy(sender)
        perform(edit)
    }

    /// Longer deletions take the marks with the words like any other.
    private func delete(extending extend: (Any?) -> Void) {
        guard !hasMarkedText(), selectedRange().length == 0 else { return deleteBackward(nil) }
        if let edit = ScratchpadEditing.deleteBackward(in: string, at: selectedRange().location) { perform(edit); return }
        let style = typingStyle, words = caretLineStart + (caretLine.hasMarker ? caretLine.textStart : 0)
        extend(nil)
        var range = selectedRange()
        guard range.length > 0 else { return }
        // Back to the start of the words, not of the mark in front of them.
        if range.location < words, NSMaxRange(range) > words, range.location >= caretLineStart {
            range = NSRange(location: words, length: NSMaxRange(range) - words)
            setSelectedRange(range)
        }
        deleteBackward(nil)
        chooseStyle(style)
    }

    override func deleteWordBackward(_ sender: Any?) { delete(extending: moveWordBackwardAndModifySelection) }
    override func deleteToBeginningOfLine(_ sender: Any?) { delete(extending: moveToLeftEndOfLineAndModifySelection) }

    override func deleteWordForward(_ sender: Any?) {
        guard !hasMarkedText() else { return super.deleteWordForward(sender) }
        if selectedRange().length == 0 { moveWordForwardAndModifySelection(sender) }
        if selectedRange().length > 0 { deleteBackward(sender) }
    }

    /// An address pasted over words makes them a link to it.
    override func paste(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length > 0, let pasted = NSPasteboard.general.string(forType: .string),
           let edit = ScratchpadSupport.linkEdit(pasting: pasted, over: selection, in: string) {
            perform(edit)
        } else {
            super.paste(sender)
        }
    }

    // MARK: Checkboxes and links

    /// Checks or unchecks the box whose `[` is at `box`, leaving the caret where it is.
    func toggleTask(box: Int) {
        if hasMarkedText() { unmarkText() }
        guard let edit = ScratchpadSupport.taskToggleEdit(box: box, in: string) else { return }
        var selection = selectedRange()
        let grown = edit.replacement.utf16.count - edit.range.length
        if selection.location > edit.range.location { selection.location += grown }
        perform(ScratchpadMarkEdit(range: edit.range, replacement: edit.replacement, selection: selection))
    }

    /// The paragraph under `point`, with the box or link that is right there.
    private func target(at point: NSPoint) -> (box: Int?, link: String?, character: Int)? {
        guard let container = textContainer, storage.length > 0 else { return nil }
        let origin = textContainerOrigin
        let inside = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = manager.glyphIndex(for: inside, in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyph < manager.numberOfGlyphs else { return nil }
        let character = manager.characterIndexForGlyph(at: glyph)
        guard let line = line(at: character)?.line else { return nil }
        if case .task(_, let box) = line.kind {
            let start = text.paragraphRange(for: NSRange(location: character, length: 0)).location
            if boxFrame(ofLineAt: start, line)?.insetBy(dx: -3, dy: -3).contains(point) == true { return (start + box, nil, character) }
        }
        let bounds = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let link = bounds.contains(inside) ? storage.attribute(.markdownLink, at: character, effectiveRange: nil) as? String : nil
        return (nil, link, character)
    }

    private func boxFrame(ofLineAt start: Int, _ line: ScratchpadLine) -> NSRect? {
        guard let container = textContainer else { return nil }
        let glyph = manager.glyphIndexForCharacter(at: start)
        let baseline = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + manager.location(forGlyphAt: glyph).y
        return manager.boxFrame(of: line, words: textContainerOrigin.x + container.lineFragmentPadding + theme.indent(of: line),
                               baseline: textContainerOrigin.y + baseline)
    }

    override func mouseDown(with event: NSEvent) {
        let target = target(at: convert(event.locationInWindow, from: nil))
        if let box = target?.box {
            toggleTask(box: box)
            return
        }
        let isWriting = target.map { isShowingMarks(around: $0.character) } ?? false
        super.mouseDown(with: event)
        // A click on a link opens it, unless its address is being written; with
        // Command it always does.
        guard event.clickCount == 1, let link = target?.link, selectedRange().length == 0,
              event.modifierFlags.contains(.command) || !isWriting, let url = ScratchpadSupport.linkURL(link) else { return }
        NSWorkspace.shared.open(url)
    }

    private func isShowingMarks(around character: Int) -> Bool {
        guard let shown, let line = line(at: shown.start)?.line else { return false }
        return shown.spans.contains { line.spans.indices.contains($0) && NSLocationInRange(character - shown.start, line.spans[$0].range) }
    }

    private func pointer(for event: NSEvent) -> Bool {
        guard let target = target(at: convert(event.locationInWindow, from: nil)),
              target.box != nil || (target.link != nil && !isShowingMarks(around: target.character)) else { return false }
        NSCursor.pointingHand.set()
        return true
    }

    override func cursorUpdate(with event: NSEvent) {
        if !pointer(for: event) { super.cursorUpdate(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if !pointer(for: event) { super.mouseMoved(with: event) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }

    // MARK: Accessibility

    /// A checkbox is drawn, not typed, so VoiceOver gets one of its own.
    private final class BoxElement: NSAccessibilityElement {
        weak var view: MarkdownTextView?
        var start = 0
        var box = 0

        override func accessibilityFrame() -> NSRect {
            guard let view, let window = view.window, let line = view.line(at: start)?.line,
                  let frame = view.boxFrame(ofLineAt: start, line) else { return .zero }
            return window.convertToScreen(view.convert(frame, to: nil))
        }

        override func accessibilityPerformPress() -> Bool {
            view?.toggleTask(box: box)
            return view != nil
        }
    }

    private var boxElements: [Int: BoxElement] = [:]

    override func accessibilityChildren() -> [Any]? {
        var elements: [Int: BoxElement] = [:]
        storage.enumerateAttribute(.markdownLine, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let line = (value as? MarkdownLine)?.line, case .task(let checked, let box) = line.kind else { return }
            let element = boxElements[range.location] ?? BoxElement()
            element.view = self
            element.start = range.location
            element.box = range.location + box
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.checkBox)
            element.setAccessibilityValue(checked ? 1 : 0)
            element.setAccessibilityLabel(text.substring(with: NSRange(location: range.location + line.textStart, length: line.length - line.textStart)))
            elements[range.location] = element
        }
        boxElements = elements
        return (super.accessibilityChildren() ?? []) + elements.values.sorted { $0.start < $1.start }
    }
}

extension NSTextView {
    /// Selects `selection` when the step is undone (or redone), and registers
    /// itself again each time so the pair survives any number of round trips.
    func keepSelection(_ selection: NSRange, whenUndoing: Bool) {
        undoManager?.registerUndo(withTarget: self) { textView in
            if textView.undoManager?.isUndoing == whenUndoing { textView.setSelectedRange(selection) }
            textView.keepSelection(selection, whenUndoing: whenUndoing)
        }
    }
}
