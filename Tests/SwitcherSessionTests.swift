// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox
@testable import Bento

/// What an open switcher does with the pointer, keys and closing windows.
enum SwitcherSessionTests {
    private typealias Step = (SwitcherRig) -> Void

    static func run(_ suite: TestSuite) {
        hoverChecks(suite)
        middleClickChecks(suite)
        edgeScrollChecks(suite)
        visitChecks(suite)
        closeChecks(suite)
        staleCloseChecks(suite)
        staleCheckChecks(suite)
        quitChecks(suite)
        searchChecks(suite)
        renameChecks(suite)
        unannouncedTitleChecks(suite)
        endingChecks(suite)
        announcedWindowChecks(suite)
        emptyListChecks(suite)
        otherDesktopChecks(suite)
        recordingChecks(suite)
        ownWindowChecks(suite)
        tapChecks(suite)
        carbonPressChecks(suite)
        takeoverChecks(suite)
        arrowChecks(suite)
        typingAfterFlickChecks(suite)
        panelSizeChecks(suite)
        confirmationChecks(suite)
        guardChecks(suite)
        inventoryChecks(suite)
    }

    /// Editor (10) has windows 1 and 2, Browser (20) has 3 and 4, Mail (30) has 5. Window 1 is in front.
    private static func rig(_ settings: [String: Any] = [:], _ arrange: (SwitcherDesktop) -> Void = { _ in },
                            _ body: Step) {
        SwitcherRig.use({ desktop in
            desktop.addApp(10, "Editor", windows: [1, 2])
            desktop.addApp(20, "Browser", windows: [3, 4])
            desktop.addApp(30, "Mail", windows: [5])
            desktop.frontmost = 10
            desktop.apps[10]?.focused = 1
            desktop.defaults.set(false, forKey: DefaultsKey.switcherSimpleMode)
            settings.forEach { desktop.defaults.set($1, forKey: $0) }
            arrange(desktop)
        }) { rig in
            rig.observe(1)
            rig.desktop.clearLog()
            body(rig)
        }
    }

    /// Opens the main shortcut's list and waits until its panel is up.
    private static func show(_ rig: SwitcherRig) {
        rig.open(.switcherDefault)
        rig.desktop.advance(by: 1)
    }

    private static func ids(_ rig: SwitcherRig) -> [CGWindowID] { rig.switcher.windows.compactMap(\.windowID) }
    private static func middleClick(_ rig: SwitcherRig) -> [Bool] {
        [rig.click(.otherMouseDown, .center), rig.click(.otherMouseUp, .center)]
    }

    // MARK: - Pointer

    private static func hoverChecks(_ suite: TestSuite) {
        for ignores in [false, true] {
            rig([DefaultsKey.switcherIgnoreHoverSelection: ignores]) { rig in
                let name = "hover \(ignores ? "ignored" : "on")"
                show(rig)
                suite.expect(rig.panel.isVisible && rig.selected == 2 && ids(rig) == [1, 2, 3, 4, 5],
                             "\(name): the panel opens on the previous window")
                rig.switcher.hoverSelect(index: 3)
                suite.expect(rig.selected == 2, "\(name): a resting pointer under the opening panel selects nothing")
                rig.desktop.pointer.x += 4
                rig.switcher.hoverSelect(index: 3)
                suite.expect(rig.selected == 2, "\(name): nor does one that moved four points")
                rig.desktop.pointer.x += 1
                rig.switcher.hoverSelect(index: 3)
                suite.expect(rig.selected == (ignores ? 2 : 4), "\(name): a moved pointer selects only when hover may")
                rig.switcher.hoverSelect(index: 99)
                rig.switcher.hoverSelect(index: -1)
                suite.expect(rig.selected == (ignores ? 2 : 4), "\(name): a card that is gone cannot be selected")
                rig.desktop.defaults.set(!ignores, forKey: DefaultsKey.switcherIgnoreHoverSelection)
                rig.switcher.hoverSelect(index: 2)
                suite.expect(rig.selected == (ignores ? 3 : 4), "\(name): changing the setting works in the open panel")
                rig.key(kVK_RightArrow)
                suite.expect(rig.selected == (ignores ? 4 : 5), "\(name): the arrows move on from the selection")
                rig.switcher.select(index: 0)
                suite.expect(rig.selected == 1, "\(name): a click selects its card whatever the setting")
                rig.switcher.select(index: 2)
                rig.switcher.commitSession()
                rig.desktop.settle()
                suite.expect(rig.fronted.last == 3 && rig.listed.isEmpty && !rig.panel.isVisible,
                             "\(name): and opens it")
                rig.switcher.hoverSelect(index: 1)
                rig.switcher.select(index: 1)
                suite.expect(rig.switcher.selectedIndex == 0, "\(name): a closed panel ignores the pointer")
            }
        }
        rig { rig in
            show(rig)
            rig.desktop.pointer.x += 50
            let scroll = CGEvent(scrollWheelEvent2Source: .untouched, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0,
                                 wheel3: 0)!
            suite.expect(rig.switcher.route(.scrollWheel, scroll) == nil && rig.selected != 2,
                         "the wheel moves the selection")
            let scrolled = rig.selected
            rig.switcher.hoverSelect(index: 4)
            suite.expect(rig.selected == scrolled, "a card that scrolls under a resting pointer is not selected")
        }
    }

    private static func middleClickChecks(_ suite: TestSuite) {
        let cases: [(name: String, before: Step, kept: [Bool], closes: Bool, stays: Bool)] = [
            ("on a card", { $0.switcher.hoverSelect(index: 3) }, [true, true], true, true),
            ("after leaving another card", { rig in
                rig.switcher.hoverSelect(index: 3)
                rig.switcher.hoverSelectEnded(index: 1)
            }, [true, true], true, true),
            ("on the panel's edge", { rig in
                rig.switcher.hoverSelect(index: 3)
                rig.switcher.hoverSelectEnded(index: 3)
            }, [false, false], false, true),
            ("beside the panel", { rig in
                rig.switcher.hoverSelect(index: 3)
                rig.panel.isUnderPointer = false
            }, [false, false], false, false),
            ("after the row scrolled away", { rig in
                rig.switcher.hoverSelect(index: 3)
                _ = rig.switcher.route(.scrollWheel, CGEvent(scrollWheelEvent2Source: .untouched, units: .line,
                                                             wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0)!)
            }, [false, false], false, true),
        ]
        for (name, before, kept, closes, stays) in cases {
            rig([DefaultsKey.switcherIgnoreHoverSelection: true]) { rig in
                show(rig)
                before(rig)
                suite.expect(middleClick(rig) == kept,
                             "a middle click \(name) \(kept[0] ? "is" : "is not") the switcher's")
                suite.expect(rig.desktop.log.contains("AXPress button 4") == closes,
                             "a middle click \(name) \(closes ? "closes" : "leaves") the window")
                suite.expect(!rig.listed.isEmpty == stays,
                             "a middle click \(name) \(stays ? "keeps" : "ends") the session")
                suite.expect(!rig.click(.otherMouseUp, .center), "a later release belongs to the app: \(name)")
            }
        }
        for (under, listed) in [(true, true), (false, false)] {
            rig { rig in
                show(rig)
                rig.panel.isUnderPointer = under
                suite.expect(!rig.click() && !rig.listed.isEmpty == listed && rig.panel.isVisible == listed,
                             "a click \(under ? "inside" : "outside") the panel passes on, and ends only an outside "
                                 + "one")
            }
        }
        rig { rig in
            rig.open(.switcherDefault)
            rig.panel.isUnderPointer = false
            rig.click()
            suite.expect(!rig.listed.isEmpty, "no click is outside a panel that is not up yet")
        }
    }

    private static func edgeScrollChecks(_ suite: TestSuite) {
        let many: (SwitcherDesktop) -> Void = { desktop in
            for pid in 100..<pid_t(200) { desktop.addApp(pid, "App\(pid)", windows: [CGWindowID(pid)]) }
        }
        let settings: [String: Any] = [DefaultsKey.switcherIconRowMode: true,
                                       DefaultsKey.switcherIgnoreHoverSelection: true,
                                       DefaultsKey.switcherMergeTabs: true]
        /// Rests the pointer on the last visible icon and reports the entry it is.
        func rest(_ rig: SwitcherRig) -> Int {
            let icon = rig.switcher.iconRowPager.first + rig.switcher.iconRowLayout.visibleIconCount - 1
            let pids = rig.switcher.windows.map(\.pid)
            let index = pids.indices.filter { pids.firstIndex(of: pids[$0]) == $0 }[icon]
            rig.switcher.hoverSelectIconRow(index: index)
            return index
        }
        rig(settings, many) { rig in
            show(rig)
            _ = rest(rig)
            rig.desktop.advance(by: 1)
            suite.expect(rig.switcher.iconRowPager.first == 0, "a resting pointer does not scroll the icon row")
            rig.desktop.pointer.x += 10
            let edge = rest(rig), selected = rig.selected
            rig.desktop.advance(by: SwitcherIconPager.hoverInterval - 0.01)
            suite.expect(rig.switcher.iconRowPager.first == 0 && rig.selected == selected,
                         "the edge waits before it scrolls")
            rig.switcher.hoverSelectIconRow(index: edge)
            rig.desktop.advance(by: 0.02)
            suite.expect(rig.switcher.iconRowPager.first == 1 && rig.selected != selected,
                         "the edge reveals and selects one more icon, however often the pointer reports it")
            rig.switcher.hoverSelectIconRowEnded(index: edge)
            rig.desktop.advance(by: SwitcherIconPager.repeatInterval)
            suite.expect(rig.switcher.iconRowPager.first == 2,
                         "leaving the icon that moved away keeps the row scrolling")
            rig.switcher.hoverSelectIconRowEnded(index: rig.switcher.selectedIndex)
            rig.desktop.advance(by: 2)
            suite.expect(rig.switcher.iconRowPager.first == 2, "leaving the edge stops it")
        }
        for (name, stop) in [("an arrow key", { $0.key(kVK_RightArrow) }), ("an inner icon", { rig in
            rig.switcher.hoverSelectIconRow(index: rig.switcher.windows.firstIndex { $0.pid == 30 }!)
        }), ("Escape", { $0.escape() })] as [(String, Step)] {
            rig(settings, many) { rig in
                show(rig)
                rig.desktop.pointer.x += 10
                _ = rest(rig)
                stop(rig)
                rig.desktop.advance(by: 2)
                suite.expect(rig.switcher.iconRowPager.first == 0, "\(name) cancels edge scrolling")
            }
        }
        rig(settings) { rig in
            show(rig)
            rig.desktop.pointer.x += 10
            let selected = rig.selected
            _ = rest(rig)
            rig.desktop.advance(by: 2)
            suite.expect(rig.selected == selected, "the last icon of a row that fits is an ordinary icon")
        }
    }

    // MARK: - Keys

    private static func visitChecks(_ suite: TestSuite) {
        let layouts: [(String, [String: Any])] = [
            ("grid", [:]), ("icon row", [DefaultsKey.switcherIconRowMode: true]),
            ("simple", [DefaultsKey.switcherSimpleMode: true]),
            ("grouped simple", [DefaultsKey.switcherSimpleMode: true, DefaultsKey.switcherMergeTabs: true]),
        ]
        for (name, settings) in layouts {
            rig(settings) { rig in
                rig.open(.switcherAllWindowsDefault)
                var visited = [rig.selected]
                for _ in 0..<4 {
                    rig.press(.switcherAllWindowsDefault)
                    visited.append(rig.selected)
                }
                suite.expect(visited == [2, 3, 4, 5, 1], "\(name): All Windows visits every window once, then wraps")
                rig.press(.switcherAllWindowsDefault, reversed: true)
                suite.expect(rig.selected == 5, "\(name): and wraps backward")
                rig.press(.switcherAllWindowsDefault, isRepeat: true)
                suite.expect(rig.selected == 5, "\(name): a held key stops at the end")
                rig.switcher.select(index: 0)
                rig.press(.switcherAllWindowsDefault, reversed: true, isRepeat: true)
                suite.expect(rig.selected == 1, "\(name): and at the start")
                rig.press(.switcherDefault)
                suite.expect(rig.selected == 2, "\(name): the main shortcut steps through the same list")
            }
        }
        // The icon row and the grouped simple row step by app, and the window shortcut inside it.
        for (name, settings, apps) in [("grid", [:], [2, 3, 4, 5, 1]),
                                       ("icon row", [DefaultsKey.switcherIconRowMode: true], [3, 5, 1, 3, 5]),
                                       ("simple", [DefaultsKey.switcherSimpleMode: true], [2, 3, 4, 5, 1])]
            as [(String, [String: Any], [CGWindowID])] {
            rig(settings) { rig in
                rig.open(.switcherDefault)
                var visited = [rig.selected ?? 0]
                for _ in 0..<4 {
                    rig.press(.switcherDefault)
                    visited.append(rig.selected ?? 0)
                }
                suite.expect(visited == apps, "\(name): the main shortcut steps \(apps), got \(visited)")
                rig.switcher.select(index: 2)
                rig.press(.switcherWindowDefault)
                suite.expect(rig.selected == 4, "\(name): the window shortcut steps inside the selected app")
                rig.press(.switcherWindowDefault)
                suite.expect(rig.selected == 3, "\(name): and stays inside it")
            }
        }
        rig { rig in
            show(rig)
            suite.expect(rig.key(kVK_LeftArrow) && rig.selected == 1 && rig.key(kVK_LeftArrow) && rig.selected == 5
                            && rig.key(kVK_RightArrow) && rig.selected == 1, "the arrows wrap")
            suite.expect(rig.key(kVK_F5) && rig.selected == 1, "a stray key is swallowed")
            rig.key(kVK_Return)
            suite.expect(rig.listed.isEmpty, "Return opens the selection")
        }
    }

    private static func searchChecks(_ suite: TestSuite) {
        rig([DefaultsKey.switcherSearchPinEnabled: true]) { rig in
            show(rig)
            rig.key(kVK_ANSI_B, "b")
            suite.expect(rig.switcher.searchQuery == "b" && ids(rig) == [3, 4], "typing narrows the list")
            rig.press(.switcherWindowDefault)
            rig.key(kVK_ANSI_W, "w")
            suite.expect(rig.desktop.log.isEmpty && rig.switcher.searchQuery.hasSuffix("w"),
                         "a letter inside a search is text, not a command")
            while !rig.switcher.searchQuery.isEmpty { rig.key(kVK_Delete) }
            suite.expect(ids(rig) == [1, 2, 3, 4, 5], "deleting the search brings every window back")
            rig.key(kVK_Delete)
            for _ in 0..<70 { rig.key(kVK_ANSI_B, "b") }
            suite.expect(rig.switcher.searchQuery.count == 64 && rig.selected == nil, "a search stops at 64 letters")
            rig.release()
            suite.expect(rig.listed.isEmpty && rig.fronted.isEmpty, "letting go without a match switches nowhere")
            show(rig)
            suite.expect(rig.switcher.searchQuery.isEmpty, "the next session starts without the old search")
            rig.key(kVK_ANSI_S, "s")
            rig.release()
            suite.expect(rig.switcher.isSearchPinned && rig.switcher.searchTopInset > 0 && !rig.listed.isEmpty,
                         "a pinned search keeps the panel when the modifier is released")
            rig.key(kVK_ANSI_M, "m", flags: [])
            rig.key(kVK_ANSI_A, "ai", flags: [])
            suite.expect(ids(rig) == [5], "a pinned search takes plain typing")
            rig.key(kVK_Return, flags: [])
            rig.desktop.settle()
            suite.expect(rig.fronted == [5] && !rig.switcher.isSearchPinned, "Return opens what it found")
        }
        rig { rig in
            show(rig)
            rig.switcher.select(index: 3)
            rig.key(kVK_ANSI_B, "b")
            suite.expect(rig.selected == 4, "the selection stays on its window while the list narrows")
        }
    }

    private static func renameChecks(_ suite: TestSuite) {
        func rename(_ rig: SwitcherRig, _ id: CGWindowID, _ title: String) {
            rig.desktop[id].title = title
            rig.inventory.receive(.changed(id))
            rig.desktop.advance(by: 1)
        }
        rig { rig in
            show(rig)
            rename(rig, 4, "Invoice")
            suite.expect(rig.switcher.windows.first { $0.windowID == 4 }?.title == "Invoice" && rig.selected == 2
                            && ids(rig) == [1, 2, 3, 4, 5], "a new title shows in the open panel, in place")
            "inv".forEach { rig.key(kVK_ANSI_X, String($0)) }
            suite.expect(ids(rig) == [4], "and the search finds it")
            rig.desktop.pointer.x += 20
            rename(rig, 5, "Inventory")
            suite.expect(ids(rig) == [4, 5], "a title can join the search while it is open")
            rig.switcher.hoverSelect(index: 1)
            suite.expect(rig.selected == 4, "a result that appears under a resting pointer is not selected")
            rig.escape()
            rename(rig, 4, "Later")
            suite.expect(rig.listed.isEmpty, "a title that changes later opens nothing")
        }
    }

    /// A title only the window server knows is reread when the list opens, without any announcement.
    private static func unannouncedTitleChecks(_ suite: TestSuite) {
        for (name, answer) in [("its app never described", AXError.cannotComplete), ("nobody watched yet", .success)] {
            rig([:], { $0.apps[30]?.error = answer }) { rig in
                rig.desktop[5].title = "Budget"
                rig.desktop.heldLanes = [.inventory]
                rig.open(.switcherDefault)
                "budget".forEach { rig.key(kVK_ANSI_X, String($0)) }
                let before = ids(rig)
                rig.desktop.heldLanes = []
                rig.desktop.advance(by: 1)
                suite.expect(before.isEmpty && ids(rig) == [5] && rig.selected == 5,
                             "a new title of a window \(name) joins the open search and is selected: \(before), "
                                 + "\(ids(rig))")
            }
        }
    }

    // MARK: - Closing and quitting

    private static func press(_ id: CGWindowID) -> String { "AXPress button \(id)" }
    /// Makes the app close a window as soon as its button is pressed.
    private static func obey(_ desktop: SwitcherDesktop) {
        desktop.onChange = { [unowned desktop] line in desktop.windows.removeAll { line == press($0.id) } }
    }
    private static func w(_ rig: SwitcherRig, isRepeat: Bool = false) { rig.key(kVK_ANSI_W, "w", isRepeat: isRepeat) }
    private static func q(_ rig: SwitcherRig, isRepeat: Bool = false) { rig.key(kVK_ANSI_Q, "q", isRepeat: isRepeat) }

    private static func closeChecks(_ suite: TestSuite) {
        /// What is listed, selected and brought forward once everything ran.
        typealias End = (listed: [CGWindowID], selected: CGWindowID?, fronted: [CGWindowID])
        let cases: [(name: String, obeys: Bool, steps: Step, end: End)] = [
            ("the selected window", true, { w($0) }, ([1, 3, 4, 5], 3, [])),
            ("the last window in the list", true, { rig in
                rig.switcher.select(index: 4)
                w(rig)
            }, ([1, 2, 3, 4], 4, [])),
            ("another window", true, { $0.switcher.closeWindow($0.switcher.windows[0]) }, ([2, 3, 4, 5], 2, [])),
            ("the selected window, then letting go", true, { w($0); $0.release() }, ([], nil, [3])),
            ("a window that stays", false, { w($0) }, ([1, 2, 3, 4, 5], 2, [])),
            ("a window that stays, then letting go", false, { w($0); $0.release() }, ([], nil, [2])),
            ("two windows, then letting go", true, { rig in
                w(rig)
                rig.key(kVK_RightArrow)
                w(rig)
                rig.release()
            }, ([], nil, [4])),
            ("a held W", true, { w($0, isRepeat: true) }, ([1, 2, 3, 4, 5], 2, [])),
        ]
        for (name, obeys, steps, end) in cases {
            rig([:], { if obeys { obey($0) } }) { rig in
                show(rig)
                steps(rig)
                rig.desktop.advance(by: 3)
                suite.expect(ids(rig) == end.listed && rig.selected == end.selected && rig.fronted == end.fronted,
                             "closing \(name): listed \(ids(rig)), selected \(rig.selected ?? 0), fronted "
                                 + "\(rig.fronted)")
            }
        }
        rig { rig in
            show(rig)
            w(rig)
            w(rig)
            suite.expect(rig.desktop.log == ["closing 10", press(2)], "a window that is closing is not asked again")
            rig.release()
            rig.desktop.advance(by: 0.5)
            suite.expect(!rig.listed.isEmpty, "letting go waits for the closing window")
            rig.desktop.windows.removeAll { $0.id == 2 }
            rig.desktop.advance(by: 0.4)
            suite.expect(rig.fronted == [3], "a window that closes late is found by a retry")
        }
        rig { rig in
            show(rig)
            w(rig)
            rig.desktop.advance(by: 2)
            w(rig)
            suite.expect(rig.desktop.log.filter { $0 == press(2) }.count == 2,
                         "a window that stayed can be asked again")
        }
        rig([:], obey) { rig in
            show(rig)
            for _ in 0..<5 {
                w(rig)
                rig.desktop.advance(by: 1)
            }
            suite.expect(rig.listed.isEmpty && !rig.panel.isVisible && !rig.ownsKeyboard,
                         "closing the last window ends the session")
        }
    }

    /// Nothing an earlier session was waiting for may touch the next one.
    private static func staleCloseChecks(_ suite: TestSuite) {
        for (name, act) in [("close", { w($0) }), ("quit", { q($0) })] as [(String, Step)] {
            rig { rig in
                show(rig)
                act(rig)
                rig.escape()
                rig.open(.switcherDefault)
                act(rig)
                rig.release()
                rig.desktop.apps[10] = nil
                rig.desktop.windows.removeAll { $0.id == 2 }
                rig.desktop.advance(by: 0.15)
                suite.expect(!rig.listed.isEmpty, "an old \(name) does not answer for the new one")
                rig.desktop.advance(by: 3)
                suite.expect(rig.fronted.count == 1, "the new \(name) still finishes its own session")
            }
        }
    }

    /// The same for the looks an old close takes at its app, the first and the retry.
    private static func staleCheckChecks(_ suite: TestSuite) {
        for (name, wait) in [("first look", 0.1), ("retry", 0.45)] {
            rig { rig in
                show(rig)
                w(rig)
                rig.desktop.advance(by: wait)
                rig.escape()
                rig.open(.switcherDefault)
                w(rig)
                rig.release()
                rig.desktop.windows.removeAll { $0.id == 2 }
                rig.desktop.clearLog()
                rig.desktop.advance(by: 0.12)
                suite.expect(rig.frontAppReads == 0 && ids(rig) == [1, 2, 3, 4, 5] && rig.fronted.isEmpty,
                             "the \(name) of an old close neither asks the app nor changes the next session: "
                                 + "\(rig.frontAppReads), \(ids(rig)), \(rig.fronted)")
                rig.desktop.advance(by: 0.1)
                suite.expect(rig.fronted == [3], "after the old \(name) the new close finishes: \(rig.fronted)")
            }
        }
    }

    private static func quitChecks(_ suite: TestSuite) {
        let cases: [(name: String, change: (SwitcherDesktop) -> Void, steps: Step, log: [String], listed: [CGWindowID])]
            = [
            ("an app that quits", { desktop in
                desktop.refuses = { [unowned desktop] in
                    if $0 == "quit 10" { desktop.apps[10] = nil }
                    return false
                }
            }, { q($0) }, ["quit 10"], [3, 4, 5]),
            ("an app that stays", { _ in }, { q($0); q($0) }, ["quit 10"], [1, 2, 3, 4, 5]),
            ("an app that refuses", { $0.refuses = { $0 == "quit 10" } }, { q($0); q($0) }, ["quit 10", "quit 10"],
             [1, 2, 3, 4, 5]),
            ("a held Q", { _ in }, { q($0, isRepeat: true) }, [], [1, 2, 3, 4, 5]),
            ("the Finder", { $0.apps[10]?.bundleID = Defaults.finderBundleIdentifier }, { q($0) }, [], [1, 2, 3, 4, 5]),
        ]
        for (name, change, steps, log, listed) in cases {
            rig([:], change) { rig in
                show(rig)
                steps(rig)
                rig.desktop.advance(by: 2)
                suite.expect(rig.desktop.log == log && ids(rig) == listed,
                             "quitting \(name): \(rig.desktop.log), listed \(ids(rig))")
                q(rig)
                suite.expect(rig.desktop.log.count == log.count + (name == "the Finder" ? 0 : 1),
                             "quitting \(name) leaves Q working afterwards")
            }
        }
        rig { rig in
            show(rig)
            q(rig)
            rig.release()
            suite.expect(!rig.listed.isEmpty, "letting go waits for the app that is quitting")
            rig.switcher.appTerminated(10)
            rig.desktop.settle()
            suite.expect(rig.fronted == [3], "an app that quits hands the selection to the next one")
        }
        rig { rig in
            show(rig)
            w(rig)
            q(rig)
            rig.release()
            rig.desktop.advance(by: 0.89)
            suite.expect(!rig.listed.isEmpty, "a window that stays open does not end the wait for its app")
            rig.desktop.advance(by: 0.1)
            suite.expect(rig.fronted == [2], "an app that stays open gets the selection back")
        }
    }

    // MARK: - Ending

    private static func endingChecks(_ suite: TestSuite) {
        rig { rig in
            show(rig)
            rig.desktop.windows.removeAll { $0.id == 2 }
            rig.inventory.receive(.destroyed(2))
            rig.desktop.settle()
            suite.expect(ids(rig) == [1, 2, 3, 4, 5] && rig.selected == 2,
                         "the list holds still while the shortcut is held")
            rig.release()
            rig.desktop.settle()
            suite.expect(rig.fronted == [3], "a window that vanished meanwhile gives way to the next one")
        }
        rig { rig in
            show(rig)
            rig.desktop.isTrusted = false
            suite.expect(!rig.key(kVK_RightArrow) && rig.listed.isEmpty && !rig.panel.isVisible,
                         "losing Accessibility ends the session and passes the key on")
        }
        rig { rig in
            rig.open(.switcherDefault)
            suite.expect(!rig.panel.isVisible, "the panel waits for its delay")
            rig.escape()
            rig.desktop.advance(by: 1)
            suite.expect(!rig.panel.isVisible && !rig.ownsKeyboard && rig.fronted.isEmpty,
                         "Escape before the delay shows no panel and switches nowhere")
        }
        // Shift held after opening steps back once, and the Tab in the same chord does not step again (issue #784).
        rig { rig in
            show(rig)
            rig.switcher.select(index: 3)
            suite.expect(rig.hold([.maskCommand, .maskShift]) && rig.selected == 3, "Shift alone steps back")
            rig.press(.switcherDefault, reversed: true)
            suite.expect(rig.selected == 3, "Tab in the same chord does not step again")
            rig.press(.switcherDefault, reversed: true)
            suite.expect(rig.selected == 2, "a second Tab does")
            suite.expect(!rig.hold([.maskCommand, .maskShift]) && rig.selected == 2, "holding Shift steps once")
            rig.hold(.maskCommand)
            rig.hold([.maskCommand, .maskShift])
            rig.desktop.advance(by: 0.4)
            rig.press(.switcherDefault, reversed: true)
            suite.expect(rig.selected == 5, "a Tab long after Shift is a step of its own")
        }
    }

    // MARK: - Windows the list does not know yet

    /// The front app opened window 6 and gave it the keyboard moments before the shortcut.
    private static func announcedWindowChecks(_ suite: TestSuite) {
        let announce: Step = { rig in
            rig.openWindow(6)
            rig.inventory.receive(.changed(6))
        }
        let cases: [(name: String, before: Step, during: Step, fronted: [CGWindowID], fromGroups: [CGWindowID])] = [
            ("a new window in front", announce, { _ in }, [1, 6], [3, 6]),
            ("a new window only its focus gave away", { rig in
                rig.openWindow(6)
                rig.observe(6)
            }, { _ in }, [1, 6], [3, 6]),
            ("a new window the window server saw take focus", { rig in
                rig.openWindow(6)
                rig.inventory.receive(.focused(6))
            }, { _ in }, [1, 6], [3, 6]),
            ("a panel that is no window to switch to", { rig in
                rig.openWindow(6) { $0.subrole = kAXFloatingWindowSubrole }
                rig.inventory.receive(.changed(6))
            }, { _ in }, [2, 1], [3, 1]),
            ("a new window that closes again", announce, { rig in
                rig.desktop.windows.removeAll { $0.id == 6 }
                rig.desktop.apps[10]?.focused = 1
                rig.inventory.receive(.destroyed(6))
            }, [2, 1], [3, 1]),
            ("another app's new window", { rig in
                rig.openWindow(6, owner: 20, behind: true)
                rig.inventory.receive(.changed(6))
            }, { _ in }, [2, 1], [3, 1]),
        ]
        let layouts: [(String, GlobalShortcut, [String: Any])] = [
            ("grid", .switcherDefault, [:]), ("All Windows", .switcherAllWindowsDefault, [:]),
            ("icon row", .switcherDefault, [DefaultsKey.switcherIconRowMode: true]),
        ]
        for (layout, shortcut, settings) in layouts {
            for (name, before, during, fronted, fromGroups) in cases {
                rig(settings) { rig in
                    before(rig)
                    rig.press(shortcut)
                    rig.release()
                    during(rig)
                    rig.desktop.advance(by: 2)
                    rig.flick(shortcut)
                    rig.desktop.advance(by: 2)
                    let expected = layout == "icon row" ? fromGroups : fronted
                    suite.expect(rig.fronted == expected && !rig.ownsKeyboard,
                                 "\(layout): \(name) leads there and back over \(expected), got \(rig.fronted)")
                }
            }
        }
        for (layout, shortcut, _) in layouts.prefix(2) {
            rig { rig in
                announce(rig)
                rig.open(shortcut)
                suite.expect(ids(rig).contains(6),
                             "\(layout): a press does not sit out the delay that groups background scans")
            }
        }
        SwitcherRig.use({ desktop in
            desktop.addApp(10, "Editor", windows: [1])
            desktop.addApp(20, "Browser", windows: [3])
            desktop.frontmost = 10
        }) { rig in
            rig.desktop.heldLanes = [.discovery]
            rig.openWindow(6)
            rig.inventory.receive(.focused(6))
            func source(_ pid: pid_t, _ id: CGWindowID) -> CGWindowID? {
                rig.inventory.remembered.items.first { $0.windowID == id }.flatMap {
                    rig.inventory.groupedSource(frontmostPID: pid, representative: $0)?.observedWindowID
                }
            }
            suite.expect(source(10, 1) == 6 && source(20, 3) == nil,
                         "a new window that took focus is where its own app is left from, and no other")
            rig.observe(1)
            suite.expect(source(10, 1) == nil, "until the app is seen in another of its windows")
        }
        rig([DefaultsKey.switcherIconRowMode: true]) { rig in
            rig.openWindow(6)
            rig.inventory.receive(.focused(6))
            rig.desktop.heldLanes = [.discovery]
            rig.flick(.switcherDefault)
            suite.expect(rig.fronted == [3], "an app switch does not wait for the front app's new window")
            rig.desktop.heldLanes = []
            rig.desktop.advance(by: 1)
            rig.flick(.switcherDefault)
            suite.expect(rig.fronted == [3, 6], "but the way back leads to that window: \(rig.fronted)")
        }
        for (layout, shortcut, _) in layouts.prefix(2) {
            rig { rig in
                announce(rig)
                rig.press(shortcut)
                rig.desktop.heldLanes = [.discovery]
                rig.desktop.settle()
                suite.expect(rig.ownsKeyboard && rig.listed.isEmpty, "\(layout): the shortcut waits for the new window")
                rig.escape()
                rig.desktop.heldLanes = []
                rig.desktop.advance(by: 2)
                suite.expect(!rig.ownsKeyboard && rig.listed.isEmpty && rig.fronted.isEmpty && ids(rig).isEmpty,
                             "\(layout): Escape ends the wait, and the window's arrival does not reopen it")
            }
            rig { rig in
                announce(rig)
                rig.press(shortcut)
                rig.release()
                rig.desktop.heldLanes = [.frontApp]
                rig.desktop.advance(by: 1)
                rig.desktop.frontmost = 30
                rig.desktop.heldLanes = []
                rig.desktop.advance(by: 1)
                suite.expect(rig.fronted.isEmpty && !rig.ownsKeyboard,
                             "\(layout): a switch by other means during the wait drops the shortcut")
            }
            // The app has named the new window as its focus, but main has not heard the answer yet.
            for (name, change) in [("a newer focus", { $0.observe(1) }), ("a window that closed", { rig in
                rig.desktop.windows.removeAll { $0.id == 6 }
                rig.inventory.receive(.destroyed(6))
            })] as [(String, Step)] {
                for letsGo in [false, true] {
                    rig { rig in
                        announce(rig)
                        rig.press(shortcut)
                        if letsGo { rig.release() }
                        rig.desktop.heldLanes = [.frontApp]
                        rig.desktop.advance(by: 1)
                        let reads = rig.desktop.reads.count
                        rig.desktop.heldLanes = [.main]
                        rig.desktop.settle()
                        let wasAsked = rig.desktop.reads.dropFirst(reads).contains("AXFocusedWindow of app 10")
                        change(rig)
                        rig.desktop.heldLanes = []
                        rig.desktop.advance(by: 1)
                        suite.expect(wasAsked && rig.fronted.isEmpty && rig.listed.isEmpty && !rig.ownsKeyboard,
                                     "\(layout): \(name) during the wait drops the shortcut, let go \(letsGo): "
                                         + "\(rig.fronted), \(ids(rig))")
                    }
                }
            }
            rig { rig in
                let reads = rig.desktop.reads.count
                rig.press(shortcut)
                rig.desktop.heldLanes = [.discovery, .frontApp]
                rig.release()
                rig.desktop.settle()
                suite.expect(rig.fronted == [2]
                                && !rig.desktop.reads.dropFirst(reads).contains { $0.hasPrefix("AXFocusedWindow of") },
                             "\(layout): with nothing new the switch neither waits nor asks the app for its focus")
            }
        }
    }

    /// An empty list may only mean that nobody has announced the first window yet.
    private static func emptyListChecks(_ suite: TestSuite) {
        for arrives in [false, true] {
            rig([:], { $0.windows = [] }) { rig in
                rig.press(.switcherDefault)
                if arrives { rig.openWindow(6) }
                rig.desktop.advance(by: 2)
                suite.expect(rig.ownsKeyboard == arrives && ids(rig) == (arrives ? [6] : []),
                             arrives ? "a scan finds the window that opened just before the shortcut"
                                 : "a shortcut with nothing to switch to gives the keyboard back")
                rig.release()
            }
        }
    }

    /// Current-desktop mode still lists fullscreen windows elsewhere, but steps to an app's window here.
    private static func otherDesktopChecks(_ suite: TestSuite) {
        for currentOnly in [true, false] {
            rig([DefaultsKey.switcherIconRowMode: true, DefaultsKey.switcherCurrentSpaceOnly: currentOnly], { desktop in
                desktop.fullscreenSpaces = [2]
                desktop[3].isFullscreen = true
                desktop[3].spaces = [2]
                desktop[3].isOnScreen = false
            }) { rig in
                rig.tracker.recordSwitch(to: 3, pid: 20, from: 1, focusPID: nil, sourceRequest: nil)
                rig.tracker.recordSwitch(to: 1, pid: 10, from: 3, focusPID: nil, sourceRequest: nil)
                rig.inventory.receive(.changed(3))
                rig.desktop.advance(by: 1)
                // A scan of another app must not forget which windows are fullscreen.
                rig.inventory.invalidate(pid: 10)
                rig.desktop.advance(by: 1)
                rig.open(.switcherDefault)
                let browser: CGWindowID = currentOnly ? 4 : 3
                var visited = [rig.selected]
                for _ in 0..<3 {
                    rig.press(.switcherDefault)
                    visited.append(rig.selected)
                }
                suite.expect(ids(rig).contains(3) && visited == [browser, 5, 1, browser],
                             "current desktop only \(currentOnly): the icon row opens on and steps to window "
                                 + "\(browser): \(visited)")
            }
        }
    }

    private static func recordingChecks(_ suite: TestSuite) {
        rig([DefaultsKey.switcherTakeOverSystemShortcuts: true], { $0.isSecureInput = true }) { rig in
            rig.switcher.updateSecureInputHotKeys()
            suite.expect(!rig.hotKeys.live.isEmpty,
                         "hotkeys stand in for the shortcuts under secure input")
            rig.switcher.setCapturingShortcut(true)
            suite.expect(rig.hotKeys.live.isEmpty, "recording a shortcut releases the stand-ins")
            rig.switcher.updateSecureInputHotKeys()
            suite.expect(rig.hotKeys.live.isEmpty && !rig.switcher.coversSecureInput, "and keeps them away")
            rig.switcher.setCapturingShortcut(false)
            rig.switcher.updateSecureInputHotKeys()
            suite.expect(!rig.hotKeys.live.isEmpty && rig.switcher.coversSecureInput,
                         "they return once the recording ends")
        }
    }

    // MARK: - Bento's own windows

    private final class OwnWindow: NSWindow {
        var isShown = true
        var isInDock = false
        var canBeKey = true
        override var isVisible: Bool { isShown }
        override var isMiniaturized: Bool { isInDock }
        override var canBecomeKey: Bool { canBeKey }
        override var windowNumber: Int { 900 }
    }

    /// The window server does not announce that a window of our own moved to another screen.
    private static func ownWindowChecks(_ suite: TestSuite) {
        let cases: [(name: String, style: NSWindow.StyleMask, change: (OwnWindow) -> Void, isSwitchable: Bool,
                     refreshes: Bool)] = [
            ("a titled window", [.titled], { _ in }, true, true),
            ("a window in the Dock", [.titled], { ($0.isShown, $0.isInDock) = (false, true) }, true, true),
            ("a closed window", [.titled], { $0.isShown = false }, false, false),
            ("a window without a title bar", [.borderless], { _ in }, false, false),
            ("a window that never takes the keyboard", [.titled], { $0.canBeKey = false }, false, false),
            ("a floating window", [.titled], { $0.level = .floating }, true, false),
        ]
        for (name, style, change, isSwitchable, refreshes) in cases {
            rig { rig in
                let window = OwnWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: true)
                window.isReleasedWhenClosed = false
                change(window)
                suite.expect((WindowEnumerator.ownWindowID(for: window) != nil) == isSwitchable,
                             "\(name) \(isSwitchable ? "can" : "cannot") be switched to")
                let center = NotificationCenter()
                rig.inventory.observeScreens(in: center)
                rig.desktop.advance(by: 5)
                rig.desktop.clearLog()
                center.post(name: NSWindow.didChangeScreenNotification, object: window)
                suite.expect(rig.desktop.hasPendingWork == refreshes,
                             "\(name) that changes screens \(refreshes ? "is" : "is not") looked up again")
                rig.desktop.advance(by: 5)
                suite.expect(rig.frontAppReads == 0, "\(name) that changes screens asks no other app")
                center.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
                rig.desktop.advance(by: 5)
                suite.expect([10, 20, 30].allSatisfy { rig.desktop.reads.contains("AXWindows of app \($0)") },
                             "a display that comes or goes looks every window up again")
            }
        }
    }

    // MARK: - The event tap

    private static func timeOut(_ rig: SwitcherRig) {
        _ = rig.switcher.route(.tapDisabledByTimeout, CGEvent(source: nil)!)
    }

    private static func tapChecks(_ suite: TestSuite) {
        // Simple mode captures no thumbnails.
        func tapped(_ body: Step) {
            rig([DefaultsKey.switcherSimpleMode: true]) { rig in
                rig.turnOn()
                body(rig)
                rig.system.taps.forEach { $0.stop() }
            }
        }
        tapped { rig in
            rig.switcher.syncWithPreferences()
            suite.expect(rig.system.taps.count == 1 && rig.press(.switcherDefault), "a running tap is kept")
        }
        rig([DefaultsKey.switcherSimpleMode: true]) { rig in
            rig.turnOn(accepted: false)
            suite.expect(rig.system.takenOver.last == [], "a refused tap leaves macOS its shortcuts")
            rig.turnOn()
            suite.expect(rig.system.taps.count == 2, "and is asked for again")
            rig.system.taps[0].onStart(false)
            rig.switcher.syncWithPreferences()
            suite.expect(rig.system.taps.count == 2, "a late refusal does not touch its replacement")
        }
        tapped { rig in
            show(rig)
            timeOut(rig)
            timeOut(rig)
            suite.expect(!rig.ownsKeyboard && !rig.key(kVK_RightArrow) && !rig.press(.switcherDefault)
                            && !rig.switcher.scrollNavigationActive,
                         "a tap that timed out claims nothing until main has answered")
            rig.desktop.settle()
            suite.expect(rig.listed.isEmpty && !rig.panel.isVisible && rig.system.taps[0].enables == 1
                            && rig.system.taps.count == 1, "main closes the panel and turns the same tap on, once")
            rig.open(.switcherDefault)
            suite.expect(rig.selected == 2, "and the next shortcut works")
        }
        tapped { rig in
            rig.press(.switcherDefault)
            timeOut(rig)
            rig.desktop.advance(by: 1)
            suite.expect(rig.listed.isEmpty && !rig.ownsKeyboard, "a press waiting for its session is dropped")
        }
        tapped { rig in
            show(rig)
            rig.switcher.hoverSelect(index: 3)
            rig.click(.otherMouseDown, .center)
            timeOut(rig)
            rig.desktop.settle()
            suite.expect(!rig.click(.otherMouseUp, .center), "a release after the timeout belongs to the app")
        }
        tapped { rig in
            show(rig)
            rig.switcher.hoverSelect(index: 3)
            let claimed = rig.click(.otherMouseDown, .center)
            timeOut(rig)
            rig.desktop.settle()
            show(rig)
            suite.expect(claimed && !rig.listed.isEmpty && !rig.click(.otherMouseUp, .center),
                         "a new session does not swallow a release owed to the one lost in the timeout")
        }
        tapped { rig in
            rig.system.taps[0].canEnable = false
            show(rig)
            timeOut(rig)
            rig.desktop.settle()
            suite.expect(rig.system.taps.count == 2 && !rig.system.taps[0].isInstalled
                         && rig.system.takenOver.last == [],
                         "a dead tap is replaced after macOS got its shortcuts back")
            rig.system.taps[1].onStart(true)
            suite.expect(rig.press(.switcherDefault), "and the new one takes the shortcut")
        }
        tapped { rig in
            show(rig)
            rig.desktop.isTrusted = false
            timeOut(rig)
            rig.desktop.settle()
            suite.expect(rig.system.taps.count == 1 && !rig.system.taps[0].isInstalled && rig.listed.isEmpty
                            && !rig.press(.switcherDefault), "without Accessibility the tap stops and stays off")
        }
        tapped { rig in
            show(rig)
            rig.desktop.defaults.set(false, forKey: DefaultsKey.switcherEnabled)
            rig.switcher.syncWithPreferences()
            suite.expect(!rig.system.taps[0].isInstalled && rig.listed.isEmpty && !rig.panel.isVisible
                            && rig.system.takenOver.last == [] && !rig.press(.switcherDefault),
                         "turning the switcher off closes it and gives everything back")
        }
    }

    /// Under secure input Carbon hears the shortcut in place of the tap.
    private static func carbonPressChecks(_ suite: TestSuite) {
        for (name, change, opens) in [("held", { _ in }, true),
                                      ("without secure input", { $0.desktop.isSecureInput = false }, false),
                                      ("while a shortcut is recorded", { $0.switcher.setCapturingShortcut(true) },
                                       false),
                                      ("with a dead tap", { $0.system.taps[0].stop() }, false)] as [(String, Step,
                                                                                                     Bool)] {
            rig([DefaultsKey.switcherSimpleMode: true]) { rig in
                rig.turnOn()
                rig.secureInput.register(SwitcherShortcuts().secureInputHotKeys)
                rig.desktop.isSecureInput = true
                rig.desktop.held = .maskCommand
                change(rig)
                rig.secureInput.onPress?(.switcherDefault)
                rig.desktop.settle()
                suite.expect(!rig.listed.isEmpty == opens && rig.hotKeys.guardsQuit == opens,
                             "a Carbon press \(name) \(opens ? "opens the switcher and guards Q" : "does nothing")")
                rig.escape()
                rig.system.taps.forEach { $0.stop() }
            }
        }
    }

    /// macOS's own Command-Tab is off exactly while something of ours answers it.
    private static func takeoverChecks(_ suite: TestSuite) {
        let secure: Step = { rig in
            rig.desktop.isSecureInput = true
            rig.switcher.secureInputChanged(true)
        }
        let cases: [(name: String, steps: Step, native: Set<Int32>, carbon: Bool, taps: Bool)] = [
            ("a running switcher", { _ in }, [1, 2], false, true),
            ("secure input", secure, [1, 2], true, true),
            ("secure input that ended", { rig in
                secure(rig)
                rig.desktop.isSecureInput = false
                rig.switcher.secureInputChanged(false)
            }, [1, 2], false, true),
            ("secure input where Carbon refuses", { rig in
                rig.hotKeys.refuses = { _ in true }
                secure(rig)
            }, [], false, true),
            ("secure input that refused once and asks again", { rig in
                rig.hotKeys.refuses = { _ in true }
                secure(rig)
                rig.hotKeys.refuses = { _ in false }
                rig.switcher.secureInputChanged(true)
            }, [1, 2], true, true),
            ("recording under secure input", { rig in
                secure(rig)
                rig.switcher.setCapturingShortcut(true)
            }, [1, 2], false, false),
            ("secure input that starts while recording", { rig in
                rig.switcher.setCapturingShortcut(true)
                secure(rig)
            }, [1, 2], false, false),
            ("a game that owns the display", { $0.switcher.setYieldsToFullscreen(true) }, [], false, false),
            ("a game under secure input", { rig in
                secure(rig)
                rig.switcher.setYieldsToFullscreen(true)
            }, [], false, false),
            ("a game that ended", { rig in
                rig.switcher.setYieldsToFullscreen(true)
                rig.switcher.setYieldsToFullscreen(false)
            }, [1, 2], false, true),
            ("a takeover switched off", { rig in
                rig.desktop.defaults.set(false, forKey: DefaultsKey.switcherTakeOverSystemShortcuts)
                rig.switcher.syncWithPreferences()
            }, [], false, true),
        ]
        for (name, steps, native, carbon, taps) in cases {
            rig([DefaultsKey.switcherSimpleMode: true, DefaultsKey.switcherTakeOverSystemShortcuts: true]) { rig in
                rig.secureInput.unregister()
                rig.turnOn()
                show(rig)
                steps(rig)
                suite.expect(rig.system.takenOver.last == native, "\(name): macOS gives up \(native.sorted())")
                suite.expect(!rig.hotKeys.live.isEmpty == carbon && rig.switcher.coversSecureInput == carbon,
                             "\(name): Carbon \(carbon ? "stands" : "does not stand") in")
                suite.expect(!rig.listed.isEmpty == (name == "a running switcher" || name == "a takeover switched off"),
                             "\(name): the open panel \(rig.listed.isEmpty ? "closed" : "stayed")")
                rig.escape()
                suite.expect(rig.press(.switcherDefault) == taps,
                             "\(name): the tap \(taps ? "takes" : "leaves") the shortcut")
                rig.escape()
                rig.desktop.defaults.set(false, forKey: DefaultsKey.switcherEnabled)
                rig.switcher.syncWithPreferences()
                suite.expect(rig.system.takenOver.last == [] && rig.hotKeys.live.isEmpty,
                             "\(name): switching off gives all back")
            }
        }
    }

    private static func arrowChecks(_ suite: TestSuite) {
        let layouts: [(String, [String: Any], start: Int, down: CGWindowID, back: CGWindowID)] = [
            ("grid", [DefaultsKey.switcherMaxColumns: 2], 1, 4, 2),
            ("icon row", [DefaultsKey.switcherIconRowMode: true], 2, 4, 3),
            ("wrapped icon row", [DefaultsKey.switcherIconRowMode: true, DefaultsKey.switcherMaxColumns: 2], 0, 5, 1),
        ]
        for (name, settings, start, down, back) in layouts {
            rig(settings) { rig in
                show(rig)
                rig.switcher.select(index: start)
                rig.key(kVK_DownArrow)
                suite.expect(rig.selected == down, "\(name): down leads to \(down), got \(rig.selected ?? 0)")
                rig.key(kVK_UpArrow)
                suite.expect(rig.selected == back, "\(name): and up to \(back), got \(rig.selected ?? 0)")
            }
        }
    }

    /// The next key can arrive while the chosen window is still coming forward.
    private static func typingAfterFlickChecks(_ suite: TestSuite) {
        for (name, focused, target, passes) in [("focused window", 2, 10, true),
                                                ("focused window of an unnamed target", 2, 0, true),
                                                ("window whose focus nobody saw", nil, 10, false),
                                                ("app that shows another window", 1, 10, false),
                                                ("event for another app", 2, 20, false)] as [(String, CGWindowID?,
                                                                                              pid_t, Bool)] {
            rig { rig in
                var passed: Bool?
                rig.desktop.onChange = { [unowned rig] line in
                    guard line == "front 2", passed == nil else { return }
                    if let focused { rig.observe(focused) }
                    passed = !rig.key(kVK_ANSI_X, "x", flags: [], target: target)
                }
                rig.flick(.switcherDefault)
                suite.expect(passed == passes,
                             "a key typed during the switch \(passes ? "reaches" : "is kept from") the \(name)")
            }
        }
    }

    private static func panelSizeChecks(_ suite: TestSuite) {
        for (name, step) in [("a search", { $0.key(kVK_ANSI_M, "mail") }), ("a window that closed", { rig in
            w(rig)
            rig.desktop.advance(by: 1)
        }), ("an app that quit", { $0.switcher.appTerminated(20) })] as [(String, Step)] {
            rig([DefaultsKey.switcherMaxColumns: 10], obey) { rig in
                show(rig)
                let before = rig.panel.size
                step(rig)
                let after = rig.panel.size
                // A narrow screen wraps five windows but not four, so either side may be the one that shrinks.
                suite.expect(after.width * after.height < before.width * before.height, "the panel shrinks after \(name)")
            }
        }
        rig([DefaultsKey.switcherSearchPinEnabled: true]) { rig in
            show(rig)
            let before = rig.panel.size
            rig.key(kVK_ANSI_S, "s")
            suite.expect(rig.panel.size.height == before.height + rig.switcher.searchTopInset
                         && rig.switcher.searchTopInset > 0,
                         "a pinned search field gets room of its own")
        }
    }

    /// With Quit Protection on, Q and W act only on their second press.
    private static func confirmationChecks(_ suite: TestSuite) {
        let cases: [(name: String, action: SwitcherLetterAction, item: String, wait: TimeInterval, confirms: Bool)] = [
            ("the same press again", .quitApp, "a", 0.3, true), ("a press that came too late", .quitApp, "a", 0.6,
                                                                 false),
            ("another item", .quitApp, "b", 0.1, false), ("the other letter", .closeWindow, "a", 0.1, false),
        ]
        for (name, action, item, wait, confirms) in cases {
            SwitcherDesktop.use { desktop in
                var asked: [String] = []
                let confirmation = SwitcherLetterConfirmation { shortcut, bundle in
                    asked.append("\(shortcut == .quit ? "quit" : "close") \(bundle ?? "")")
                    return bundle == "free" ? nil : .init(intervalMilliseconds: 500, showsFeedback: false)
                }
                func press(_ action: SwitcherLetterAction, _ item: String, _ bundle: String = "app") -> Bool {
                    confirmation.confirms(action, itemID: item, bundleIdentifier: bundle, screen: { nil })
                }
                suite.expect(press(.quitApp, "a", "free") && !press(.quitApp, "a"),
                             "\(name): only a protected app asks twice")
                desktop.advance(by: wait)
                suite.expect(press(action, item) == confirms, "\(name) \(confirms ? "confirms" : "starts over")")
                suite.expect(asked == ["quit free", "quit app", action == .quitApp ? "quit app" : "close app"],
                             "\(name): each letter follows its own rule")
                suite.expect(press(action, item) != confirms, "\(name): one confirmation serves one press")
                confirmation.cancel()
                _ = press(.quitApp, "a")
                confirmation.cancel()
                suite.expect(!press(.quitApp, "a"), "\(name): moving the selection forgets the first press")
            }
        }
    }

    private static func guardChecks(_ suite: TestSuite) {
        rig { rig in
            let keys = rig.secureInput
            keys.register([.switcherDefault, .switcherWindowDefault])
            suite.expect(keys.guardActions(for: .switcherDefault) && rig.hotKeys.guardsQuit, "a session guards Q")
            let live = rig.hotKeys.live.count
            suite.expect(keys.guardActions(for: .switcherWindowDefault) && rig.hotKeys.live.count == live,
                         "a second shortcut with the same modifiers needs no more guards")
            keys.releaseActions()
            suite.expect(rig.hotKeys.live.count == 2 && keys.guardActions(for: .switcherDefault)
                         && rig.hotKeys.guardsQuit,
                         "the next session guards Q again")
            keys.register([.switcherDefault])
            suite.expect(rig.hotKeys.live.count == 1 && keys.shortcuts == [.switcherDefault],
                         "registering again replaces the shortcuts and their guards")
            keys.unregister()
            suite.expect(rig.hotKeys.live.isEmpty && !keys.guardActions(for: .switcherDefault),
                         "without stand-ins there is nothing to guard")
        }
    }

    // MARK: - Keeping the list current

    private static func inventoryChecks(_ suite: TestSuite) {
        /// A scan has read the desktop, but main has not taken it in yet.
        func scanned(_ rig: SwitcherRig) {
            rig.inventory.invalidate()
            rig.desktop.heldLanes = [.inventory]
            rig.desktop.advance(by: 0.2)
            rig.desktop.heldLanes = [.main]
            rig.desktop.settle()
        }
        func quit(_ rig: SwitcherRig) {
            rig.desktop.apps[20] = nil
            rig.desktop.windows.removeAll { $0.owner == 20 }
            rig.inventory.appTerminated(20)
        }
        func close(_ rig: SwitcherRig) {
            rig.desktop.windows.removeAll { $0.id == 5 }
            rig.inventory.receive(.destroyed(5))
        }
        let cases: [(name: String, change: Step, wait: TimeInterval, listed: Set<CGWindowID>)] = [
            ("an app that quit", quit, 0, [1, 2, 5]), ("a window that closed", close, 0, [1, 2, 3, 4]),
            ("an app that quit during a scan", { scanned($0); quit($0) }, 0, [1, 2, 5]),
            ("an app that quit while a scan first listed its window", { rig in
                rig.openWindow(7, owner: 20, behind: true)
                scanned(rig)
                quit(rig)
            }, 0, [1, 2, 5]),
            ("a window that closed during a scan", { scanned($0); close($0) }, 0, [1, 2, 3, 4]),
            ("an app that opened its first window", { rig in
                rig.desktop.addApp(40, "Notes", windows: [7])
                rig.inventory.invalidate(pid: 40)
            }, 0.2, [1, 2, 3, 4, 5, 7]),
            ("an announced window of an app behind", { rig in
                rig.openWindow(7, owner: 20, behind: true)
                rig.inventory.receive(.changed(7))
            }, 0.2, [1, 2, 3, 4, 5, 7]),
            ("a window of an app that came forward", { rig in
                rig.openWindow(7, owner: 20)
                rig.inventory.appActivated(20)
            }, 0.2, [1, 2, 3, 4, 5, 7]),
            ("a window opened during a scan", { rig in
                scanned(rig)
                rig.desktop.addApp(40, "Notes", windows: [7])
                rig.inventory.invalidate(pid: 40)
            }, 0.4, [1, 2, 3, 4, 5, 7]),
        ]
        for (name, change, wait, listed) in cases {
            rig { rig in
                rig.tracker.recordSwitch(to: 3, pid: 20, from: 5, focusPID: nil, sourceRequest: nil)
                change(rig)
                rig.desktop.heldLanes = []
                rig.desktop.advance(by: wait)
                suite.expect(rig.inventory.knownWindowIDs == listed,
                             "\(name): \(rig.inventory.knownWindowIDs.sorted())")
                suite.expect(rig.tracker.windows.allSatisfy(listed.contains),
                             "\(name): the use order names only open windows")
                rig.desktop.advance(by: 1)
                suite.expect(rig.inventory.knownWindowIDs == listed && !rig.desktop.hasPendingWork,
                             "\(name): and stays so")
            }
        }
        rig { rig in
            rig.inventory.receive(.focused(3))
            suite.expect(rig.tracker.windows.first == 1,
                         "a window behind that takes focus in its app is not the one in use")
            rig.inventory.receive(.focused(2))
            suite.expect(rig.tracker.windows.first == 2, "one of the front app's is")
        }
        rig([DefaultsKey.switcherAppRules: ["com.example.mail": "hidden"]]) { rig in
            rig.inventory.invalidate(pid: 10)
            rig.desktop.advance(by: 1)
            show(rig)
            suite.expect(!ids(rig).isEmpty && !ids(rig).contains(5), "a scan of one app keeps the rules of the others")
        }
        // A press can beat even the announcement of the only window.
        for (name, opens, announces) in [("no window", false, false), ("a window nobody announced", true, false),
                                         ("a window announced during that scan", true, true)] {
            SwitcherRig.use({ desktop in
                desktop.addApp(10, "Editor")
                desktop.frontmost = 10
            }) { rig in
                if opens, !announces { rig.openWindow(6) }
                rig.desktop.heldLanes = [.inventory]
                rig.press(.switcherDefault)
                rig.desktop.settle()
                suite.expect(rig.ownsKeyboard && rig.listed.isEmpty, "\(name): an empty list is not believed at once")
                if announces {
                    rig.desktop.heldLanes = [.main]
                    rig.desktop.settle()
                    rig.openWindow(6)
                    rig.inventory.receive(.changed(6))
                }
                rig.desktop.heldLanes = []
                rig.desktop.advance(by: 1)
                suite.expect(ids(rig) == (opens ? [6] : []) && rig.ownsKeyboard == opens && !rig.desktop.hasPendingWork,
                             "\(name): it is looked up once more: \(ids(rig))")
            }
        }
        // The front app has no window yet: what is announced while the press's own scan runs is waited for, once.
        for (name, id, opens) in [("nothing", nil, false), ("a new window", 6, true),
                                  ("a window that is gone again", 99, false)] as [(String, CGWindowID?, Bool)] {
            SwitcherRig.use({ desktop in
                desktop.addApp(10, "Editor")
                desktop.addApp(20, "Browser", windows: [3])
                desktop.frontmost = 10
            }) { rig in
                rig.desktop.advance(by: 1)
                var found: [CGWindowID]?
                func ask() {
                    guard found == nil else { return }
                    found = rig.inventory.selection(for: 7, scope: .frontmostApp, frontmostPID: 10, displayScope: nil)?
                        .list.items.compactMap(\.windowID)
                }
                rig.inventory.onReady = { _ in ask() }
                func scan() {
                    rig.desktop.heldLanes = [.inventory]
                    rig.desktop.advance(by: 0.3)
                    rig.desktop.heldLanes = [.main]
                    rig.desktop.settle()
                }
                ask()
                suite.expect(found == nil, "\(name): an empty list is not believed at once")
                scan()
                if opens { rig.openWindow(6) }
                if let id { rig.inventory.receive(.changed(id)) }
                rig.desktop.heldLanes = [.discovery]
                rig.desktop.settle()
                suite.expect((found == nil) == (id != nil), "\(name) announced during the scan decides if it waits")
                scan()
                rig.inventory.receive(.changed(3))
                rig.desktop.heldLanes = [.discovery]
                rig.desktop.settle()
                suite.expect(found == (opens ? [6] : []),
                             "\(name): the second scan answers, whatever another app does: \(found ?? [0])")
            }
        }
        rig { rig in
            // Watching the titles for the first time asks for them again.
            rig.desktop.advance(by: 1)
            let reads = rig.desktop.reads.count
            rig.desktop[5].title = "Inbox"
            for _ in 0..<5 { rig.inventory.receive(.changed(5)) }
            rig.desktop.advance(by: 1)
            let asked = rig.desktop.reads.dropFirst(reads).filter { $0.hasPrefix("AXWindows of") }
            suite.expect(asked == ["AXWindows of app 30"],
                         "a burst of changes asks only the changed app, once: \(asked)")
            suite.expect(rig.inventory.knownWindowIDs == [1, 2, 3, 4, 5], "and keeps every other app's windows")
        }
        rig { rig in
            let inventory = rig.inventory, revision = inventory.spaceRevision
            inventory.checkSpaces(notified: true)
            suite.expect(inventory.spaceRevision == revision && inventory.readyForSession(currentSpaceOnly: true),
                         "a notification without a new Space changes nothing")
            scanned(rig)
            rig.openWindow(8, behind: true)
            rig.desktop.displays[0].current = 2
            suite.expect(inventory.readyForSession(currentSpaceOnly: false), "a list of all desktops needs no new scan")
            suite.expect(!inventory.readyForSession(currentSpaceOnly: true) && inventory.spaceRevision == revision + 1,
                         "a shortcut notices the new Space before its notification")
            inventory.checkSpaces(notified: true)
            suite.expect(inventory.spaceRevision == revision + 1,
                         "the notification that follows is not a second change")
            var published: [Set<CGWindowID>] = []
            inventory.onReady = { _ in published.append(inventory.knownWindowIDs) }
            rig.desktop.heldLanes = []
            rig.desktop.settle()
            suite.expect(published == [[1, 2, 3, 4, 5, 8]] && inventory.readyForSession(currentSpaceOnly: true),
                         "a scan of the old Space is thrown away for one of the new: \(published)")
            rig.desktop.displays = []
            inventory.checkSpaces(notified: true)
            rig.desktop.settle()
            let unknown = inventory.spaceRevision
            inventory.checkSpaces(notified: true)
            suite.expect(inventory.spaceRevision == unknown + 1, "without Space ids every notification counts")
            rig.desktop.advance(by: 1)
            inventory.stop()
            inventory.invalidate()
            inventory.checkSpaces(notified: true)
            inventory.receive(.changed(77))
            suite.expect(!rig.desktop.hasPendingWork, "a stopped list asks for nothing more")
        }
    }
}
