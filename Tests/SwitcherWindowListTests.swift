// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// Which windows and apps the switcher finds, and what a session shows of them.
enum SwitcherWindowListTests {
    static func run(_ suite: TestSuite) {
        spaceChecks(suite)
        hostChecks(suite)
        surfaceChecks(suite)
        hiddenAppChecks(suite)
        windowlessAppChecks(suite)
        hiddenSpaceTitleChecks(suite)
        walkChecks(suite)
        spaceScopeChecks(suite)
        settingChecks(suite)
        displayChecks(suite)
        capChecks(suite)
        excludedAppChecks(suite)
        useOrderChecks(suite)
        WindowFocusHistoryTests.run { suite.expect($0, $1) }
    }

    typealias Change = (SwitcherDesktop) -> Void

    /// Editor (10) with window 1 in front of Browser (20) with window 2.
    private static func desktop(_ change: Change = { _ in }, _ body: (SwitcherDesktop) -> Void) {
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [1])
            desktop.addApp(20, "Browser", windows: [2])
            desktop.frontmost = 10
            change(desktop)
            body(desktop)
        }
    }

    private static func remembered(_ desktop: SwitcherDesktop, filterPID: pid_t? = nil,
                                   snapshot: WindowEnumerator.Snapshot? = nil) -> WindowEnumerator.WindowList {
        WindowEnumerator.rememberSwitcherWindows(snapshot: snapshot ?? desktop.enumeration, filterPID: filterPID,
                                                 isCancelled: { false })
    }

    private static func session(_ desktop: SwitcherDesktop, scope: SwitcherSessionScope = .allApps,
                                focused: CGWindowID? = 1,
                                display: SwitcherWindowSelection.DisplayScope? = nil) -> WindowEnumerator.WindowList {
        SwitcherWindowSelection.select(remembered: remembered(desktop), scope: scope,
                                       frontmostPID: desktop.frontmost ?? 0, focusedWindowID: focused,
                                           displayScope: display)
    }

    private static func launcherIDs(_ desktop: SwitcherDesktop) -> [String] {
        WindowEnumerator.listWindowsForCommandBar(snapshot: desktop.enumeration).map(\.id)
    }

    // MARK: - Spaces and window tags

    private static func spaceChecks(_ suite: TestSuite) {
        typealias Hop = SpaceHopSupport
        for (spaces, visible, parked) in [([4], [3], true), ([3], [3], false), ([], [3], false), ([4], [], false),
                                          ([3, 4], [3], false)] as [([UInt64], Set<UInt64>, Bool)] {
            suite.expect(Hop.isParkedOnHiddenSpace(windowSpaces: spaces, visibleSpaces: visible) == parked,
                         "a window on \(spaces) with \(visible) showing is parked elsewhere: \(parked)")
        }
        for (rows, visible, target, steps) in [
            ([[3, 4, 5]], [3], 5, 2), ([[3, 4, 5]], [5], 3, -2), ([[3, 4]], [3], 3, nil), ([[3, 4]], [3], 9, nil),
            ([[3, 4], [8, 9]], [3, 8], 9, 1), ([Array(0...40)], [0], 40, nil), ([Array(0...40)], [0], 16, 16),
        ] as [([[UInt64]], Set<UInt64>, UInt64, Int?)] {
            suite.expect(Hop.arrowSteps(orderedSpacesPerDisplay: rows, visibleSpaces: visible, target: target) == steps,
                         "from \(visible) to Space \(target) takes \(steps.map(String.init) ?? "no countable") presses")
        }
        for (mask, flags) in [(0x840000, [.maskControl, .maskSecondaryFn]), (0x120000, [.maskShift, .maskCommand]),
                              (0x80000, .maskAlternate)] as [(UInt32, CGEventFlags)] {
            suite.expect(Hop.eventFlags(fromCarbonModifiers: mask) == flags, "mask \(mask) replays with its own flags")
        }
        // Whole tag words read from real windows on macOS 27.
        for (tags, excluded) in [(786_946, true), (795_138, true), (0x2001_0048_2201, false)] as [(UInt64, Bool)] {
            suite.expect(Hop.isExcludedFromWindowCycle(windowTags: tags) == excluded,
                         "tags \(tags) keep a window out of cycling: \(excluded)")
        }
        let measured: [CGWindowID: UInt64] = [1: 0x2081_0048_0201, 2: 0x2001_0048_2201, 3: 0x2001_0048_0201,
                                              4: 0x1_400C_0001]
        suite.expect(Hop.windowsHiddenWithApp(windowTags: measured) == [1],
                     "only the tagged window was hidden with its app")
        suite.expect(Hop.windowsHiddenWithApp(windowTags: [1: 0, 2: 0]) == nil
                        && Hop.windowsHiddenWithApp(windowTags: [:]) == nil,
                     "an answer without any tag says nothing about hidden windows")
        desktop { desktop in
            desktop[1].isMinimized = true
            suite.expect(SpaceWindowBridge.isMinimized(1) == true && SpaceWindowBridge.isMinimized(2) == false
                            && SpaceWindowBridge.isMinimized(9) == false
                                   && SpaceWindowBridge.minimizedState(of: 9) == nil,
                         "the window server's tags say which windows are in the Dock, and a gone window is in none")
            desktop[2].tags = 0
            suite.expect(SpaceWindowBridge.isMinimized(2) == nil, "a window without tags leaves the question open")
            desktop[2].parent = 1
            suite.expect(SpaceWindowBridge.parentWindowID(of: 2) == 1 && SpaceWindowBridge.parentWindowID(of: 1) == nil,
                         "a child window names the window it hangs from")
        }
        // Spaces read "Current Space" and native fullscreen from macOS's own layout.
        desktop { desktop in
            desktop.displays = [([1, 2, 3], 1), ([7, 8], 8)]
            desktop.fullscreenSpaces = [3, 8]
            let topology = SpaceWindowBridge.topology(displayIDsByUUID: ["display-1": 5])
            suite.expect(topology?.orderedSpacesPerDisplay == [[1, 2, 3], [7, 8]] && topology?.visibleSpaces == [1, 8]
                            && topology?.fullscreenSpaces == [3, 8] && topology?.displays.map(\.displayID) == [nil, 5],
                         "the topology keeps each display's Spaces, the one showing and the fullscreen ones")
            suite.expect(topology?.isFullscreen(on: 5, separateSpaces: true) == true
                            && topology?.isFullscreen(on: 4, separateSpaces: true) == false
                            && topology?.isFullscreen(on: 4, separateSpaces: false) == true,
                         "with separate Spaces only a display's own Space makes it fullscreen")
        }
    }

    // MARK: - Embedded helpers

    private static func hostChecks(_ suite: TestSuite) {
        func app(_ pid: pid_t, _ path: String?, isRegular: Bool = true) -> WindowEnumerator.AppSnapshot {
            .init(pid: pid, localizedName: "App \(pid)", isRegular: isRegular, bundlePath: path)
        }
        let hosts = WindowEnumerator.EmbeddedHosts([
            app(101, "/Applications/Primary.app"),
            app(102, "/Applications/Primary.app/Contents/Applications/Nested.app"),
            app(103, "/Applications/Folder/../Moved.app/"), app(104, "/Applications/Agent.app", isRegular: false),
        ])
        for (path, host) in [("/Applications/Primary.app/Contents/Frameworks/Window Helper.app", 101),
                             ("/Applications/Primary.app/Contents/Applications/Nested.app/Contents/Helper.app", 102),
                             ("/Applications/Moved.app/Contents/./Helper.app", 103), ("/Applications/Primary.app", nil),
                             ("/Applications/Primary Tools.app/Contents/Helper.app", nil),
                             ("/Applications/Agent.app/Contents/Helper.app", nil), (nil, nil)] as [(String?, pid_t?)] {
            suite.expect(hosts.pid(for: app(9, path, isRegular: false)) == host,
                         "\(path ?? "a process without a bundle") belongs to \(host.map(String.init) ?? "no app")")
        }

        // A browser's helper owns window 3.
        func addHelper(to desktop: SwitcherDesktop) {
            desktop.addApp(21, "Helper", windows: [3])
            desktop.apps[21]?.isRegular = false
            desktop.apps[20]?.bundlePath = "/Applications/Browser.app"
            desktop.apps[21]?.bundlePath = "/Applications/Browser.app/Contents/Helper.app"
        }
        desktop(addHelper) { desktop in
            let item = remembered(desktop).items.first { $0.windowID == 3 }
            suite.expect(item?.pid == 20 && item?.windowOwnerPID == 21 && item?.appName == "Browser",
                         "a helper's window is listed under its host and remembers its real owner")
            suite.expect(remembered(desktop, filterPID: 20).items.map(\.id) == ["w:2", "w:3"]
                            && WindowEnumerator.listWindows(for: 20, snapshot: desktop.enumeration).count == 2,
                         "one app's list keeps the windows of its helpers")
            desktop[3].isInServer = false
            suite.expect(remembered(desktop).items.map(\.id) == ["w:1", "w:2", "w:3"],
                         "a helper's window only Accessibility knows is listed too")
            suite.expect(desktop.enumeration.appPID(forWindowOwner: 21) == 20
                            && desktop.enumeration.appPID(forWindowOwner: 10) == 10
                            && desktop.enumeration.appPID(forWindowOwner: 99) == nil,
                         "the keyboard's process resolves to the app it renders for")
            // The helper launched after the running apps were read.
            var early = desktop.enumeration
            early.runningApps.removeAll { $0.pid == 21 }
            desktop[3].isInServer = true
            let front = WindowEnumerator.rememberSwitcherWindows(snapshot: early, filterPID: 20,
                                                                 forFrontAppSession: true,
                                                                 isCancelled: { false })
            suite.expect(front.items.map(\.id) == ["w:2", "w:3"]
                            && remembered(desktop, snapshot: early).items.count == 2,
                         "a front-app session finds a helper the workspace has not registered yet, a refresh waits "
                             + "for it")
            suite.expect(early.appPID(forWindowOwner: 21) == 20, "an unregistered helper is looked up directly")
        }
        desktop { desktop in
            desktop.addApp(30, "Notes", windows: [4])
            desktop.addApp(31, "Agent", windows: [5])
            desktop.apps[31]?.isRegular = false
            desktop.windows.append(.init(id: 6, owner: -1, title: "No process"))
            var early = desktop.enumeration
            early.runningApps.removeAll { $0.pid >= 30 }
            suite.expect(remembered(desktop, snapshot: early).items.map(\.id) == ["w:1", "w:2", "w:4"],
                         "an app the snapshot missed is looked up again, while accessories and invalid owners stay out")
        }
    }

    // MARK: - Which surfaces are windows

    private static func surfaceChecks(_ suite: TestSuite) {
        func unmatched(_ change: @escaping (inout SwitcherDesktop.Window) -> Void = { _ in }) -> Change {
            { desktop in desktop[2].isPublished = false; change(&desktop[2]) }
        }
        func busy(_ change: @escaping (inout SwitcherDesktop.Window) -> Void = { _ in }) -> Change {
            { desktop in desktop.apps[20]?.error = .cannotComplete; change(&desktop[2]) }
        }
        /// A sibling the app describes, so its list is not empty.
        func besideSibling(_ change: @escaping (inout SwitcherDesktop.Window) -> Void) -> Change {
            { desktop in
                desktop.windows.append(.init(id: 3, owner: 20, title: "Sibling"))
                unmatched(change)(desktop)
            }
        }
        func park(_ window: inout SwitcherDesktop.Window, orderedIn: Bool? = true) {
            window.spaces = [2]
            window.isOnScreen = false
            window.isOrderedIn = orderedIn
        }
        let cases: [(name: String, change: Change, isListed: Bool)] = [
            ("a described window", { _ in }, true),
            ("a described window whose tags keep it out of cycling", { $0[2].tags |= 1 << 18 }, true),
            ("a surface the app does not name", unmatched(), false),
            ("the only surface of an app, on another desktop", unmatched { park(&$0, orderedIn: false) }, true),
            ("a sibling on another desktop that is ordered in", besideSibling { park(&$0) }, true),
            ("a sibling on another desktop that was ordered out", besideSibling { park(&$0, orderedIn: false) }, false),
            ("a sibling whose order is unknown", besideSibling { park(&$0, orderedIn: nil) }, false),
            ("a sibling in fullscreen, ordered out or not", { desktop in
                desktop.fullscreenSpaces = [2]
                besideSibling { park(&$0, orderedIn: false) }(desktop)
            }, true),
            ("a helper on another desktop kept out of cycling", unmatched { park(&$0); $0.tags = 1 << 18 }, false),
            // An app that is busy or shutting down vouches for nothing (issue #807).
            ("a window of a busy app", busy(), true),
            ("a busy app's window on another desktop", busy { park(&$0) }, true),
            ("a busy app's off-screen surface on no desktop", busy { $0.isOnScreen = false; $0.spaces = [] }, false),
            ("a busy app's surface on screen but on no desktop", busy { $0.spaces = [] }, true),
            ("the same surface when desktops cannot be read", { desktop in
                busy { $0.isOnScreen = false; $0.spaces = [] }(desktop)
                DesktopPort.current.canResolveSpaces = false
            }, true),
            ("a busy app's untitled off-screen surface", busy { $0.isOnScreen = false; $0.title = "" }, false),
            ("a window whose own read timed out", { $0[2].errors[""] = .cannotComplete }, true),
            ("a timed-out helper kept out of cycling", { $0[2].errors[""] = .cannotComplete; $0[2].tags = 1 << 18 },
             false),
            ("a timed-out surface left on no desktop", {
                $0[2].errors[""] = .cannotComplete; $0[2].isOnScreen = false; $0[2].spaces = []
            }, false),
            ("a window only Accessibility knows", { $0[2].isInServer = false }, true),
            ("a described window above the normal level", { $0[2].layer = 3 }, true),
            ("a surface above the normal level", unmatched { $0.layer = 3 }, false),
            ("a transparent surface of a busy app", busy { $0.alpha = 0 }, false),
            ("a transparent window its app describes", { $0[2].alpha = 0 }, true),
            ("a transparent minimized window", { $0[2].alpha = 0; $0[2].isMinimized = true }, true),
            ("a tiny window", { $0[2].frame.size = CGSize(width: 79, height: 60) }, false),
            ("a flat window", { $0[2].frame.size = CGSize(width: 80, height: 59) }, false),
            ("the smallest window worth listing", { $0[2].frame.size = CGSize(width: 80, height: 60) }, true),
        ]
        for test in cases {
            desktop(test.change) { desktop in
                suite.expect(remembered(desktop).items.contains { $0.windowID == 2 } == test.isListed,
                             "\(test.name) is listed: \(test.isListed)")
            }
        }
        desktop { desktop in
            desktop[2].frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            desktop[2].isMinimized = true
            suite.expect(remembered(desktop).items.first { $0.windowID == 2 }?.frame == CGRect(x: 0, y: 0, width: 80,
                    height: 60),
                         "a minimized window without usable bounds gets a stand-in frame")
            desktop[2].axFrame = CGRect(x: 5, y: 5, width: 400, height: 300)
            suite.expect(remembered(desktop).items.first { $0.windowID == 2 }?.frame == desktop[2].axFrame,
                         "Accessibility's frame stands in for unusable window server bounds")
        }
        // The tags of a batched query, of a single read, and neither.
        desktop(unmatched { $0.spaces = [2]; $0.isOnScreen = false; $0.tags = 1 << 18 }) { desktop in
            func isListed() -> Bool { remembered(desktop).items.contains { $0.windowID == 2 } }
            let details = DesktopPort.current.details
            DesktopPort.current.details = { _ in nil }
            suite.expect(!isListed(), "without the batched query the single read keeps a helper out")
            DesktopPort.current.details = { ids in details(ids)?.filter { $0.key != 2 } }
            suite.expect(!isListed(), "a query that leaves the helper out falls back to the single read")
            DesktopPort.current.singleWindowTags = { _ in 0 }
            suite.expect(isListed(), "a single read of zeros, as macOS 27 gives for other apps, hides nothing")
            DesktopPort.current.singleWindowTags = { _ in nil }
            suite.expect(isListed(), "without any tags a window is not hidden on a guess")
        }
    }

    /// Hiding an app takes its windows off screen without closing them
    /// (issue #656), beside ones it had closed before (issues #512 and #2628).
    private static func hiddenAppChecks(_ suite: TestSuite) {
        func hide(_ desktop: SwitcherDesktop) {
            desktop.windows.removeAll { $0.owner == 20 }
            // Hidden here and on another desktop, closed here, an untitled helper, closed elsewhere, on no desktop.
            for (id, spaces, hidden) in [(30, [1], true), (33, [2], true), (31, [1], false), (32, [1], false),
                                         (34, [2], false), (35, [], true)] as [(CGWindowID, [UInt64], Bool)] {
                desktop.windows.append(.init(id: id, owner: 20, title: id == 32 ? "" : "Window \(id)",
                                             isOnScreen: false,
                                             isOrderedIn: false, spaces: spaces, tags: hidden ? 1 << 39 | 1 : 1,
                                             isPublished: id == 30))
            }
            desktop.apps[20]?.isHidden = true
        }
        desktop(hide) { desktop in
            let items = remembered(desktop, filterPID: 20).items
            suite.expect(Set(items.compactMap(\.windowID)) == [30, 33] && items.allSatisfy(\.isAppHidden),
                         "a hidden app lists the windows it hid, here and elsewhere, but none it had closed")
            desktop[33].alpha = 0
            suite.expect(remembered(desktop, filterPID: 20).items.contains { $0.windowID == 33 },
                         "a window faded out with its app is still listed")
            DesktopPort.current.details = { _ in nil }
            suite.expect(Set(remembered(desktop, filterPID: 20).items.compactMap(\.windowID)) == [30, 31, 32, 33, 34],
                         "without the window server's answer every surface on a desktop stays")
        }
        desktop { desktop in
            hide(desktop)
            desktop.apps[20]?.isHidden = false
            suite.expect(remembered(desktop, filterPID: 20).items.compactMap(\.windowID) == [30],
                         "the tag alone does not list a visible app's unnamed surfaces")
        }
    }

    // MARK: - Apps without windows

    private static func windowlessAppChecks(_ suite: TestSuite) {
        let cases: [(name: String, change: Change, isListed: Bool)] = [
            ("an app that names no window", { _ in }, true),
            ("an app that did not answer", { $0.apps[30]?.error = .cannotComplete }, false),
            ("an accessory app", { $0.apps[30]?.isRegular = false }, false),
            ("an app without a name", { $0.apps[30]?.name = "" }, false),
            ("an app that has a window", { $0.windows.append(.init(id: 5, owner: 30, title: "Note")) }, false),
            ("an app whose only surface is a helper that timed out", {
                $0.windows.append(.init(id: 5, owner: 30, tags: 1 << 18, errors: ["": .cannotComplete]))
            }, true),
        ]
        for test in cases {
            desktop({ $0.addApp(30, "Notes"); test.change($0) }) { desktop in
                let entries = remembered(desktop).items.filter { $0.pid == 30 && $0.isAppEntry }
                suite.expect(entries.count == (test.isListed ? 1 : 0),
                             "\(test.name) gets an entry of its own: \(test.isListed)")
            }
        }
        // What a session makes of them.
        let finder = "com.apple.finder", notes = "com.example.notes"
        for (mode, rules, ids) in [
            ("off", [:], []), ("finder", [:], ["a:7"]), ("all", [:], ["a:7", "a:30"]),
            ("off", [notes: "showWithoutWindows"], ["a:30"]), ("all", [notes: "windowsOnly"], ["a:7"]),
            ("all", [finder: "hidden"], ["a:30"]), ("finder", [notes: "unknown"], ["a:7"]),
        ] as [(String, [String: String], [String])] {
            desktop({ desktop in
                desktop.addApp(7, "Finder")
                desktop.apps[7]?.bundleID = finder
                desktop.addApp(30, "Notes")
                desktop.defaults.set(mode, forKey: DefaultsKey.switcherWindowlessApps)
                desktop.defaults.set(rules, forKey: DefaultsKey.switcherAppRules)
            }) { desktop in
                suite.expect(Set(session(desktop).items.map(\.id)) == Set(ids + ["w:1", "w:2"]),
                             "windowless apps \(mode) with the rules \(rules) add \(ids)")
                suite.expect(session(desktop, scope: .allWindows).items.map(\.id) == ["w:1", "w:2"],
                             "all windows never offers an app without one")
            }
        }
        desktop({ desktop in
            desktop.defaults.set("all", forKey: DefaultsKey.switcherWindowlessApps)
            desktop.defaults.set(true, forKey: DefaultsKey.switcherCurrentSpaceOnly)
            desktop.defaults.set(["com.example.browser": "showWithoutWindows"], forKey: DefaultsKey.switcherAppRules)
            desktop[2].spaces = [2]
        }) { desktop in
            suite.expect(session(desktop).items.map(\.id) == ["w:1"]
                            && launcherIDs(desktop) == ["w:1"],
                         "an app whose windows are held back on another desktop does not pose as windowless (issue "
                             + "#337)")
        }
        let entry = SwitcherItem.appOnly(appName: "Finder", pid: 7)
        func window(_ id: CGWindowID, _ pid: pid_t) -> SwitcherItem {
            .window(id: id, title: "", appName: "App", pid: pid, isOnScreen: true, frame: .zero)
        }
        suite.expect(SwitcherWindowSelection.contains(entry, in: [window(42, 7)])
                        && !SwitcherWindowSelection.contains(entry, in: [window(42, 8)])
                        && !SwitcherWindowSelection.contains(window(41, 7), in: [window(42, 7)]),
                     "a selected windowless app follows its first window, while closed windows and other apps stay "
                         + "gone")
    }

    // MARK: - Titles

    private static func hiddenSpaceTitleChecks(_ suite: TestSuite) {
        /// Window 2 has no title from the window server and is parked elsewhere, unnamed by its app.
        func park(_ desktop: SwitcherDesktop) {
            desktop[2].title = ""
            desktop[2].axTitle = "Pull requests"
            desktop[2].spaces = [2]
            desktop[2].isOnScreen = false
            desktop[2].isPublished = false
            desktop.remoteElements = [0: 2]
        }
        func title(_ desktop: SwitcherDesktop) -> String? {
            remembered(desktop).items.first { $0.windowID == 2 }?.title
        }
        let cases: [(name: String, change: Change, title: String?, looksUp: Bool)] = [
            ("without Screen Recording it is read from the window itself", { _ in }, "Pull requests", true),
            ("a title from the window server is enough", { $0[2].title = "Inbox" }, "Inbox", false),
            ("a described window keeps the title its app gave", { $0[2].isPublished = true }, "Pull requests", false),
            ("without Accessibility nothing is looked up", { $0.isTrusted = false }, "", false),
            ("a window that cannot be found stays untitled", { $0.remoteElements = [:] }, "", true),
        ]
        for test in cases {
            desktop({ park($0); test.change($0) }) { desktop in
                suite.expect(title(desktop) == test.title && desktop.tokens.isEmpty != test.looksUp,
                             "a window on another desktop: \(test.name)")
            }
        }
        desktop(park) { desktop in
            desktop.windows.append(.init(id: 3, owner: 20, isOnScreen: false, spaces: [2], isPublished: false,
                                         axTitle: "Second"))
            desktop.addApp(30, "Notes", windows: [4])
            desktop[4].title = ""
            desktop[4].isPublished = false
            desktop[4].isOnScreen = false
            desktop[4].spaces = [2]
            desktop.remoteElements = [0: 2, 1: 3]
            let titles = remembered(desktop).items.map(\.title)
            suite.expect(titles.contains("Pull requests") && titles.contains("Second")
                            && desktop.tokens.count == 2 + Int(AXWindowResolver.remoteElementIDLimit),
                         "windows of one app share a single lookup")
            // One slow answer spends the whole budget.
            for slow in ["id of 2", "\(kAXTitleAttribute) of 2", "\(kAXTitleAttribute) of 3"] {
                desktop.clearLog()
                desktop.onRead = { if $0 == slow { desktop.clock += AXWindowResolver.remoteLookupBudget } }
                _ = remembered(desktop)
                let titleReads = desktop.reads.filter { ["AXTitle of 2", "AXTitle of 3"].contains($0) }
                suite.expect(titleReads.last == (slow == "id of 2" ? nil : slow)
                                && desktop.tokens.allSatisfy { $0[0] == 20 },
                             "a slow \(slow) ends the lookups of every app")
            }
        }
        desktop { desktop in
            var snapshot = desktop.enumeration
            snapshot.ownWindowTitles = [8: "Capture Editor"]
            for id in [8,
                       9] as [CGWindowID] { desktop.windows.append(.init(id: id, owner: getpid(),
                               title: "From the server")) }
            suite.expect(remembered(desktop, snapshot: snapshot).items.filter { $0.pid == getpid() }.map(\.title)
                            == ["Capture Editor"],
                                "of Bento's own windows only the titled ones AppKit named are listed")
        }
    }

    // MARK: - The walk

    private static func walkChecks(_ suite: TestSuite) {
        desktop { desktop in
            DesktopPort.current.windowIDs = { nil }
            suite.expect(remembered(desktop).items.map(\.id) == ["w:1", "w:2"],
                         "without the ID list the plain window list serves")
        }
        for stage in ["", "AXWindows of app 10", "batch of 1"] {
            desktop { desktop in
                var isCancelled = stage.isEmpty
                desktop.onRead = { if $0 == stage { isCancelled = true } }
                let list = WindowEnumerator.rememberSwitcherWindows(snapshot: desktop.enumeration) { isCancelled }
                suite.expect(list.items.isEmpty,
                             "a walk cancelled \(stage.isEmpty ? "at the start" : "at \(stage)") lists nothing")
            }
        }
        desktop { desktop in
            desktop.fullscreenSpaces = [2]
            desktop[2].spaces = [2]
            desktop[2].isFullscreen = true
            desktop.apps[20]?.focused = 2
            desktop.addApp(30, "Player", windows: [3])
            desktop[3].frame = CGRect(x: 0, y: 0, width: 1919, height: 1081)
            desktop.windows.append(.init(id: 4, owner: 30, subrole: kAXFloatingWindowSubrole))
            let list = remembered(desktop)
            suite.expect(list.nativeFullscreenWindowIDs == [2] && list.focusedWindowIDsByOwner == [20: 2]
                            && list.observedWindowIDs == [1, 2, 3, 4]
                                   && list.bundleIdentifiers[30] == "com.example.player"
                            && list.accessibilityElements[2] == desktop.element(2) && list.rejectedWindowIDs.isEmpty,
                         "a walk remembers fullscreen Spaces, focus, elements and every window it saw")
            suite.expect(list.items.filter(\.isFullscreen).compactMap(\.windowID).sorted() == [2, 3],
                         "a window filling the screen reads as fullscreen without a Space of its own")
            let front = WindowEnumerator.rememberSwitcherWindows(snapshot: desktop.enumeration, filterPID: 30,
                                                                 forFrontAppSession: true, isCancelled: { false })
            suite.expect(front.rejectedWindowIDs == [4] && front.capturedVisibleSpaces == [1],
                         "a front-app session also learns which panels were rejected and which desktop it saw")
        }
        desktop { desktop in
            let snapshot = remembered(desktop).activationSnapshot
            let target = WindowActivator.Target(windowID: 2, appPID: 20, ownerPID: 20)
            suite.expect(snapshot?.activationWindowIDs(for: target, currentWindowIDs: [1, 2]) == [2]
                            && snapshot?.activationWindowIDs(for: target, currentWindowIDs: [2]) == [2],
                         "the owner's windows of the walk serve as an activation's baseline")
            suite.expect(snapshot?.activationWindowIDs(for: target, currentWindowIDs: [1, 2, 9]) == nil
                            && snapshot?.activationWindowIDs(for: target, currentWindowIDs: [1]) == nil
                            && snapshot?.activationWindowIDs(for: .init(windowID: 2, appPID: 10, ownerPID: 10),
                                                             currentWindowIDs: [1, 2]) == nil,
                         "a new window, a closed target or another owner makes the baseline unusable")
        }
    }

    // MARK: - Desktops

    private static func spaceScopeChecks(_ suite: TestSuite) {
        /// 1 is here, 2 fills the screen on another desktop, 3 to 6 are elsewhere: 3 in fullscreen but
        /// unnamed by its app, 4 in fullscreen and 5 minimized known to Accessibility alone, 6 plain.
        func spread(_ desktop: SwitcherDesktop) {
            desktop.fullscreenSpaces = [3]
            desktop[2].spaces = [2]
            desktop[2].frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
            for id in 3...6 as ClosedRange<CGWindowID> {
                desktop.addApp(pid_t(id) * 10, "App\(id)", windows: [id])
                desktop[id].spaces = [id < 5 ? 3 : 2]
                desktop[id].isOnScreen = false
            }
            desktop[3].isPublished = false
            desktop[4].isInServer = false
            desktop[4].isFullscreen = true
            desktop[5].isInServer = false
            desktop[5].isMinimized = true
            desktop.defaults.set(true, forKey: DefaultsKey.switcherCurrentSpaceOnly)
        }
        func ids(_ list: WindowEnumerator.WindowList) -> [CGWindowID] { list.items.compactMap(\.windowID).sorted() }
        desktop(spread) { desktop in
            let list = session(desktop)
            suite.expect(ids(list) == [1, 3, 4] && list.items.filter { $0.windowID != 1 }.allSatisfy(\.isOnHiddenSpace),
                         "this desktop's list keeps native fullscreen windows, not ones that merely fill another "
                             + "desktop")
            suite.expect(ids(session(desktop, scope: .allWindows)) == [1, 3, 4],
                         "all windows follow the same desktop scope")
            desktop.defaults.set(["com.example.app3": "hidden"], forKey: DefaultsKey.switcherAppRules)
            suite.expect(ids(session(desktop)) == [1, 4], "a hidden app stays hidden in fullscreen")
            desktop.defaults.set([:], forKey: DefaultsKey.switcherAppRules)
            desktop.defaults.set(false, forKey: DefaultsKey.switcherShowFullscreenWindows)
            suite.expect(ids(session(desktop)) == [1], "hiding fullscreen windows leaves this desktop's own")
            desktop.defaults.set(true, forKey: DefaultsKey.switcherShowFullscreenWindows)
            suite.expect(WindowEnumerator.listWindows(for: 30, currentSpaceOnly: true,
                                                      snapshot: desktop.enumeration).isEmpty
                            && launcherIDs(desktop) == ["w:1"],
                         "Dock previews and the launcher hold strictly to this desktop")
            desktop[4].isInServer = true
            suite.expect(WindowEnumerator.listWindows(for: 40, snapshot: desktop.enumeration).map(\.id) == ["w:4"],
                         "Dock clicks reach every desktop whatever the switcher's scope")
            desktop.defaults.set(false, forKey: DefaultsKey.switcherCurrentSpaceOnly)
            suite.expect(ids(session(desktop)) == [1, 2, 3, 4, 5, 6], "without the scope every desktop is listed")
        }
        // One entry per app, for a browser that also plays a fullscreen video elsewhere.
        for (scope, order, minimized, entry) in [(true, [7, 8], false, 7), (false, [7, 8], false, 8),
                                                 (true, [8, 7], true, 7)]
            as [(Bool, [CGWindowID], Bool, CGWindowID)] {
            desktop({ desktop in
                desktop.windows = order.map { SwitcherDesktop.Window(id: $0, owner: 20, title: "Tab \($0)") }
                desktop.fullscreenSpaces = [3]
                desktop[8].spaces = [3]
                desktop[8].isFullscreen = true
                desktop[7].isMinimized = minimized
                desktop.defaults.set(true, forKey: DefaultsKey.switcherMergeTabs)
                desktop.defaults.set(scope, forKey: DefaultsKey.switcherCurrentSpaceOnly)
                desktop.defaults.set("off", forKey: DefaultsKey.switcherWindowlessApps)
            }) { desktop in
                suite.expect(session(desktop, focused: nil).items.compactMap(\.windowID) == [entry],
                             "with this desktop only \(scope) and minimized \(minimized), window \(entry) stands for "
                                 + "its app")
            }
        }
        desktop { desktop in
            desktop.windows.append(.init(id: 3, owner: 10, title: "Bento", spaces: [2]))
            suite.expect(SpaceWindowBridge.isParkedOnHiddenSpace(3) && !SpaceWindowBridge.isParkedOnHiddenSpace(1)
                            && !SpaceWindowBridge.isParkedOnHiddenSpace(3, visibleSpaces: [2]),
                         "a window is parked while none of its Spaces shows")
        }
    }

    // MARK: - Settings that arrange a session

    private static func settingChecks(_ suite: TestSuite) {
        typealias Key = DefaultsKey
        /// 1 and 5 belong to Editor, 2 is minimized, 3 belongs to a hidden app, 4 fills the screen.
        func setUp(_ desktop: SwitcherDesktop) {
            desktop.addApp(30, "Notes", windows: [3])
            desktop.addApp(40, "Player", windows: [4])
            desktop.windows.append(.init(id: 5, owner: 10, title: "Second"))
            desktop[2].isMinimized = true
            desktop.apps[30]?.isHidden = true
            desktop[4].frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        }
        for (name, settings, scope, ids) in [
            ("nothing changed", [:], .allApps, [1, 2, 3, 4, 5]),
            ("minimized windows last", [Key.switcherMinimizedPlacement: "end"], .allApps, [1, 4, 5, 2, 3]),
            ("only real minimized windows last",
             [Key.switcherMinimizedPlacement: "end", Key.switcherTreatHiddenAppsLikeMinimized: false], .allApps,
                 [1, 3, 4, 5, 2]),
            ("minimized windows left out", [Key.switcherMinimizedPlacement: "hidden"], .allApps, [1, 4, 5]),
            ("fullscreen left out", [Key.switcherShowFullscreenWindows: false], .allApps, [1, 2, 3, 5]),
            ("one entry per app", [Key.switcherMergeTabs: true], .allApps, [1, 2, 3, 4]),
            ("one entry per app in the simple row", [Key.switcherMergeTabs: true, Key.switcherSimpleMode: true],
             .allApps,
             [1, 5, 2, 3, 4]),
            ("one entry per app, asked for its windows", [Key.switcherMergeTabs: true], .frontmostApp, [1, 5]),
            ("one entry per app, asked for all windows", [Key.switcherMergeTabs: true], .allWindows, [1, 2, 3, 4, 5]),
        ] as [(String, [String: Any], SwitcherSessionScope, [CGWindowID])] {
            desktop({ desktop in
                setUp(desktop)
                for (key, value) in settings { desktop.defaults.set(value, forKey: key) }
            }) { desktop in
                let shown = session(desktop, scope: scope).items.compactMap(\.windowID)
                suite.expect(shown == ids, "\(name): \(ids), shown \(shown)")
            }
        }
        desktop(setUp) { desktop in
            suite.expect(session(desktop, focused: 5).items.first?.windowID == 5
                            && session(desktop, scope: .frontmostApp, focused: 5).items.compactMap(\.windowID) == [5,
                                    1],
                         "the window with the keyboard starts the session")
        }
    }

    private static func displayChecks(_ suite: TestSuite) {
        let bounds = [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 1920, y: 0, width: 1920, height: 1080)]
        func scope(_ index: Int) -> SwitcherWindowSelection.DisplayScope { .init(bounds: bounds, targetIndex: index) }
        desktop({ desktop in
            desktop.defaults.set("all", forKey: DefaultsKey.switcherWindowlessApps)
            desktop.addApp(30, "Notes")
            // One app with a window on each display, and one parked outside both.
            desktop.windows.append(.init(id: 3, owner: 10, title: "Right",
                                         frame: CGRect(x: 2100, y: 100, width: 800, height: 600)))
            desktop.windows.append(.init(id: 4, owner: 10, title: "Away",
                                         frame: CGRect(x: 6000, y: 0, width: 800, height: 600)))
        }) { desktop in
            let right = session(desktop, display: scope(1))
            suite.expect(right.items.compactMap(\.windowID) == [3] && !right.items.contains(where: \.isAppEntry)
                            && right.sourceItems.contains { $0.windowID == 1 },
                         "one display's list leaves out other windows and windowless apps, and still knows the source")
            suite.expect(session(desktop, display: scope(0)).items.compactMap(\.windowID) == [1, 2]
                            && session(desktop, display: scope(5)).items.isEmpty,
                         "a window outside every display is on none, and a missing display lists nothing")
            desktop.defaults.set(true, forKey: DefaultsKey.switcherMergeTabs)
            suite.expect(session(desktop, display: scope(1)).items.compactMap(\.windowID) == [3],
                         "one entry per app is chosen after the display, not before (issue #1391)")
            for id in 100..<160 as Range<CGWindowID> { desktop.windows.insert(.init(id: id, owner: 10, title: "Left"),
                    at: 1) }
            desktop.defaults.set(false, forKey: DefaultsKey.switcherMergeTabs)
            suite.expect(session(desktop, display: scope(1)).items.compactMap(\.windowID) == [3],
                         "a crowded display cannot use up the entries of another")
        }
    }

    /// The visible cap spends its slots across apps (issues #172 and #1473).
    private static func capChecks(_ suite: TestSuite) {
        let cap = SwitcherWindowSelection.maximumCount
        /// Front has windows 1001... ahead of one window each for `others`.
        func crowd(_ count: Int, others: Int, windowless: String = "off") -> Change {
            { desktop in
                desktop.windows = []
                desktop.apps = [:]
                desktop.frontmost = 1
                desktop.addApp(1, "Front", windows: (1...count).map { CGWindowID(1000 + $0) })
                for pid in 2..<(2 + others) { desktop.addApp(pid_t(pid), "App \(pid)",
                                                             windows: [CGWindowID(2000 + pid)]) }
                desktop.defaults.set(windowless, forKey: DefaultsKey.switcherWindowlessApps)
            }
        }
        desktop(crowd(24, others: 26)) { desktop in
            let items = session(desktop, focused: 1024).items
            suite.expect(items.count == cap && Set(items.map(\.pid)).count == 27
                            && items.prefix(3).compactMap(\.windowID) == [1024, 1001, 1002],
                         "a crowded list keeps every app, the current window first and the previous one next")
            suite.expect(session(desktop, scope: .frontmostApp, focused: 1024).items.compactMap(\.windowID)
                            == [1024] + (1001...1023).map { CGWindowID($0) },
                         "the window shortcut keeps all 24 windows of the front app whatever else runs")
        }
        desktop(crowd(2, others: 60)) { desktop in
            let items = session(desktop, focused: 1001).items
            suite.expect(items.count == cap && items.prefix(2).compactMap(\.windowID) == [1001, 1002],
                         "the window before the current one survives when every slot could go to an app")
        }
        desktop(crowd(80, others: 0)) { desktop in
            suite.expect(session(desktop, scope: .frontmostApp, focused: 1001).items.compactMap(\.windowID)
                            == (1001...1048).map { CGWindowID($0) }, "one app's own list is capped from the front")
            suite.expect(WindowEnumerator.listWindows(for: 1, snapshot: desktop.enumeration).count == 12
                            && WindowEnumerator.listWindows(for: 1, maximumCount: 30,
                                                            snapshot: desktop.enumeration).count == 30,
                         "a Dock preview has a cap of its own")
        }
        desktop({ desktop in
            crowd(2, others: 60, windowless: "finder")(desktop)
            desktop.addApp(100, "Finder")
            desktop.apps[100]?.bundleID = "com.apple.finder"
        }) { desktop in
            suite.expect(session(desktop, focused: 1001).items.last?.id == "a:100",
                         "the desktop app asked for alone is never capped off")
        }
        desktop({ desktop in
            crowd(40, others: 0, windowless: "all")(desktop)
            for pid in 2...40 { desktop.addApp(pid_t(pid), "App \(pid)") }
        }) { desktop in
            suite.expect(session(desktop, focused: 1001).items.contains(where: \.isAppEntry)
                            && session(desktop, scope: .allWindows, focused: 1001).items.count == 40,
                         "apps without windows cannot displace real ones from all windows")
        }
    }

    private static func excludedAppChecks(_ suite: TestSuite) {
        let hosted = SwitcherItem.window(id: 5, title: "Document", appName: "Editor", pid: 10, windowOwnerPID: 11,
                                         isOnScreen: true, frame: .zero)
        var list = WindowEnumerator.WindowList(items: [hosted])
        list.bundleIdentifiers = [10: "test.editor", 11: "test.helper", 12: "test.helper"]
        for (rules, pid, bundle, excluded) in [
            (["test.editor": "hidden"], 10, nil, true), (["test.editor": "hidden"], 11, nil, true),
            (["test.editor": "hidden"], 99, "test.editor", true), ([:], 10, "test.editor", false),
            (["test.helper": "hidden", "test.editor": "windowsOnly"], 11, nil, false),
            (["test.helper": "hidden"], 12, nil, false), (["test.editor": "windowsOnly"], 10, "test.editor", false),
            (["test.editor": "showWithoutWindows"], 10, "test.editor", false),
        ] as [([String: String], pid_t, String?, Bool)] {
            desktop { desktop in
                desktop.defaults.set(rules, forKey: DefaultsKey.switcherAppRules)
                suite.expect(SwitcherWindowSelection.excludesFrontmostApp(pid: pid, regularBundleIdentifier: bundle,
                                                                          remembered: list) == excluded,
                             "with \(rules) the window shortcut leaves process \(pid) alone: \(excluded)")
            }
        }
    }

    // MARK: - Order of use

    private static func useOrderChecks(_ suite: TestSuite) {
        typealias Order = WindowUseOrder
        typealias Entry = WindowUseOrder.Entry
        // Clicked windows count as much as switched ones (issue #388).
        for (name, entries, windows, apps, depth, order) in [
            ("focus outranks depth", [(10, 1), (11, 2), (12, 3), (13, 4)], [13, 12, 10, 11], [], [11, 10, 12, 13],
             [3, 2, 0, 1]),
            ("two windows of one app keep their own places", [(20, 1), (21, 1), (22, 2)], [21, 22, 20], [1, 2], [],
             [1, 2, 0]),
            ("never focused: by app, then depth, then as listed", [(30, 1), (31, 2), (32, 3), (nil, 3), (34, 9)], [],
             [3, 2, 1],
             [30, 31, 32], [2, 3, 1, 0, 4]),
        ] as [(String, [(CGWindowID?, pid_t)], [CGWindowID], [pid_t], [CGWindowID], [Int])] {
            let positions = Order.order(entries.map { Entry(windowID: $0.0, pid: $0.1) }, windowHistory: windows,
                                        appHistory: apps, frontToBack: depth)
            suite.expect(positions == order, "\(name): \(order), got \(positions)")
        }
        for (history, existing, depth, limit, result) in [
            ([], [40, 41, 42], [42, 40, 41], 256, [42, 40, 41]), ([50, 51], [51, 52], [52, 51], 256, [51, 52]),
            ([60, 61, 62], [60, 61, 62], [62], 256, [60, 61, 62]), ([70, 71, 72], [70, 71, 72], [], 2, [70, 71]),
        ] as [([Int], Set<Int>, [Int], Int, [Int])] {
            suite.expect(Order.reconciled(history, existing: existing, frontToBack: depth, limit: limit) == result,
                         "\(history) with \(existing) on screen as \(depth) becomes \(result)")
        }
        suite.expect(Order.promoting(1, in: Order.promoting(2, in: [])) == [1, 2]
                        && Order.promoting(3, in: [1, 2], limit: 2) == [3, 1],
                     "a used window moves to the front of a bounded history")

        desktop { desktop in
            desktop.addApp(30, "Notes", windows: [3])
            let tracker = WindowUseTracker.shared
            func order() -> [CGWindowID] { session(desktop, focused: nil).items.compactMap(\.windowID) }
            suite.expect(order() == [1, 2, 3], "before anything is recorded the list follows the stacking order")
            tracker.recordSwitch(to: 3, pid: 30, from: 1)
            suite.expect(order() == [1, 2, 3], "nothing is recorded while the feature is off")
            tracker.startRecording(frontmostPID: 10)
            tracker.recordSwitch(to: 3, pid: 30, from: 1)
            desktop.frontmost = 30
            suite.expect(tracker.windows == [3, 1] && order() == [3, 1, 2],
                         "a switch puts its target first and its source next")
            let captured = session(desktop, focused: nil)
            tracker.recordSwitch(to: 2, pid: 20, from: 3)
            desktop.frontmost = 20
            suite.expect(order() == [2, 3, 1] && captured.items.compactMap(\.windowID) == [3, 1, 2],
                         "a later session sees newer use, an open one keeps its order")
            desktop.windows.removeAll { $0.id == 3 }
            _ = order()
            suite.expect(tracker.windows == [2, 1], "a refresh forgets windows that are gone")
            tracker.terminated(20)
            suite.expect(tracker.rank(of: 20) == .max && tracker.currentRequest == nil,
                         "a terminated app loses its place")
        }
        desktop { desktop in
            let tracker = WindowUseTracker.shared
            tracker.startRecording(frontmostPID: 10)
            let revision = tracker.historyRevision
            // The user opens window 9 while a window server answer without it is on its way.
            tracker.recordObservedFocus(windowID: 9, pid: 10)
            tracker.reconcile(existingWindows: [1, 2], frontToBack: .init(windows: [1, 2], apps: [10, 20]),
                              running: [10, 20],
                              revision: revision)
            suite.expect(tracker.windows == [9], "an older answer cannot erase focus recorded since")
            tracker.recordObservedFocus(windowID: 2, pid: 20)
            suite.expect(tracker.windows == [9], "an app that is not in front cannot claim focus")
            desktop.apps[10]?.focused = 1
            let request = tracker.currentRequest!
            suite.expect(tracker.readFocusedWindow(for: request) && tracker.windows == [1, 9],
                         "the front app names the window it has the keyboard in")
            tracker.recordDestroyedWindow(1)
            suite.expect(tracker.windows == [9], "a destroyed window leaves the history at once")
            tracker.activated(20)
            suite.expect(!tracker.readFocusedWindow(for: request) && tracker.apps == [20, 10],
                         "a late answer after moving on is ignored")
            tracker.activated(getpid(), isHandoff: true)
            suite.expect(tracker.apps == [20, 10] && tracker.currentRequest == nil,
                         "handing off through Bento is no use of Bento")
        }
        desktop { _ in
            let tracker = WindowUseTracker.shared
            tracker.startRecording(frontmostPID: 10)
            let request = tracker.currentRequest!
            tracker.recordSwitch(to: 2, pid: 20, from: 1, sourceRequest: request)
            tracker.confirmSwitchSource(7, replacing: 1, for: request)
            suite.expect(tracker.windows == [2, 7, 1],
                         "a source window named after the switch takes the place before the listed one")
            tracker.confirmSwitchSource(2, replacing: 1, for: request)
            suite.expect(tracker.windows == [2, 7, 1], "a source that was used later keeps its newer place")
        }
    }
}
