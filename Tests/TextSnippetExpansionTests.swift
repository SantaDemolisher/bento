// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Runs the production expansion routine against recorded key events, a stand-in paste and a
/// stand-in reading of the focused field.
enum TextSnippetExpansionTests {
    static let syntheticMarker: Int64 = 1
    /// Everything the routine does, in order: "ask" when it reads the focused field's selection,
    /// "ask text" with the range when it reads the text before it, "⌫" for each backspace, typed
    /// text as itself, "key N" for any other key, and the stand-in paste's own steps.
    static var log: [String] = []
    static var focusedSelection: (range: NSRange, textLength: Int)?
    static var textBefore: String?
    static var ownWindowIsKey = false
    static var onModifiersReleased: (() -> Void)?
    static var onPost: (() -> Void)?

    /// Holds the parts of the service that keep keys back while a snippet waits to be pasted.
    final class Typing {
        typealias CGEvent = TextSnippetExpansionTests.CGEvent
        static let syntheticMarker = TextSnippetExpansionTests.syntheticMarker
        let inputLock = NSLock()
        var heldKeys: [CGEvent]?
        var buffer = ""
        static func text(of event: CGEvent) -> String { event.text }
        /// Whether the key was kept back.
        func type(_ text: String) -> [Bool] {
            text.map {
                let key = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!
                key.text = String($0)
                return holdKey(key)
            }
        }
    }

    final class CGEventSource {
        var userData: Int64 = 0
        init?(stateID: CGEventSourceStateID) {}
    }

    final class CGEvent {
        let keyCode: CGKeyCode
        let keyDown: Bool
        var flags: CGEventFlags = []
        var text = ""
        var isMarked = false
        var type = CGEventType.keyDown
        init?(keyboardEventSource: CGEventSource?, virtualKey: CGKeyCode, keyDown: Bool) {
            keyCode = virtualKey
            self.keyDown = keyDown
        }
        func copy() -> CGEvent? {
            let copy = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown)
            copy?.text = text
            return copy
        }
        func setIntegerValueField(_ field: CGEventField, value: Int64) {
            isMarked = field == .eventSourceUserData && value == syntheticMarker
        }
        func keyboardSetUnicodeString(stringLength: Int, unicodeString: [UInt16]) {
            text = String(decoding: unicodeString.prefix(stringLength), as: UTF16.self)
        }
        func post(tap: CGEventTapLocation) {
            guard keyDown, type == .keyDown else { return }
            onPost?()
            if !text.isEmpty {
                log.append(text)
            } else {
                log.append(keyCode == CGKeyCode(kVK_Delete) ? "⌫" : "key \(keyCode)")
            }
        }
    }

    enum NSWorkspace {
        static let shared = Workspace()
        struct Workspace { let frontmostApplication: Application? = Application() }
        struct Application { let processIdentifier: pid_t = 42 }
    }

    enum SelectedTextReader {
        struct FocusedTextSelection {
            let range: NSRange
            let textLength: Int
            func text(in range: NSRange) -> String? {
                log.append("ask text \(range.location)..<\(NSMaxRange(range))")
                return textBefore
            }
        }
        static func focusedTextSelection(processID: pid_t, timeout: TimeInterval) -> FocusedTextSelection? {
            log.append("ask")
            return focusedSelection.map { FocusedTextSelection(range: $0.range, textLength: $0.textLength) }
        }
    }

    /// Posts at once what the real paste posts after the modifiers come up.
    final class TransientPaste {
        static let shared = TransientPaste()
        func paste(_ text: String,
                   canPostShortcut: (() -> Bool)? = nil,
                   willPostShortcut: (() -> Void)? = nil,
                   didPostShortcut: (() -> Void)? = nil,
                   didFail: (() -> Void)? = nil) -> Bool {
            log.append("modifiers up")
            onModifiersReleased?()
            guard canPostShortcut?() != false else { didFail?(); return true }
            willPostShortcut?()
            log.append("paste \(text)")
            didPostShortcut?()
            return true
        }
    }

    static func run(_ suite: TestSuite) {
        func reset() {
            log = []
            focusedSelection = nil
            textBefore = nil
            ownWindowIsKey = false
            onModifiersReleased = nil
            onPost = nil
        }
        defer { reset() }
        let completion = (range: NSRange(location: 6, length: 2), textLength: 8)
        let deletes = { (count: Int) in Array(repeating: "⌫", count: count) }

        reset()
        focusedSelection = completion
        textBefore = "gitgra"
        _ = postExpansion(deleteCount: 6, typedTrigger: "gitgra", text: "StartEnd",
                          trailingKeyCode: nil, trailingFlags: [])
        suite.expect(log == ["ask", "ask text 0..<6"] + deletes(7) + ["StartEnd"],
                     "an inline completion after a typed trigger takes one more backspace (issue #1377)")

        reset()
        _ = postExpansion(deleteCount: 6, typedTrigger: "gitgra", text: "StartEnd",
                          trailingKeyCode: nil, trailingFlags: [])
        suite.expect(log == ["ask"] + deletes(6) + ["StartEnd"],
                     "a field without a completion gets exactly the trigger's backspaces")

        reset()
        focusedSelection = (range: NSRange(location: 6, length: 4), textLength: 31)
        textBefore = "gitgra"
        _ = postExpansion(deleteCount: 6, typedTrigger: "gitgra", text: "StartEnd",
                          trailingKeyCode: nil, trailingFlags: [])
        suite.expect(log == ["ask"] + deletes(6) + ["StartEnd"],
                     "a selection short of the end, like a terminal's scrollback, keeps the trigger's backspaces")

        reset()
        ownWindowIsKey = true
        focusedSelection = completion
        textBefore = "gitgra"
        _ = postExpansion(deleteCount: 6, typedTrigger: "gitgra", text: "StartEnd",
                          trailingKeyCode: nil, trailingFlags: [])
        suite.expect(log == deletes(6) + ["StartEnd"],
                     "a key panel of ours, like the island's scratchpad, never asks the app behind it")

        reset()
        focusedSelection = completion
        textBefore = "search"
        _ = postExpansion(deleteCount: 6, typedTrigger: "gitgra", text: "StartEnd",
                          trailingKeyCode: nil, trailingFlags: [])
        suite.expect(log == ["ask", "ask text 0..<6"] + deletes(6) + ["StartEnd"],
                     "a selection after text other than the typed trigger, as behind a launcher, keeps the count")

        reset()
        focusedSelection = completion
        _ = postExpansion(deleteCount: 6, typedTrigger: "gitgra", text: "StartEnd",
                          trailingKeyCode: nil, trailingFlags: [])
        suite.expect(log == ["ask", "ask text 0..<6"] + deletes(6) + ["StartEnd"],
                     "a field that gives only its selection and length, or runs out of time, keeps the count")

        reset()
        focusedSelection = completion
        textBefore = ";test"
        _ = postExpansion(deleteCount: 5, typedTrigger: ";test", text: "test123",
                          trailingKeyCode: CGKeyCode(kVK_Space), trailingFlags: [], trailingText: " ")
        suite.expect(log == ["ask", "ask text 1..<6"] + deletes(6) + ["test123", "key \(kVK_Space)"],
                     "a delimiter-completed trigger clears the completion before typing and the delimiter")

        reset()
        focusedSelection = completion
        textBefore = ";test"
        _ = postExpansion(deleteCount: 5, typedTrigger: ";test", text: "first\nsecond",
                          trailingKeyCode: CGKeyCode(kVK_Space), trailingFlags: [], trailingText: " ")
        suite.expect(log == ["modifiers up", "ask", "ask text 1..<6"] + deletes(6) + ["paste first\nsecond "],
                     "a multi-line snippet asks the field only when its backspaces go out with the paste")

        reset()
        var sameTarget = true
        onModifiersReleased = { sameTarget = false }
        _ = postExpansion(deleteCount: 5, typedTrigger: ";test", text: "first\nsecond",
                          trailingKeyCode: nil, trailingFlags: [], failureKeyCode: CGKeyCode(kVK_ANSI_T),
                          canPost: { sameTarget })
        suite.expect(log == ["modifiers up"],
                     "after a target change an asynchronous snippet never deletes or replays a key into the new app")

        reset()
        focusedSelection = completion
        _ = postExpansion(deleteCount: 0, typedTrigger: "", text: "StartEnd", trailingKeyCode: nil, trailingFlags: [])
        suite.expect(log == ["StartEnd"],
                     "an insertion with no trigger to clear never asks the field or deletes")

        reset()
        let typing = Typing()
        suite.expect(typing.type("a") == [false], "no key is kept back while no snippet waits")
        typing.heldKeys = []
        suite.expect(typing.type("hi") == [true, true] && log.isEmpty, "keys typed while a snippet waits are kept back")
        onPost = {
            onPost = nil
            suite.expect(typing.type("!") == [true], "a key typed while the others go out waits its turn")
        }
        typing.releaseHeldKeys(typing: true)
        suite.expect(log == ["h", "i", "!"] && typing.heldKeys == nil && typing.type("b") == [false],
                     "they follow the snippet in order, then typing is free again: \(log)")
        suite.expect(typing.buffer == "hi!", "and can begin another trigger")

        for key in [" ", "\r", "\u{7F}", "\u{F702}"] {
            typing.heldKeys = []
            _ = typing.type(key + "x")
            typing.releaseHeldKeys(typing: true)
            suite.expect(typing.buffer == "x", "a space, Return, Delete or arrow among them starts a trigger over")
        }

        log = []
        typing.heldKeys = []
        _ = typing.type("no")
        typing.releaseHeldKeys(typing: false)
        suite.expect(log.isEmpty && typing.heldKeys == nil, "they are dropped when the caret has gone elsewhere, and none stays back")
    }
}
