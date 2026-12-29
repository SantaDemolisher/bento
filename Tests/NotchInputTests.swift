// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI
@testable import Bento

/// Clicks and keys while the island is open, on the real service.
enum NotchInputTests {
    static func run(_ suite: TestSuite) {
        NotchDesktop.use { clickChecks(suite, $0) }
        NotchDesktop.use([DefaultsKey.notchDisplay: NotchDisplay.all.rawValue,
                          DefaultsKey.notchHideInFullscreen: true]) { previewChecks(suite, $0) }
        NotchDesktop.use { shortcutChecks(suite, $0) }
        NotchDesktop.use { escapeChecks(suite, $0) }
        NotchDesktop.use { barChecks(suite, $0) }
        NotchDesktop.use { toolChecks(suite, $0) }
        sourceChecks(suite)
    }

    /// A field an input method composes in.
    private final class Field: NSTextView {
        var composing = false
        override func hasMarkedText() -> Bool { composing }
    }

    private static func clickChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let service = mac.service!
        /// Whether the open island survives a click in another app.
        func survives(focused: Bool = false, change: () -> Void = {}, undo: () -> Void = {}) -> Bool {
            service.open(takeFocus: focused)
            mac.finishMotion()
            change()
            mac.click()
            defer { undo(); service.collapse(); mac.finishMotion() }
            return service.expanded
        }
        mac.movePointer(to: mac.away)
        suite.expect(!survives(), "a click elsewhere closes the island")
        suite.expect(survives(change: { service.pinned = true }, undo: { service.pinned = false }),
                     "a pinned island stays")
        suite.expect(survives(change: { mac.movePointer(to: mac.overIsland) }, undo: { mac.movePointer(to: mac.away) }),
                     "a click on the island itself is not elsewhere")
        suite.expect(survives(change: { mac.overStatusItem = true }, undo: { mac.overStatusItem = false }),
                     "nor is one on Bento's menu bar icon")
        suite.expect(survives(change: { mac.overAssistiveKeyboard = true },
                              undo: { mac.overAssistiveKeyboard = false }),
                     "nor one on the assistive keyboard")
        mac.overInputWindow = true
        suite.expect(survives(focused: true), "choosing an emoji or a candidate keeps the island being typed in")
        suite.expect(!survives(), "one chosen for another app is a click elsewhere")
        mac.overInputWindow = false

        let interaction = PanelInteractionState.shared
        defer { interaction.joiningWiFi = false }
        interaction.joiningWiFi = true
        suite.expect(survives(change: { service.openAppPanel() }),
                     "fetching a Wi-Fi password from another app keeps the app panel open")
        suite.expect(!survives(), "but not an island page that isn't the panel")
        interaction.joiningWiFi = false
        suite.expect(!survives(change: { service.openAppPanel() }),
                     "the app panel in the island closes on a click elsewhere")
    }

    private static func previewChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.screens = [NotchDesktop.laptop, NotchDesktop.monitor]
        mac.start()
        let service = mac.service!
        var dismissals = 0
        suite.expect(service.presentCapture(id: UUID(), content: AnyView(EmptyView()), height: 200, takeFocus: false,
                                            closeOnCollapse: false, fallback: {}, close: {},
                                            dismiss: { dismissals += 1 }, hover: { _ in }), "a screenshot preview opens in the island")
        let copy = mac.panels.first {
            $0 !== mac.panel && $0.isVisible && $0.frame.minX >= NotchDesktop.monitor.frame.minX && $0.frame.width > 40
        }
        suite.expect(copy != nil, "the other display shows a copy of the island")
        // Clicked before the island has followed the pointer over there.
        mac.movePointer(to: CGPoint(x: NotchDesktop.monitor.frame.midX, y: NotchDesktop.monitor.frame.maxY - 14))
        mac.click()
        mac.click(on: copy)
        suite.expect(dismissals == 0, "a click on a visible copy of the island keeps a screenshot preview")
        mac.movePointer(to: mac.away)
        mac.click()
        suite.expect(dismissals == 1 && service.expanded,
                     "one elsewhere hands the preview to its controller, which may keep it")
        mac.click(on: NSPanel())
        suite.expect(dismissals == 2, "and so does one in another window of Bento")
        service.pinned = true
        mac.click()
        suite.expect(dismissals == 2, "a pinned preview stays")
        service.pinned = false
        mac.fullscreenApps = [NotchDesktop.monitor.id]
        mac.workspace.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        mac.settle()
        mac.movePointer(to: CGPoint(x: NotchDesktop.monitor.frame.midX, y: NotchDesktop.monitor.frame.maxY - 14))
        mac.click()
        suite.expect(dismissals == 3, "where a copy is hidden, a click is elsewhere")
        // Still easing away, as Core Animation would draw it.
        let leaving = service.mirrors[NotchDesktop.monitor.id]!
        leaving.host.present(size: CGSize(width: 300, height: 40), geometry: leaving.model.geometry, animated: false)
        copy?.orderFrontRegardless()
        suite.expect(!leaving.model.shown && leaving.host.contains(mac.pointer),
                     "precondition: the leaving copy is under the pointer")
        mac.click()
        suite.expect(dismissals == 4, "a copy on its way out does not block it")
    }

    private static func shortcutChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let service = mac.service!
        service.open(.controls)
        for bar in [false, true] {
            for key in ["q", "h"] {
                service.collapse()
                if bar { _ = service.presentCommandBar() } else { service.open(.controls) }
                suite.expect(mac.press(key, [.command, .option]) && service.expanded,
                             "other combinations with \(key) pass through")
                mac.frontmost.pid = getpid()
                suite.expect(mac.press(key, .command) && service.expanded,
                             "with a Bento window in front, its own menu keeps ⌘\(key)")
                mac.frontmost.pid = 99_999
                suite.expect(!mac.press(key, .command) && !service.expanded,
                             "⌘\(key) with another app in front closes the island instead of Bento")
            }
        }
        service.open(.controls)
        suite.expect(!mac.press("w", .command) && !service.expanded, "Command-W closes the island")

        service.open(.controls)
        mac.send(mouse: mac.panel)
        mac.press(code: 48, in: NSPanel())
        suite.expect(!service.showsKeyboardFocus,
                     "clicks and keys in another window do not expose the island's automatic focus")
        suite.expect(mac.press(code: 48, .shift) && service.showsKeyboardFocus,
                     "Shift-Tab shows it and still reaches the controls")
        mac.send(mouse: mac.panel)
        suite.expect(service.showsKeyboardFocus, "a click after that keeps it visible")

        suite.expect(!mac.press("k", code: 40, .command) && service.showingSections, "Command-K opens Explore")
        suite.expect(!mac.press("k", code: 40, .command) && !service.showingSections, "and closes it")
        let next = NotchSupport.adjacentModule(to: .controls, modules: service.modules, backwards: false)
        suite.expect(!mac.press(code: 48, .control) && service.selected == next, "Control-Tab goes to the next page")
        suite.expect(!mac.press(code: 48, [.control, .shift]) && service.selected == .controls, "and with Shift back")
        let named = service.modules.first { $0 != .controls }!
        suite.expect(!mac.press(named.shortcutKey, [.command, .option]) && service.selected == named,
                     "a page's own key opens it")
        suite.expect(!mac.press(",", code: 43, .command) && !service.expanded,
                     "Command-Comma leaves for the island's settings")
    }

    private static func escapeChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let service = mac.service!, launcher = QuickLauncherService.shared
        let field = Field(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let places: [(name: String, isField: Bool, open: () -> Void, left: () -> Bool)] = [
            ("the gallery search", true, { service.open(.controls); service.toggleSections() },
             { !service.showingSections && service.expanded }),
            ("a Tools utility", true, { service.open(.tools); launcher.isEditing = true },
             { !launcher.isEditing && service.expanded }),
            ("the app panel", true, { service.openAppPanel() }, { !service.showingAppPanel }),
            ("the Scratchpad editor", false, { service.open(.scratchpad) }, { !service.expanded }),
        ]
        for place in places {
            service.collapse()
            place.open()
            field.isFieldEditor = place.isField
            mac.panel.contentView?.addSubview(field)
            mac.panel.makeFirstResponder(field)
            field.composing = true
            suite.expect(mac.press(code: 53) && !place.left(), "a composing input method keeps Esc in \(place.name)")
            field.composing = false
            suite.expect(!mac.press(code: 53) && place.left(),
                         "Esc reaches the island from \(place.name) once composition ends")
        }
        launcher.isEditing = false
        field.removeFromSuperview()
        service.collapse()
        _ = service.presentCommandBar()
        suite.expect(mac.press(code: 53) && mac.press("k", code: 40, .command)
                         && service.showingCommandBar && !service.showingSections,
                     "the island hands Escape and its shortcuts to the Command Bar open inside it")
        service.collapse()
        service.open(.controls)
        suite.expect(!mac.press(code: 53) && !service.expanded,
                     "without the bar, Escape steps back through the island again")
    }

    private static func barChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let service = mac.service!
        suite.expect(service.presentCommandBar() === mac.panel, "the Command Bar opens in the island's window")
        let before = mac.host.targetSize
        // Measured while SwiftUI draws the rows: the field alone, then the rows.
        service.updateCommandBarHeight(50)
        service.updateCommandBarHeight(408.4)
        suite.expect(mac.host.targetSize == before,
                     "a measured height waits for the next turn, not the pass that drew the rows")
        mac.settle()
        let fitted = mac.host.targetSize, motion = mac.motion
        suite.expect(fitted != before, "the island then fits the bar at the latest height")
        service.updateCommandBarHeight(408.9)
        mac.settle()
        suite.expect(mac.host.targetSize == fitted && mac.motion === motion,
                     "a height it already fits asks for no resize")
        service.updateCommandBarHeight(320)
        mac.told = []
        service.collapse()
        let closed = mac.host.targetSize
        mac.settle()
        suite.expect(mac.host.targetSize == closed && mac.told.filter { $0 == "commandBar.stop" }.count == 1,
                     "a height measured as the bar closes goes with it")
        service.updateCommandBarHeight(400)
        mac.settle()
        _ = service.presentCommandBar()
        suite.expect(mac.host.targetSize == before, "and a bar no longer shown leaves none behind")
        service.updateCommandBarHeight(320)
        service.collapse()
        _ = service.presentCommandBar()
        mac.settle()
        suite.expect(mac.host.targetSize == before, "nor does one closed and opened again at once")
    }

    private static func toolChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let service = mac.service!, launcher = QuickLauncherService.shared
        service.open(.tools)
        let drawn = service.expandedGeometry.toolFlow(count: launcher.visibleItems.count)
        /// Where two presses of the down arrow lead from a fresh page.
        func twoDown(_ press: () -> Void) -> Int? {
            service.open(.tools)
            defer { service.collapse() }
            press()
            press()
            return launcher.selectedIndex
        }
        let expected = twoDown { _ = launcher.handlePanelKey(NotchDesktop.key(125, in: mac.panel), flow: drawn) }
        suite.expect(expected != nil && twoDown { mac.press(code: 125) } == expected,
                     "the Tools arrows follow the rail the page draws")
    }

    /// What only the pages' own source says.
    private static func sourceChecks(_ suite: TestSuite) {
        func holds(_ path: String, _ parts: [String]) -> Bool {
            let source = ((try? String(contentsOfFile: "Sources/Bento/" + path, encoding: .utf8)) ?? "")
                .filter { !$0.isWhitespace }
            return parts.allSatisfy(source.contains)
        }
        suite.expect(holds("UI/Notch/NotchView.swift", [
            ".accessibilityAction(named:service.pinned?text.unpin:text.pin){service.pinned.toggle()}",
            ".accessibilityAction(named:l10n.s.menuSettings){service.openSettings()}",
            ".accessibilityAction(named:text.collapse){service.collapse()}"]),
                     "the open island names Keep open, Settings and Collapse as accessibility actions")
        // Swapping the gallery for its empty state took the search field's text (#4244).
        suite.expect(holds("UI/Notch/NotchSectionsView.swift",
                           ["gallery.accessibilityHidden(sections.isEmpty).overlay{ifsections.isEmpty{NotchEmptyView("]),
                     "Explore keeps its gallery mounted under No results, so typing a search keeps the query")
        suite.expect(holds("Services/Notch/NotchPort.swift",
                           ["varmenuBarOwner={NSWorkspace.shared.menuBarOwningApplication?"]),
                     "the camera strip follows the app whose menus are showing, not the one in front")
        suite.expect(holds("Services/QuickTools/ScreenshotQuickPreviewController.swift",
                           ["dismiss:{[weakself]inself?.close()},"]),
                     "a click elsewhere closes the screenshot preview")
    }
}
