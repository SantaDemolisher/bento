// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Notes are written in these tests as they read on one line: ⏎ ends a line,
/// | is the caret and ⟨ ⟩ hold a selection.
enum ScratchpadEditingTests {
    private struct Note {
        let text: String
        let selection: NSRange

        init(_ written: String) {
            var text = "", marks: [Int] = []
            for character in written.replacingOccurrences(of: "⏎", with: "\n") {
                if "|⟨⟩".contains(character) { marks.append(text.utf16.count) } else { text.append(character) }
            }
            self.text = text
            let start = marks.first ?? text.utf16.count
            selection = NSRange(location: start, length: (marks.last ?? start) - start)
        }

        init(text: String, selection: NSRange) {
            self.text = text
            self.selection = selection
        }

        func applying(_ edit: ScratchpadMarkEdit) -> Note {
            Note(text: (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement), selection: edit.selection)
        }

        var written: String {
            let whole = text as NSString
            let before = whole.substring(to: selection.location), inside = whole.substring(with: selection)
            let after = whole.substring(from: NSMaxRange(selection))
            return (selection.length == 0 ? before + "|" + after : before + "⟨" + inside + "⟩" + after)
                .replacingOccurrences(of: "\n", with: "⏎")
        }
    }

    static func run(_ suite: TestSuite) {
        lines(suite)
        lists(suite)
        words(suite)
        agreesWithTheReading(suite)
        shortcuts(suite)
        typing(suite)
        moving(suite)
        inputMethods(suite)
        restyling(suite)
    }

    // MARK: Reading

    private static func lines(_ suite: TestSuite) {
        func kind(_ line: String, in fence: ScratchpadFence? = nil) -> ScratchpadLine.Kind { ScratchpadLine(line, in: fence).kind }
        suite.expect(kind("# a") == .heading(1) && kind("###### a") == .heading(6) && kind("#a") == .body && kind("####### a") == .body,
                     "a heading needs its space and stops at six levels")
        suite.expect(kind("- a") == .bullet && kind("* a") == .bullet && kind("+ a") == .bullet && kind("-a") == .body && kind("-") == .body,
                     "a bullet is a mark and a space")
        suite.expect(kind("3. a") == .numbered("3.") && kind("12) a") == .numbered("12)") && kind("1.a") == .body && kind("1234567890. a") == .body,
                     "a number is up to nine digits, a dot or bracket, and a space")
        suite.expect(kind("- [ ] a") == .task(checked: false, box: 2) && kind("  - [x] a") == .task(checked: true, box: 4)
                     && kind("- [] a") == .task(checked: false, box: 2) && kind("- [ ]a") == .bullet && kind("1. [ ] a") == .numbered("1."),
                     "a task is a bullet whose words start with a box")
        suite.expect(kind("---") == .rule && kind("* * *") == .rule && kind("--") == .body && kind("--- a") == .body, "a rule is three marks alone")
        let ticks = ScratchpadFence(mark: 0x60, count: 3)
        suite.expect(kind("```swift") == .fence && ScratchpadLine("```swift").fence == ticks && kind("``` a `b`") == .body,
                     "three backticks open a block, unless a later one makes them inline code")
        suite.expect(kind("- **a**", in: ticks) == .code && ScratchpadLine("- **a**", in: ticks).spans.isEmpty
                     && ScratchpadLine("```", in: ticks).fence == nil && ScratchpadLine("~~~", in: ticks).fence == ticks,
                     "a block is only text until the same mark closes it")
        let quoted = ScratchpadLine("> > - [ ] a")
        suite.expect(quoted.quoteDepth == 2 && quoted.kind == .task(checked: false, box: 6) && quoted.textStart == 10, "a list keeps the quotes around it")
        suite.expect(ScratchpadLine("- a").textColumn == 2 && ScratchpadLine("10. a").textColumn == 4 && ScratchpadLine("\t- a").indent == 4,
                     "what is nested starts under the words, and a tab is four columns")
    }

    /// Foundation's Markdown, which the formatted reading uses, is the judge of
    /// what is bold. The notes are random but the same on every run.
    private static func agreesWithTheReading(_ suite: TestSuite) {
        var seed: UInt64 = 20_261_221
        func random(_ count: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(count))
        }
        let parts = ["a", "b ", " ", "*c*", "**d**", "~~e~~", "`f`", "[g](h)", ".", "é", "\\*", "_i_", "***j***"]
        var different: [String] = []
        for _ in 0..<1500 {
            let line = "a" + (0..<(1 + random(7))).map { _ in parts[random(parts.count)] }.joined()
            let units = Array(line.utf16)
            let own = ScratchpadInlineText(units, from: 0).atoms.map { "\($0.unit):\($0.style.rawValue):\($0.link != nil)" }
            guard let read = try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { continue }
            var reading: [String] = []
            for run in read.runs {
                var style: ScratchpadInlineText.Style = []
                let intent = run.inlinePresentationIntent ?? []
                if intent.contains(.stronglyEmphasized) { style.insert(.bold) }
                if intent.contains(.emphasized) { style.insert(.italic) }
                if intent.contains(.strikethrough) { style.insert(.strikethrough) }
                if intent.contains(.code) { style.insert(.code) }
                for unit in String(read[run.range].characters).utf16 { reading.append("\(unit):\(style.rawValue):\(run.link != nil)") }
            }
            if own != reading { different.append(line) }
        }
        suite.expect(different.count <= 3, "the editor and the formatted reading agree on what is bold, not on \(different.prefix(5))")
    }

    // MARK: Lists

    private static func check(_ suite: TestSuite, _ from: String, _ wanted: String?, _ why: String, _ edit: (Note) -> ScratchpadMarkEdit?) {
        let note = Note(from)
        let got = edit(note).map { note.applying($0).written }
        suite.expect(got == wanted, "\(why): \(from) gives \(wanted ?? "no edit"), got \(got ?? "no edit")")
    }

    private static func lists(_ suite: TestSuite) {
        for (from, wanted, why) in [
            ("- a|", "- a⏎- |", "Return opens the next bullet"),
            ("- a⏎- |", "- a⏎|", "an empty item ends the list"),
            ("- a⏎  - |", "- a⏎- |", "an empty nested item steps out first"),
            ("1. a|⏎2. b⏎3. c", "1. a⏎2. |⏎3. b⏎4. c", "the numbers below move on"),
            ("8. a⏎9. b|⏎10. c⏎    - d", "8. a⏎9. b⏎10. |⏎11. c⏎    - d", "past nine too"),
            ("8. a|⏎9. c⏎   - d⏎10. e", "8. a⏎9. |⏎10. c⏎    - d⏎11. e", "a wider number carries what is nested under it"),
            ("- [x] a|b", "- [x] a⏎- [ ] |b", "a task opens an unchecked one"),
            ("- [x] |ab", "- [ ] ⏎- [x] |ab", "a box stays with its words"),
            ("> - a|", "> - a⏎> - |", "a list in a quote stays in it"),
            ("> - |", "> |", "and ends inside it"),
            ("> a⏎> |", "> a⏎|", "an empty line leaves a quote"),
            ("# |Title", "⏎# |Title", "room above a heading does not unmake it"),
            ("a **bo|ld** b", "a **bo**⏎**|ld** b", "bold closes on one line and opens on the next"),
            ("```⏎  x|", "```⏎  x⏎  |", "code keeps its indentation"),
            ("# Tit|le", nil, "elsewhere Return is only a new line"),
            ("```⏎- a|", nil, "nor is there a list inside code"),
        ] as [(String, String?, String)] {
            check(suite, from, wanted, why) { ScratchpadEditing.returnKey(in: $0.text, at: $0.selection.location) }
        }
        for (from, wanted, why, outdent) in [
            ("- a⏎- b|", "- a⏎  - b|", "Tab nests under the item above", false),
            ("- a|", "- a|", "the first item has nothing to go under", false),
            ("- a⏎  - b|", "- a⏎  - b|", "nor can one go two deeper", false),
            ("1. a⏎2. b|⏎3. c", "1. a⏎   1. b|⏎2. c", "numbers follow the move", false),
            ("- a⏎- |b⏎  - c⏎- d", "- a⏎  - |b⏎    - c⏎- d", "what is nested comes along", false),
            ("- a⏎- ⟨b⏎- c⟩⏎- d", "- a⏎  - ⟨b⏎  - c⟩⏎- d", "every selected item moves", false),
            ("words|", nil, "outside a list Tab is a tab", false),
            ("1. a⏎   1. b|⏎2. c", "1. a⏎2. b|⏎3. c", "Shift-Tab goes back beside the parent", true),
            ("- a⏎⟨  - b⏎  - c⏎⟩- d", "- a⏎⟨- b⏎- c⟩⏎- d", "a selection ending at a line's start leaves that line", true),
        ] as [(String, String?, String, Bool)] {
            check(suite, from, wanted, why) { ScratchpadEditing.indent(in: $0.text, selection: $0.selection, outdent: outdent) }
        }
        for (from, wanted) in [("  - [ ] |a", "|a"), ("## |a", "|a"), ("> > |a", "> |a"), ("> # |a", "> |a"), ("- a|", nil)] as [(String, String?)] {
            check(suite, from, wanted, "Delete in front of the words takes the mark off") {
                ScratchpadEditing.deleteBackward(in: $0.text, at: $0.selection.location)
            }
        }
        for (from, wanted) in [("a|⏎- b", "a|b"), ("a|⏎b", nil), ("a|", nil)] as [(String, String?)] {
            check(suite, from, wanted, "forward delete brings words up without their mark") {
                ScratchpadEditing.deleteForward(in: $0.text, at: $0.selection.location)
            }
        }
    }

    // MARK: Words

    private static func words(_ suite: TestSuite) {
        for (style, from, wanted) in [
            (.bold, "a ⟨**b** c⟩", "a **⟨b c⟩**"), (.bold, "**one ⟨two⟩**", "**one** ⟨two⟩"), (.bold, "**o⟨n⟩e**", "**o**⟨n⟩**e**"),
            (.bold, "⟨- a⏎- b⟩", "- **⟨a**⏎- **b⟩**"), (.italic, "**⟨note⟩**", "***⟨note⟩***"), (.underline, "⟨a⟩ b", "<u>⟨a⟩</u> b"),
            (.bold, "[a ⟨b](u) c⟩", "[a **⟨b**](u) **c⟩**"), (.code, "a ⟨\\*b⟩", "a `⟨*b⟩`"), (.code, "⟨a`b⟩", "``⟨a`b⟩``"),
            // Markdown has no way to say this, so no stray stars appear.
            (.bold, "a⟨(b)⟩c", nil),
        ] as [(ScratchpadInlineText.Style, String, String?)] {
            check(suite, from, wanted, "formatting covers the words, not the marks") {
                ScratchpadInlineText.toggle(style, in: $0.text, selection: $0.selection)
            }
        }
        for (from, wanted) in [("**⟨b⟩**", "|"), ("**bold ⟨text⟩**", "**bold** |"), ("**bo⟨ld** a⟩nd", "**bo|**nd"), ("**a⟨b**⏎- c⟩d", "**a|**d"),
                               ("ab⟨⏎⟩- c", "ab|c"), ("\\⟨*⟩a", "|a"), ("**bo⟨l⟩d**", nil), ("⟨**a** b⟩", nil)] as [(String, String?)] {
            check(suite, from, wanted, "deleting never leaves half a mark") { ScratchpadInlineText.deleting($0.selection, in: $0.text) }
        }
        func pasting(_ address: String) -> (Note) -> ScratchpadMarkEdit? {
            { ScratchpadSupport.linkEdit(pasting: address, over: $0.selection, in: $0.text) }
        }
        check(suite, "see ⟨this⟩", "see [this](https://a.b/c)|", "an address pasted over words links them", pasting("https://a.b/c\n"))
        check(suite, "see ⟨this⟩", nil, "other text replaces them", pasting("two words"))
        check(suite, "⟨https://a.b⟩", nil, "an address replaces an address", pasting("https://c.d"))
        suite.expect(ScratchpadSupport.linkURL("example.com/a")?.absoluteString == "https://example.com/a"
                     && ScratchpadSupport.linkURL("mailto:a@b.c")?.scheme == "mailto" && ScratchpadSupport.linkURL("url") == nil,
                     "an address without a scheme means the web, and a placeholder means nothing")
        for (from, wanted) in [("⟨a⏎b⟩", "```⏎⟨a⏎b⟩⏎```"), ("x⏎```⏎a|⏎```⏎y", "x⏎a|⏎y"),
                               // What was selected and stays is still selected, and nothing else.
                               ("~~~⏎abc⟨de⏎~~~⏎⟩TEXT", "abc⟨de⏎⟩TEXT"), ("⟨```⏎a⏎b⏎```⟩⏎c", "⟨a⏎b⏎⟩c"), ("```⏎a⏎`⟨`⟩`⏎y", "a⏎|y"),
                               ("⟨x⏎```⏎a⏎```⟩", "````⏎⟨x⏎```⏎a⏎```⟩⏎````"),
                               // Past the end of its block, nothing is taken out.
                               ("```⏎⟨x⏎```⏎F⟩ollowing", "```⏎⟨x⏎```⏎F⟩ollowing"), ("```⏎a⏎⟨```⏎b⟩⏎c", "```⏎a⏎⟨```⏎b⟩⏎c")] {
            check(suite, from, wanted, "code over several lines is a block, and comes off again") {
                ScratchpadSupport.edit(applying: .code, to: $0.text, selection: $0.selection)
            }
        }
        check(suite, "- [x] a|", "a|", "a checklist comes off whole") { ScratchpadSupport.edit(applying: .task, to: $0.text, selection: $0.selection) }
        check(suite, "- [x] a|", "- a|", "or becomes a bullet") { ScratchpadSupport.edit(applying: .bullet, to: $0.text, selection: $0.selection) }
        check(suite, "- a|", "- [ ] a|", "and a bullet a checklist") { ScratchpadSupport.edit(applying: .task, to: $0.text, selection: $0.selection) }
    }

    private static func shortcuts(_ suite: TestSuite) {
        suite.expect(ScratchpadMark.shortcut(["b", "b"], shift: false) == .bold && ScratchpadMark.shortcut(["l", "L"], shift: true) == .task
                     && ScratchpadMark.shortcut(["7", "&"], shift: true) == .bullet && ScratchpadMark.shortcut(["è", "7"], shift: true) == .bullet
                     && ScratchpadMark.shortcut(["b", "B"], shift: true) == nil,
                     "shortcuts work whether or not a digit needs Shift")
        let labels = ScratchpadMark.allCases.map(\.shortcutLabel)
        suite.expect(Set(labels).count == labels.count && !labels.contains(""), "every mark has a shortcut of its own")
        // The pad's own keys, and the ones every text field has.
        let taken = Set("⌘T ⌘W ⌘F ⌘G ⌘C ⌘V ⌘X ⌘A ⌘Z ⇧⌘Z ⇧⌘G ⌘, ⌘Q ⌘H".split(separator: " ").map(String.init))
        suite.expect(taken.isDisjoint(with: labels), "and none that is already taken")
    }

    // MARK: The editor

    private struct Editor {
        let window: NSWindow
        let view: MarkdownTextView

        init(_ from: String) {
            let scroll = MarkdownTextView.scrollable()
            scroll.frame = NSRect(x: 0, y: 0, width: 360, height: 300)
            view = scroll.documentView as! MarkdownTextView
            view.allowsUndo = true
            view.isRichText = false
            view.isAutomaticTextReplacementEnabled = false
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            window = NSWindow(contentRect: scroll.frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = scroll
            let note = Note(from)
            view.string = note.text
            window.makeFirstResponder(view)
            view.setSelectedRange(note.selection)
            view.undoManager?.removeAllActions()
        }

        /// ⇥ is Tab, ⇤ Shift-Tab and ⌫ Delete.
        func type(_ keys: String) {
            for key in keys {
                switch key {
                case "⏎": view.insertNewline(nil)
                case "⇥": view.insertTab(nil)
                case "⇤": view.insertBacktab(nil)
                case "⌫": view.deleteBackward(nil)
                default: view.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0))
                }
            }
        }

        var note: Note { Note(text: view.string, selection: view.selectedRange()) }

        /// The text as it shows, without the marks that are out of sight.
        var seen: String {
            var seen = ""
            view.textStorage?.enumerateAttribute(.markdownHidden, in: NSRange(location: 0, length: view.string.utf16.count)) { hidden, range, _ in
                if hidden == nil { seen += (view.string as NSString).substring(with: range) }
            }
            return seen.replacingOccurrences(of: "\n", with: "⏎")
        }

        /// How every character is dressed, to compare one styling with another.
        var look: [String] {
            guard let storage = view.textStorage else { return [] }
            return (0..<storage.length).map { index in
                storage.attributes(at: index, effectiveRange: nil).filter { $0.key != .markdownLine }
                    // A font's description holds its address, so it goes by name.
                    .map { "\($0.key.rawValue)=" + (($0.value as? NSFont).map { "\($0.fontName) \($0.pointSize)" } ?? "\($0.value)") }
                    .sorted().joined(separator: ";")
            }
        }
    }

    /// Types into the real editor, then asks four things of it: the text, the
    /// look, that styling line by line left what styling it all at once gives,
    /// and that undo takes it all back.
    private static func edit(_ suite: TestSuite, _ from: String, _ wanted: String, seen: String? = nil, _ why: String, _ act: (Editor) -> Void) {
        let editor = Editor(from)
        act(editor)
        suite.expect(editor.note.written == wanted, "\(why): \(from) gives \(wanted), got \(editor.note.written)")
        if let seen { suite.expect(editor.seen == seen, "\(why): it shows \(seen), got \(editor.seen)") }
        suite.expect(editor.look == Editor(editor.note.written).look, "\(why): styling keeps up with every edit")
        guard let undo = editor.view.undoManager, undo.canUndo else { return }
        while undo.canUndo { undo.undo() }
        suite.expect(editor.view.string == Note(from).text, "\(why): undo takes it back, got \(editor.note.written)")
        while undo.canRedo { undo.redo() }
        suite.expect(editor.view.string == Note(wanted).text, "\(why): redo brings it again, got \(editor.note.written)")
    }

    private static func typing(_ suite: TestSuite) {
        edit(suite, "|", "- a⏎- b|", seen: "a⏎b", "a list types itself") { $0.type("- a⏎b") }
        edit(suite, "|", "1. a⏎2. b⏎   1. c⏎3. d|", "numbers follow Tab and Shift-Tab") { $0.type("1. a⏎b⏎⇥c⏎⇤d") }
        edit(suite, "|", "- [ ] milk⏎- [ ] eggs|", seen: "milk⏎eggs", "a box completes itself") { $0.type("- [] milk⏎eggs") }
        edit(suite, "|", "- [x] a|", "however it is typed") { $0.type("- [x] a") }
        edit(suite, "|", "- [ ] a|", "or without its bullet") { $0.type("[] a") }
        edit(suite, "|", "a **bold** b|", seen: "a bold b", "marks go out of sight behind the caret") { $0.type("a **bold** b") }
        edit(suite, "|", "**two words|**", seen: "**two words**", "Command-B types bold, spaces and all") { $0.view.apply(.bold); $0.type("two words") }
        edit(suite, "|", "**a**b|", seen: "ab", "and again stops it") { $0.view.apply(.bold); $0.type("a"); $0.view.apply(.bold); $0.type("b") }
        edit(suite, "|", "- **a**⏎- **b|**", "bold carries on past Return") { $0.type("- "); $0.view.apply(.bold); $0.type("a⏎b") }
        edit(suite, "**⟨bold⟩**", "**x|**", "what replaces bold words is bold") { $0.type("x") }
        edit(suite, "**bold|**", "**bolx|**", "and so is what replaces deleted ones") { $0.type(" ⌫⌫x") }
        edit(suite, "**bold|**", "**bold**|", "typing a mark that is there steps over it") { $0.type("**") }
        edit(suite, "**bold**|", "bold|", "deleting half a mark deletes the formatting") { $0.type("⌫") }
        edit(suite, "- a⏎- |b", "- a|b", "Delete takes the mark, then joins the lines") { $0.type("⌫⌫") }
        edit(suite, "**one two|**", "**one** |", "a word deletes without breaking its marks") { $0.view.deleteWordBackward(nil) }
        edit(suite, "- one two|", "- |", "Command-Delete stops at the words") { $0.view.deleteToBeginningOfLine(nil) }
        edit(suite, "|⏎below", "```swift⏎let a⏎```|⏎below", "a code block closes itself and is typed out of") { $0.type("```swift⏎let a⏎```") }
        edit(suite, "- a|", "- a⏎|", "Shift-Return is only a new line") { $0.view.insertPlainNewline() }
        edit(suite, "- [ ] a⏎- [] b|", "- [ ] a⏎- [x] b|", "a click on a box leaves the caret alone") { $0.view.toggleTask(box: 10) }
        let bold = Editor("a **bo|ld** and [link](u)")
        suite.expect(bold.view.activeMarks == [.bold], "the format bar knows what the caret is in, got \(bold.view.activeMarks)")
        bold.view.setSelectedRange(NSRange(location: 0, length: 6))
        suite.expect(bold.view.activeMarks.isEmpty, "and lights nothing that only some of the selection has")
    }

    private static func moving(_ suite: TestSuite) {
        for (from, wanted, why, move) in [
            ("- a⏎- |b", "- a|⏎- b", "left of the words is the line above", { $0.moveLeft(nil) }),
            ("- a|⏎- b", "- a⏎- |b", "and right of that the words again", { $0.moveRight(nil) }),
            ("- |a", "- |a", "with no line above it stays", { $0.moveLeft(nil) }),
            ("- a⏎- bc|", "- a⏎- |bc", "a line starts at its words", { $0.moveToBeginningOfLine(nil); $0.moveToBeginningOfLine(nil) }),
            ("- abc⏎- |b", "- |abc⏎- b", "up lands on words", { $0.moveUp(nil) }),
            ("x|yz⏎- [ ] b", "xyz⏎- [ ] |b", "and so does down", { $0.moveDown(nil) }),
        ] as [(String, String, String, (MarkdownTextView) -> Void)] {
            let editor = Editor(from)
            move(editor.view)
            suite.expect(editor.note.written == wanted, "\(why): \(from) gives \(wanted), got \(editor.note.written)")
        }
    }

    /// Letters still being composed are the input method's: they are not
    /// styled, moved or wrapped until they are final.
    private static func inputMethods(_ suite: TestSuite) {
        let nowhere = NSRange(location: NSNotFound, length: 0)
        func compose(_ steps: [String], _ final: String) -> (Editor) -> Void {
            { editor in
                for step in steps {
                    editor.view.setMarkedText(step, selectedRange: NSRange(location: step.utf16.count, length: 0), replacementRange: nowhere)
                    suite.expect(editor.view.hasMarkedText(), "styling leaves a composition open")
                }
                editor.view.insertText(final, replacementRange: nowhere)
            }
        }
        edit(suite, "- |", "- 日本|", seen: "日本", "a composition lands in a list", compose(["に", "にほ", "にほん"], "日本"))
        edit(suite, "**b|**", "**bé|**", "and inside bold", compose(["´"], "é"))
        edit(suite, "a |", "a **日本|**", "and in the formatting chosen for it") { $0.view.apply(.bold); compose(["にほん"], "日本")($0) }
    }

    /// Only the lines an edit changes are read again, which is what keeps a
    /// long note as quick to type in as a short one.
    private static func restyling(_ suite: TestSuite) {
        let filler = String(repeating: "- [ ] a **task** with `code`⏎⏎> and a quote⏎", count: 1200)
        let editor = Editor("# Top⏎words|⏎" + filler)
        func lines() -> [ObjectIdentifier] {
            var lines: [ObjectIdentifier] = []
            editor.view.textStorage?.enumerateAttribute(.markdownLine, in: NSRange(location: 0, length: editor.view.string.utf16.count)) { line, _, _ in
                if let line = line as? MarkdownLine { lines.append(ObjectIdentifier(line)) }
            }
            return lines
        }
        suite.expect(editor.view.string.utf8.count > 50_000, "the note is a long one")
        let before = Set(lines())
        editor.type("x **y")
        // AppKit may count the character after the edit as part of it.
        suite.expect(before.subtracting(lines()).count <= 2, "typing reads its own line again, not \(before.subtracting(lines()).count) lines")
        editor.type("⏎```")
        let block = Set(lines())
        suite.expect(before.subtracting(block).count <= 3, "a code block that closes itself leaves the rest alone, not \(before.subtracting(block).count) lines")
        editor.view.insertText("⏎~~~⏎".replacingOccurrences(of: "⏎", with: "\n"), replacementRange: NSRange(location: editor.view.string.utf16.count, length: 0))
        suite.expect(editor.look == Editor(editor.note.written).look, "a block left open is styled like any other text")
    }
}
