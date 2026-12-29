// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Foundation

/// Made-up elements that answer through `AccessibilityPort` instead of macOS.
/// Every question is written down, so a test can also say what was never asked.
final class AccessibilityTree {
    private var attributes: [AXUIElement: [String: Any]] = [:]
    private var owners: [AXUIElement: pid_t] = [:]
    private var answers: [String: (CFTypeRef) -> Any?] = [:]
    /// Attributes that can be set; every other write is refused.
    var settable: Set<String> = []
    var clock: TimeInterval = 100
    /// Runs before each answer, as when an app takes its time.
    var onRead: (String) -> Void = { _ in }
    private(set) var reads: [(element: AXUIElement, attribute: String)] = []
    private(set) var timeouts: [(element: AXUIElement, seconds: Float)] = []
    private(set) var writes: [(attribute: String, value: CFTypeRef)] = []
    /// Questions asked without a time limit set on their element just before.
    private(set) var unlimited: [String] = []
    private var limited: AXUIElement?
    private var next: pid_t = 1_000_000

    static func use(_ body: (AccessibilityTree) -> Void) {
        let saved = AccessibilityPort.current
        defer { AccessibilityPort.current = saved }
        let tree = AccessibilityTree()
        AccessibilityPort.current = tree.port
        body(tree)
    }

    private var port: AccessibilityPort {
        var port = AccessibilityPort()
        port.isTrusted = { true }
        port.isGranted = { true }
        port.uptime = { [unowned self] in clock }
        port.pid = { [unowned self] in owners[$0] ?? Self.pid(of: $0) }
        port.read = { [unowned self] element, attribute in
            reads.append((element, attribute))
            noteLimit(of: element, for: attribute)
            onRead(attribute)
            guard let value = attributes[element]?[attribute] else { return (.noValue, nil) }
            return (.success, value as CFTypeRef)
        }
        port.readParameterized = { [unowned self] element, attribute, parameter in
            noteLimit(of: element, for: attribute)
            guard let value = answers[attribute]?(parameter) else { return (.attributeUnsupported, nil) }
            return (.success, value as CFTypeRef)
        }
        port.canWrite = { [unowned self] in settable.contains($1) }
        port.write = { [unowned self] _, attribute, value in
            guard settable.contains(attribute) else { return .attributeUnsupported }
            writes.append((attribute, value))
            return .success
        }
        port.setTimeout = { [unowned self] in
            timeouts.append(($0, $1))
            limited = $0
            return .success
        }
        return port
    }

    private func noteLimit(of element: AXUIElement, for attribute: String) {
        if limited != element { unlimited.append(attribute) }
        limited = nil
    }

    private static func pid(of element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    /// An app when `owner` is nil, else an element of that app.
    @discardableResult
    func add(_ attributes: [String: Any], in owner: pid_t? = nil, pid: pid_t? = nil) -> AXUIElement {
        next += 1
        let element = AXUIElementCreateApplication(pid ?? next)
        self.attributes[element] = attributes
        owners[element] = owner
        return element
    }

    func set(_ attribute: String, of element: AXUIElement, to value: Any?) { attributes[element]?[attribute] = value }
    func answer(_ attribute: String, with answer: @escaping (CFTypeRef) -> Any?) { answers[attribute] = answer }
    func asked(_ attribute: String, of element: AXUIElement) -> Bool {
        reads.contains { $0.element == element && $0.attribute == attribute }
    }

    static func value(_ point: CGPoint) -> AXValue { var point = point; return AXValueCreate(.cgPoint, &point)! }
    static func value(_ size: CGSize) -> AXValue { var size = size; return AXValueCreate(.cgSize, &size)! }
    static func value(_ rect: CGRect) -> AXValue { var rect = rect; return AXValueCreate(.cgRect, &rect)! }
    static func value(_ range: CFRange) -> AXValue { var range = range; return AXValueCreate(.cfRange, &range)! }
}

enum AccessibilityPortTests {
    static func run(_ suite: TestSuite) {
        reading(suite)
        enclosingWindow(suite)
        selection(suite)
        menus(suite)
    }

    private static func reading(_ suite: TestSuite) {
        AccessibilityTree.use { tree in
            let frame = CGRect(x: 10, y: 20, width: 300, height: 200)
            let window = tree.add([kAXPositionAttribute: AccessibilityTree.value(frame.origin),
                                   kAXSizeAttribute: AccessibilityTree.value(frame.size),
                                   kAXURLAttribute: URL(fileURLWithPath: "/Applications/Example.app") as NSURL,
                                   kAXTitleAttribute: "Example", kAXMinimizedAttribute: true], in: 7)
            suite.expect(window.axFrame == frame && window.axString(kAXTitleAttribute) == "Example"
                && window.axURL(kAXURLAttribute)?.path == "/Applications/Example.app"
                && window.axBool(kAXMinimizedAttribute) == true && window.axPID == 7, "an element's attributes are read by type")
            suite.expect(window.axPoint(kAXSizeAttribute) == nil && window.axElement(kAXTitleAttribute) == nil
                && window.axElements(kAXTitleAttribute) == nil && window.axSize(kAXTitleAttribute) == nil
                && window.axBool("AXFullScreen") == nil, "a value of another type, or none, is no value")
            tree.set(kAXSizeAttribute, of: window, to: AccessibilityTree.value(CGSize(width: 300, height: 0)))
            suite.expect(window.axFrame == nil, "an element without an area has no frame")

            suite.expect(!window.axMove(to: .zero) && !window.axCanSet(kAXPositionAttribute), "a refused write says so")
            tree.settable = [kAXPositionAttribute, kAXSizeAttribute]
            suite.expect(window.axMove(to: CGPoint(x: 5, y: 6)) && window.axResize(to: CGSize(width: 7, height: 8))
                && window.axCanSet(kAXSizeAttribute) && tree.writes.map(\.attribute) == [kAXPositionAttribute, kAXSizeAttribute]
                && AXUIElement.unwrap(tree.writes[0].value, .cgPoint, CGPoint.zero) == CGPoint(x: 5, y: 6)
                && AXUIElement.unwrap(tree.writes[1].value, .cgSize, CGSize.zero) == CGSize(width: 7, height: 8),
                "moving writes the position and resizing the size")

            let top = NSScreen.withMenuBar?.frame.maxY ?? 0
            suite.expect(NSScreen.flipped(CGPoint(x: 3, y: 4)) == CGPoint(x: 3, y: top - 4)
                && NSScreen.flipped(CGRect(x: 1, y: 2, width: 30, height: 40)) == CGRect(x: 1, y: top - 42, width: 30, height: 40),
                "a place on screen is measured from the menu bar's top, its lower edge becoming the upper one")

            _ = AXUIElement.app(42)
            _ = AXUIElement.app(43, timeout: 0.1)
            suite.expect(tree.timeouts.map(\.seconds) == [0.35, 0.1]
                && tree.timeouts.map(\.element) == [AXUIElementCreateApplication(42), AXUIElementCreateApplication(43)],
                "an app's element comes with a cap on how long it may take")
        }
    }

    private static func enclosingWindow(_ suite: TestSuite) {
        AccessibilityTree.use { tree in
            let app = tree.add([:], pid: 7)
            let window = tree.add([kAXRoleAttribute: kAXWindowRole, kAXParentAttribute: app], in: 7)
            let sheet = tree.add([kAXRoleAttribute: kAXSheetRole, kAXParentAttribute: window], in: 7)
            func child(_ attributes: [String: Any]) -> AXUIElement {
                tree.add(attributes.merging([kAXRoleAttribute: kAXButtonRole]) { first, _ in first }, in: 7)
            }
            suite.expect(window.axEnclosingWindow == window && child([kAXWindowAttribute: window]).axEnclosingWindow == window
                && child([kAXTopLevelUIElementAttribute: window]).axEnclosingWindow == window,
                "an element names its window itself")
            suite.expect(child([kAXWindowAttribute: sheet, kAXParentAttribute: sheet]).axEnclosingWindow == window,
                         "a sheet is not the window, the one it hangs from is")
            suite.expect(child([kAXParentAttribute: child([kAXParentAttribute: app])]).axEnclosingWindow == nil
                && app.axEnclosingWindow == nil, "an element outside any window has none")
            // Chromium turns on its accessibility mode for good when asked (#953).
            suite.expect(!tree.asked(kAXRoleAttribute, of: app), "the walk never asks an app itself for its role")

            func chain(_ depth: Int) -> AXUIElement {
                (0..<depth).reduce(window) { parent, _ in child([kAXParentAttribute: parent]) }
            }
            suite.expect(chain(8).axEnclosingWindow == window && chain(9).axEnclosingWindow == nil,
                         "the walk up gives up after eight parents")
        }
    }

    private static func selection(_ suite: TestSuite) {
        AccessibilityTree.use { tree in
            let field = tree.add([kAXSelectedTextRangeAttribute: AccessibilityTree.value(CFRange(location: 3, length: 4)),
                                  kAXNumberOfCharactersAttribute: 11, kAXValueAttribute: "One more try"], in: 7)
            let app = tree.add([kAXFocusedUIElementAttribute: field], pid: 7)
            func probe() -> SelectedTextReader.FocusedTextSelection? {
                SelectedTextReader.focusedTextSelection(processID: 7, timeout: 0.2)
            }
            let found = probe()
            suite.expect(found?.range == NSRange(location: 3, length: 4) && found?.textLength == 11
                && found?.text(in: NSRange(location: 4, length: 4)) == "more"
                && found?.text(in: NSRange(location: 10, length: 4)) == nil, "a short field's text is cut from its value")
            suite.expect(!tree.reads.contains { $0.attribute == kAXRoleAttribute } && tree.unlimited.isEmpty
                && tree.timeouts.allSatisfy { $0.seconds <= 0.2 }, "the probe never asks for a role and caps each question")

            tree.answer(kAXStringForRangeParameterizedAttribute) { parameter in
                AXUIElement.unwrap(parameter, .cfRange, CFRange()).map { "\($0.location)+\($0.length)" }
            }
            suite.expect(found?.text(in: NSRange(location: 4, length: 4)) == "4+4", "a range asked for directly comes first")
            tree.answer(kAXStringForRangeParameterizedAttribute) { _ in nil }
            tree.set(kAXNumberOfCharactersAttribute, of: field, to: SelectedTextReader.wholeValueLimit + 1)
            suite.expect(probe()?.text(in: NSRange(location: 4, length: 4)) == nil, "a long document is never copied whole")
            tree.set(kAXNumberOfCharactersAttribute, of: field, to: 11)

            tree.clock += 0.2
            suite.expect(found?.text(in: NSRange(location: 4, length: 4)) == nil, "the text is asked within the probe's own time")
            for slow in [kAXFocusedUIElementAttribute, kAXSelectedTextRangeAttribute] {
                tree.onRead = { [unowned tree] in if $0 == slow { tree.clock += 0.25 } }
                suite.expect(probe() == nil, "a question answered too late ends the probe")
            }
            tree.onRead = { _ in }
            tree.set(kAXSelectedTextRangeAttribute, of: field, to: AccessibilityTree.value(CFRange(location: 3, length: 0)))
            suite.expect(probe() == nil, "an empty selection is no selection")

            tree.set(kAXSelectedTextAttribute, of: field, to: "more")
            tree.set(kAXSelectedTextRangeAttribute, of: field, to: AccessibilityTree.value(CFRange(location: 4, length: 4)))
            var bounds = CGRect(x: 1, y: 2, width: 30, height: 12)
            tree.answer(kAXBoundsForRangeParameterizedAttribute) { _ in AccessibilityTree.value(bounds) }
            suite.expect(SelectedTextReader.read(processID: 7)?.bounds == nil
                && SelectedTextReader.read(processID: 7, includeBounds: true)?.bounds == bounds, "the selection's place is read when asked")
            bounds.size.height = 0
            suite.expect(SelectedTextReader.read(processID: 7, includeBounds: true)?.bounds == nil, "a place without an area is none")

            tree.set(kAXSelectedTextAttribute, of: field, to: nil)
            tree.set("AXSelectedTextMarkerRange", of: field, to: "markers")
            tree.answer("AXStringForTextMarkerRange") { $0 as? String == "markers" ? "from a page" : nil }
            let page = SelectedTextReader.read(processID: 7)
            suite.expect(page?.text == "from a page" && page?.fromTextMarkers == true, "a browser page's selection comes from its markers")
            tree.set(kAXFocusedUIElementAttribute, of: app, to: nil)
            suite.expect(SelectedTextReader.read(processID: 7) == nil && probe() == nil, "nothing focused, nothing selected")
        }
    }

    private static func menus(_ suite: TestSuite) {
        AccessibilityTree.use { tree in
            func item(_ title: String, _ extra: [String: Any] = [:], children: [AXUIElement] = []) -> AXUIElement {
                tree.add([kAXRoleAttribute: kAXMenuItemRole, kAXTitleAttribute: title, kAXChildrenAttribute: children]
                    .merging(extra) { _, second in second }, in: 7)
            }
            func menu(_ items: [AXUIElement]) -> AXUIElement {
                tree.add([kAXRoleAttribute: kAXMenuRole, kAXChildrenAttribute: items], in: 7)
            }
            func shortcut(_ key: String, _ modifiers: Int) -> [String: Any] {
                [kAXMenuItemCmdCharAttribute: key, kAXMenuItemCmdModifiersAttribute: modifiers]
            }
            let export = item("Export", children: [menu([item("As PDF ", shortcut("e", 2))])])
            let file = [item("New", shortcut("n", 0)), item("Off", [kAXEnabledAttribute: false]), item(""), export,
                        item("Plain", shortcut("k", 13)), item("Deep", children: [menu([item("Deeper", children: [
                            menu([item("Deepest")])])])])]
            let bar = tree.add([kAXChildrenAttribute: ["Apple", "File", "Window"].map {
                tree.add([kAXTitleAttribute: $0, kAXChildrenAttribute: [menu(file)]], in: 7)
            }], in: 7)
            let app = tree.add([kAXMenuBarAttribute: bar], pid: 7)
            let found = CommandBarMenus.items(for: 7)
            suite.expect(found.map { ($0.path + [$0.title]).joined(separator: " > ") } == ["File > New", "File > Export > As PDF", "File > Plain"],
                         "an app's menus become commands, without the ones turned off, too deep or in the system's menus")
            suite.expect(found.map(\.shortcut) == ["⌘N", "⌥⌘E", "⌃⇧K"], "a command shows the shortcut its menu shows")

            tree.set(kAXChildrenAttribute, of: bar, to: [tree.add([kAXTitleAttribute: "Many", kAXChildrenAttribute: [
                menu((0..<450).map { item("Item \($0)") })]], in: 7)])
            suite.expect(CommandBarMenus.items(for: 7).count == 400, "a menu without end stops at 400 commands")
            tree.set(kAXMenuBarAttribute, of: app, to: nil)
            suite.expect(CommandBarMenus.items(for: 7).isEmpty, "an app without a menu bar has no commands")
        }
    }
}
