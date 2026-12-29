// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// Closing a window, travelling to one on another desktop, and hearing about
/// new titles: each asks an app for something and waits for its answer.
enum SwitcherWindowCloseTests {
    private typealias Change = (SwitcherDesktop) -> Void

    static func run(_ suite: TestSuite) {
        closeChecks(suite)
        supersededCloseChecks(suite)
        hopChecks(suite)
        arrivalPulseChecks(suite)
        titleChecks(suite)
        exclusiveFullscreenChecks(suite)
    }

    private static func item(_ desktop: SwitcherDesktop, _ id: CGWindowID, host: pid_t? = nil) -> SwitcherItem {
        let window = desktop[id]
        return .window(id: id, title: window.title, appName: "App", pid: host ?? window.owner,
                       windowOwnerPID: window.owner,
                       isOnScreen: window.isOnScreen, isAppHidden: desktop.apps[window.owner]?.isHidden ?? false,
                       isMinimized: window.isMinimized, isFullscreen: window.isFullscreen, frame: window.frame)
    }

    /// The presses, reveals and hides, without the focus pass of an activation.
    private static func steps(_ desktop: SwitcherDesktop) -> [String] {
        desktop.log.filter { line in
            ["AXPress", "AXFullScreen", "hide", "unhide", "front"].contains { line.hasPrefix($0) }
        }
    }

    // MARK: - Closing

    private static func hide(_ desktop: SwitcherDesktop) { desktop.apps[20]?.isHidden = true }
    private static func park(_ desktop: SwitcherDesktop) {
        desktop[3].spaces = [2]
        desktop[3].isOnScreen = false
    }

    private static func closeChecks(_ suite: TestSuite) {
        let press = "AXPress button 3"
        func closes(_ desktop: SwitcherDesktop) {
            desktop.onChange = { [unowned desktop] in if $0 == press { desktop.windows.removeAll { $0.id == 3 } } }
        }
        // `answers` is what the caller heard right away, then after everything ran.
        let cases: [(name: String, change: Change, log: [String], now: Bool?, later: Bool)] = [
            ("a window in reach", closes, [press], true, true),
            ("a window without a close button", { $0[3].isPublished = false }, [], false, false),
            ("a button that is switched off", { $0[3].minimizeButton = false }, [], false, false),
            ("a save dialog that holds the answer", { $0.refuses = { $0 == press } }, [press], true, true),
            ("a hidden app whose window closes", { hide($0); closes($0) }, [press], nil, true),
            ("a hidden app that keeps its window", hide, [press, "unhide 20", "front 3"], nil, true),
            ("a hidden app that shows its button once shown", { desktop in
                hide(desktop)
                desktop[3].isPublished = false
                desktop.onChange = { [unowned desktop] in
                    if $0 == "unhide 20" { desktop[3].isPublished = true }
                    if $0 == press { desktop.windows.removeAll { $0.id == 3 } }
                }
            }, ["unhide 20", press, "hide 20"], nil, true),
            ("a hidden app the user came to and left meanwhile", { desktop in
                hide(desktop)
                desktop[3].isPublished = false
                desktop.onChange = { [unowned desktop] in
                    if $0 == "unhide 20" {
                        desktop[3].isPublished = true
                        desktop.activate(20)
                        desktop.activate(10)
                    }
                    if $0 == press { desktop.windows.removeAll { $0.id == 3 } }
                }
            }, ["unhide 20", press], nil, true),
            ("a hidden app whose window never becomes reachable", { hide($0); $0[3].isPublished = false },
             ["unhide 20", "hide 20"], nil, false),
            ("a shown app with a save dialog is not hidden again", { desktop in
                hide(desktop)
                desktop[3].isPublished = false
                desktop.onChange = { [unowned desktop] in if $0 == "unhide 20" { desktop[3].isPublished = true } }
            }, ["unhide 20", press, "front 3"], nil, true),
            // Fullscreen switches the close button off until the window has left it.
            ("a fullscreen window", { desktop in
                desktop[3].isFullscreen = true
                desktop[3].minimizeButton = false
                desktop.onChange = { [unowned desktop] in
                    if $0.hasPrefix("AXFullScreen") { desktop[3].minimizeButton = true }
                    if $0 == press { desktop.windows.removeAll { $0.id == 3 } }
                }
            }, ["AXFullScreen=false of 3", press], nil, true),
            ("a fullscreen window whose button stays off", {
                $0[3].isFullscreen = true
                $0[3].minimizeButton = false
            }, ["AXFullScreen=false of 3"], nil, false),
            ("a window parked elsewhere that closes there", { park($0); closes($0) }, [press], nil, true),
        ]
        for test in cases {
            SwitcherActivationTests.desktop(test.change) { desktop in
                var answers: [Bool] = []
                WindowActivator.closeWindowIncludingHiddenState(item(desktop, 3)) { answers.append($0) }
                let now = answers.first
                desktop.advance(by: 5)
                suite.expect(steps(desktop) == test.log && now == test.now && answers == [test.later],
                             "closing \(test.name): \(steps(desktop)), \(now.map(String.init) ?? "waiting"), "
                                 + "\(answers)")
                let announced = zip(desktop.log, desktop.log.dropFirst()).filter { $0 == ("closing 20", press) }.count
                suite.expect(announced == test.log.filter { $0 == press }.count
                                && announced == desktop.log.filter { $0 == "closing 20" }.count,
                             "closing \(test.name): Auto Quit hears of each press right before it")
                suite.expect(WindowClose.pending == nil && !desktop.isObservingActivations,
                             "closing \(test.name) leaves nothing waiting")
            }
        }
        SwitcherActivationTests.desktop({ $0.addApp(21, "Helper", windows: [4]) }) { desktop in
            WindowActivator.closeWindowIncludingHiddenState(item(desktop, 4, host: 20)) { _ in }
            suite.expect(desktop.log == ["closing 20", "AXPress button 4"]
                            && desktop.reads.contains("AXWindows of app 21"),
                         "a hosted window is closed through the process that owns it")
            suite.expect(Set(desktop.timeouts.map(\.element)).isSuperset(of: ["app 21", "4", "button 4"])
                            && desktop.timeouts.allSatisfy { $0.seconds == 0.35 },
                         "the app, the window and its button each get a timeout of their own")
        }
        for (name, during, reveals) in [
            ("nothing else happens", { _ in }, true), ("another app came forward", { $0.activate(30) }, false),
            ("the user is in another window of the app", { $0.apps[10]?.focused = 5 }, false),
            ("the app came forward by itself", { $0.activate(20); $0.frontmost = 10 }, false),
            ("a newer switch", { _ in WindowActivator.supersedePendingActivations(for: 10) }, false),
            ("the window server gives no list", { _ in DesktopPort.current.windowList = { _, _ in nil } }, true),
            ("another app reuses the window's number", { $0[3].owner = 30 }, false),
        ] as [(String, Change, Bool)] {
            SwitcherActivationTests.desktop({ desktop in
                desktop.addApp(30, "Notes")
                hide(desktop)
            }) { desktop in
                var answers: [Bool] = []
                WindowActivator.closeWindowIncludingHiddenState(item(desktop, 3)) { answers.append($0) }
                during(desktop)
                desktop.advance(by: 2)
                suite.expect(steps(desktop).contains("front 3") == reveals && answers == [true],
                             "a hidden window that stays open is shown when \(name): \(reveals)")
            }
        }
    }

    private static func supersededCloseChecks(_ suite: TestSuite) {
        SwitcherActivationTests.desktop(hide) { desktop in
            var answers: [String] = []
            WindowActivator.closeWindowIncludingHiddenState(item(desktop, 3)) { answers.append("first \($0)") }
            WindowActivator.closeWindowIncludingHiddenState(item(desktop, 2)) { answers.append("second \($0)") }
            suite.expect(answers == ["first false"], "a new close ends the one before")
            desktop.windows.removeAll { $0.id == 2 }
            desktop.advance(by: 5)
            suite.expect(answers == ["first false", "second true"]
                         && steps(desktop) == ["AXPress button 3", "AXPress button 2"]
                            && !desktop.isObservingActivations,
                         "and only the new one finishes: \(answers), \(steps(desktop))")
        }
        // The completion of a finished close starts the next one, which may even finish at once.
        for finishesAtOnce in [false, true] {
            SwitcherActivationTests.desktop(hide) { desktop in
                var answers: [String] = []
                WindowActivator.closeWindowIncludingHiddenState(item(desktop, 3)) { [unowned desktop] in
                    answers.append("first \($0)")
                    if finishesAtOnce { desktop.apps[20]?.isHidden = false }
                    WindowActivator.closeWindowIncludingHiddenState(item(desktop, 2)) { answers.append("second \($0)") }
                }
                desktop.advance(by: 0.8)
                desktop.windows.removeAll { $0.id == 2 }
                desktop.advance(by: 5)
                suite.expect(answers == ["first true", "second true"] && !steps(desktop).contains("front 3")
                                && steps(desktop).filter { $0 == "AXPress button 2" }.count == 1,
                             "a close started by a completion, finishing at once \(finishesAtOnce), keeps the first "
                                 + "window away: "
                                 + "\(answers), \(steps(desktop))")
            }
        }
        // Cancelling a close can start a newer one from its completion.
        SwitcherActivationTests.desktop(hide) { desktop in
            var answers: [String] = []
            WindowActivator.closeWindowIncludingHiddenState(item(desktop, 3)) { [unowned desktop] in
                answers.append("first \($0)")
                WindowActivator.closeWindowIncludingHiddenState(item(desktop, 1)) { answers.append("newest \($0)") }
            }
            WindowActivator.closeWindowIncludingHiddenState(item(desktop, 2)) { answers.append("second \($0)") }
            suite.expect(answers == ["first false", "newest true", "second false"]
                            && !steps(desktop).contains("AXPress button 2"),
                         "a cancelled close's completion outranks the close that cancelled it: \(answers)")
        }
    }

    // MARK: - Travelling

    /// Window 3 waits on Space 3, two to the right, unless the case says otherwise.
    private static func hopChecks(_ suite: TestSuite) {
        func travels(to space: UInt64, on line: String) -> Change {
            { desktop in
                desktop.onChange = { [unowned desktop] in
                    guard $0 == line else { return }
                    desktop.displays[0].current = space
                    desktop.activate(20)
                }
            }
        }
        /// Each press moves one Space.
        let steps: Change = { desktop in
            desktop.onChange = { [unowned desktop] in
                guard $0.hasPrefix("press right") || $0.hasPrefix("press left") else { return }
                desktop.displays[0].current = $0 == "press right"
                    ? desktop.displays[0].current + 1 : desktop.displays[0].current - 1
            }
        }
        let alone = "activate 20", all = "activate 20 with all windows"
        let cases: [(name: String, change: Change, log: [String], arrives: Bool)] = [
            ("raising the window travels", { desktop in
                desktop.remoteElements = [0: 3]
                travels(to: 3, on: alone)(desktop)
            }, ["AXRaise 3", alone], true),
            ("activating an app with no window here travels", { desktop in
                desktop[2].spaces = [3]
                desktop[2].isOnScreen = false
                travels(to: 3, on: all)(desktop)
            }, [all], true),
            ("an app that is here too needs the arrow keys", steps, ["front 3", alone, "press right", "press right"],
             true),
            ("landing short goes on with the arrow keys", { desktop in
                desktop.remoteElements = [0: 3]
                desktop.onChange = { [unowned desktop] in
                    if $0 == alone { desktop.displays[0].current = 2 }
                    if $0 == "press right" { desktop.displays[0].current = 3 }
                }
            }, ["AXRaise 3", alone, "press right"], true),
            ("a raise that moves nothing falls back to the arrow keys", { desktop in
                desktop.remoteElements = [0: 3]
                steps(desktop)
            }, ["AXRaise 3", alone, "press right", "press right"], true),
            ("a target to the left", { desktop in
                desktop.displays = [([3, 1], 1)]
                desktop.onChange = { [unowned desktop] in if $0 == "press left" { desktop.displays[0].current = 3 } }
            }, ["front 3", alone, "press left"], true),
            ("a press that moves nothing ends the trip", { _ in }, ["front 3", alone, "press right"], false),
            ("shortcuts switched off", { $0.spaceShortcutsAreOn = false }, ["front 3", alone], false),
            ("a hidden app is shown first", { desktop in
                hide(desktop)
                steps(desktop)
            }, ["unhide 20", "front 3", alone, "press right", "press right"], true),
        ]
        func trip(_ desktop: SwitcherDesktop) -> [String] {
            desktop.log.filter { !$0.hasPrefix("AX") && !$0.hasPrefix("press 3") || $0 == "AXRaise 3" }
        }
        for test in cases {
            SwitcherActivationTests.desktop({ desktop in
                desktop[3].spaces = [3]
                desktop[3].isOnScreen = false
                desktop[3].isPublished = false
                test.change(desktop)
            }) { desktop in
                WindowActivator.activate(item(desktop, 3), retry: false)
                var arrived = false
                let onChange = desktop.onChange
                desktop.onChange = { [unowned desktop] in
                    onChange($0)
                    if desktop.displays[0].current == 3, !arrived {
                        arrived = true
                        desktop[3].isPublished = true
                    }
                }
                if desktop.displays[0].current == 3 { desktop[3].isPublished = true }
                desktop.advance(by: 6)
                suite.expect(Array(trip(desktop).prefix(test.log.count)) == test.log,
                             "\(test.name): \(trip(desktop))")
                suite.expect((desktop.displays[0].current == 3) == test.arrives
                                && desktop.log.contains("AXMainWindow=3 of app 20")
                                == (test.arrives || test.log.contains("AXRaise 3")),
                             "\(test.name): the window gets the keyboard on arrival, \(test.arrives)")
                suite.expect(!desktop.hasPendingWork, "\(test.name): the trip is over")
            }
        }
        // The arrow keys act on the display under the pointer.
        for movesPointer in [false, true] {
            SwitcherActivationTests.desktop({ desktop in
                desktop.displays = [([1, 2], 1), ([7, 8], 7)]
                desktop[3].spaces = [8]
                desktop[3].isOnScreen = false
                desktop[3].isPublished = false
                desktop.onChange = { [unowned desktop] in if $0 == "press right" { desktop.displays[1].current = 8 } }
            }) { desktop in
                WindowActivator.activate(item(desktop, 3), retry: false)
                desktop.advance(by: 0.01)
                let presses = desktop.log.filter { $0.hasPrefix("pointer") || $0 == "press right" }
                suite.expect(presses == ["pointer to 2880,540", "press right"],
                             "the pointer goes to the target's display: \(presses)")
                if movesPointer { desktop.pointer = CGPoint(x: 9, y: 9) }
                desktop.advance(by: 3)
                suite.expect(desktop.pointer == (movesPointer ? CGPoint(x: 9, y: 9) : CGPoint(x: 50, y: 50)),
                             "and returns unless the user moved it: \(desktop.pointer)")
            }
        }
        // A newer switch, or the window losing its turn, ends the trip.
        SwitcherActivationTests.desktop({ desktop in
            desktop[3].spaces = [3]
            desktop[3].isOnScreen = false
            steps(desktop)
        }) { desktop in
            WindowActivator.activate(item(desktop, 3), retry: false)
            WindowActivator.supersedePendingActivations(for: 10)
            desktop.clearLog()
            desktop.advance(by: 3)
            suite.expect(desktop.log.isEmpty, "a newer switch stops a trip: \(desktop.log)")
        }
    }

    /// The pulses after an arrival leave a window that has the focus alone, or
    /// they raise it over whatever the user opens next (issue #1733).
    private static func arrivalPulseChecks(_ suite: TestSuite) {
        let cases: [(name: String, owner: pid_t, change: Change, isRepeated: Bool)] = [
            ("its app is in front with the window focused", 20, { _ in }, false),
            ("another window of the app has the focus", 20, { $0.apps[20]?.focused = 2 }, true),
            ("the app names no focused window", 20, { $0.apps[20]?.focused = nil }, true),
            ("the source is in front", 20, { $0.frontmost = 10 }, true),
            ("nothing is in front", 20, { $0.frontmost = nil }, true),
            ("the window's Space is hidden again", 20, { $0.displays[0].current = 1 }, true),
            ("a helper owns the focused window in front", 21, { $0.frontmost = 21 }, false),
            ("the host is in front of its helper's window", 21, { _ in }, true),
        ]
        for test in cases {
            SwitcherActivationTests.desktop({ desktop in
                desktop.addApp(21, "Helper")
                desktop.apps[21]?.focused = 3
                desktop[3].owner = test.owner
                desktop[3].spaces = [3]
                desktop.remoteElements = [0: 3]
                desktop.onChange = { [unowned desktop] in if $0 == "activate 20" { desktop.displays[0].current = 3 } }
            }) { desktop in
                WindowActivator.activate(item(desktop, 3, host: 20), retry: false)
                var passes = 0
                while desktop.hasPendingWork {
                    desktop.advance(by: 0.05)
                    guard desktop.log.contains("front 3") else { continue }
                    // The next pulse finds the state the case is about.
                    passes += 1
                    desktop.apps[20]?.focused = 3
                    desktop.frontmost = 20
                    test.change(desktop)
                    desktop.clearLog()
                }
                suite.expect(passes == (test.isRepeated ? 3 : 1),
                             "after an arrival, when \(test.name), the window is focused \(passes) times")
            }
        }
    }

    // MARK: - Titles

    private static func titleChecks(_ suite: TestSuite) {
        let title = kAXTitleChangedNotification
        func watch(_ change: Change = { _ in },
                   _ body: (SwitcherDesktop, SwitcherWindowTitles, () -> [pid_t]) -> Void) {
            SwitcherActivationTests.desktop(change) { desktop in
                let titles = SwitcherWindowTitles()
                var changed: [pid_t] = []
                titles.onChange = { changed.append($0) }
                body(desktop, titles) { defer { changed = [] }; return changed.sorted() }
                titles.stop()
            }
        }
        func elements(_ desktop: SwitcherDesktop, _ ids: CGWindowID...) -> [CGWindowID: AXUIElement] {
            Dictionary(uniqueKeysWithValues: ids.map { ($0, desktop.element($0)) })
        }
        watch { desktop, titles, changed in
            titles.update(elements(desktop, 1, 2, 3))
            suite.expect(desktop.log.isEmpty, "watching starts off the main thread")
            desktop.settle()
            suite.expect(changed() == [10, 20], "a new watch reads each app once, for a rename it missed")
            desktop.notify(title, from: desktop.element(3))
            suite.expect(changed() == [20], "a renamed window reports its app")
            desktop.clearLog()
            titles.update(elements(desktop, 1, 2, 3))
            titles.refreshUnobserved(in: [item(desktop, 1), item(desktop, 3)])
            desktop.settle()
            suite.expect(desktop.log.isEmpty && changed().isEmpty,
                         "the same windows keep their watch without another request")
            titles.update(elements(desktop, 1, 3))
            desktop.settle()
            suite.expect(changed().isEmpty, "a window less needs no reread")
            titles.refreshUnobserved(in: [item(desktop, 2), .appOnly(appName: "Notes", pid: 30)])
            suite.expect(changed() == [20], "a window without a watch rereads its owner, an app without one needs none")
            titles.stop()
            desktop.notify(title, from: desktop.element(3))
            suite.expect(changed().isEmpty, "a stopped watch says nothing")
        }
        for (name, failures, tries, covered) in [("once", 1, 2, true), ("for good", 9, 2, false)] as [(String, Int, Int,
                                                                                                       Bool)] {
            watch({ desktop in
                var left = failures
                desktop.refuses = { line in
                    guard line == "observe AXTitleChanged of 3", left > 0 else { return false }
                    left -= 1
                    return true
                }
            }) { desktop, titles, changed in
                titles.update(elements(desktop, 2, 3))
                desktop.settle()
                suite.expect(desktop.log.filter { $0 == "observe AXTitleChanged of 3" }.count == tries
                             && changed() == [20],
                             "a window that fails \(name) is tried \(tries) times and does not reread in a loop")
                desktop.notify(title, from: desktop.element(2))
                suite.expect(changed() == [20], "its sibling's watch works though one failed \(name)")
                titles.refreshUnobserved(in: [item(desktop, 3)])
                suite.expect(changed() == (covered ? [] : [20]),
                             "each shortcut rereads only what no watch covers, failing \(name)")
            }
            var left = failures, made = 0
            watch({ _ in
                let make = AccessibilityPort.current.makeObserver
                AccessibilityPort.current.makeObserver = {
                    made += 1
                    left -= 1
                    return left >= 0 ? (.cannotComplete, nil) : make($0, $1)
                }
            }) { desktop, titles, changed in
                titles.update(elements(desktop, 3))
                desktop.settle()
                suite.expect(made == tries && changed() == (covered ? [20] : []),
                             "an observer that fails \(name) is made \(tries) times")
            }
        }
        watch { desktop, titles, changed in
            titles.update(elements(desktop, 3))
            titles.refreshUnobserved(in: [item(desktop, 3)])
            suite.expect(changed() == [20], "a watch on its way does not count yet")
            titles.stop()
            desktop.settle()
            suite.expect(desktop.log.isEmpty && changed().isEmpty, "work still queued at a stop asks nothing")
            titles.update(elements(desktop, 3))
            desktop.heldLanes = [.main]
            desktop.settle()
            titles.stop()
            titles.update(elements(desktop, 2))
            desktop.heldLanes = []
            desktop.settle()
            desktop.notify(title, from: desktop.element(3))
            suite.expect(changed() == [20], "a watch that finishes after a stop cannot join the new one")
        }
    }

    // MARK: - Games that own the display

    private static func exclusiveFullscreenChecks(_ suite: TestSuite) {
        typealias Watch = SwitcherExclusiveFullscreenWatch
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982), second = CGRect(x: 1512, y: 0, width: 1920,
                                                                                   height: 1080)
        let shield = 2_147_483_628, panel = NSWindow.Level.statusBar.rawValue
        let cases: [(name: String, owner: pid_t, layer: Int, bounds: CGRect, alpha: Double, covers: Bool)] = [
            ("a game at the shielding level", 5, shield, screen, 1, true),
            ("the panel's own level, a point off at each edge", 5, panel, screen.insetBy(dx: 1, dy: 1), 1, true),
            ("a second display alone", 5, shield, second, 1, true), ("an ordinary fullscreen window", 5, 0, screen, 1,
                                                                     false),
            ("a level below the panel", 5, panel - 1, screen, 1, false),
            ("a tooltip", 5, shield, CGRect(x: 0, y: 0, width: 300, height: 40), 1, false),
            ("another app's window", 6, shield, screen, 1, false), ("an invisible window", 5, shield, screen, 0, false),
        ]
        for test in cases {
            let windows = [NotchAppFullscreen.WindowInfo(number: 1, ownerPID: test.owner, layer: test.layer,
                                                         alpha: test.alpha,
                                                         bounds: test.bounds)]
            suite.expect(Watch.raisesFullscreen(windows: windows, frontmostPID: 5, ownPID: 1,
                                                displays: [screen, second]) == test.covers,
                         "\(test.name) hands Command-Tab back: \(test.covers)")
            suite.expect(Watch.raisesFullscreen(windows: windows, frontmostPID: 5, ownPID: 5,
                                                displays: [screen]) == false,
                         "Bento's own \(test.name) never does")
        }
        for (windows, pid, displays) in [(nil, 5, [screen]), ([], nil, [screen]), ([], 5, []), ([], 5, [.infinite]),
                                         ([], 5, [screen, .zero])] as [([NotchAppFullscreen.WindowInfo]?, pid_t?,
                                                                        [CGRect])] {
            suite.expect(Watch.raisesFullscreen(windows: windows, frontmostPID: pid, ownPID: 1,
                                                displays: displays) == nil,
                         "an incomplete answer decides nothing")
        }

        var frontmost: pid_t? = 5
        var reads: [(pid: pid_t, answer: (Bool?) -> Void)] = []
        var seen: [Bool] = []
        let watch = Watch(frontmostPID: { frontmost }, read: { reads.append(($0, $1)) },
                          onObservation: { seen.append($0) })
        watch.refresh()
        suite.expect(reads.isEmpty, "a watch that never started reads nothing")
        watch.start()
        watch.refresh()
        suite.expect(reads.map(\.pid) == [5], "one read at a time")
        reads.removeFirst().answer(true)
        watch.refresh()
        reads.removeFirst().answer(nil)
        suite.expect(seen == [true] && reads.isEmpty,
                     "a poll notices a game, and an unclear answer keeps the last decision")
        frontmost = nil
        watch.refresh()
        suite.expect(reads.isEmpty, "without a front app nothing is read")
        frontmost = 5
        watch.refresh()
        frontmost = 6
        reads.removeFirst().answer(true)
        suite.expect(seen == [true] && reads.map(\.pid) == [6], "a late answer about another app starts a fresh read")
        for _ in 0..<3 { watch.refresh(environmentChanged: true) }
        reads.removeFirst().answer(true)
        suite.expect(seen == [true] && reads.map(\.pid) == [6],
                     "a burst of changes asks once more, even for the same app")
        reads.removeFirst().answer(false)
        suite.expect(seen == [true, false], "and only the new answer counts")
        watch.refresh()
        watch.stop()
        watch.start()
        reads.removeFirst().answer(true)
        suite.expect(seen == [true, false] && reads.count == 1, "a read from before a restart is thrown away")
        watch.stop()
        reads.removeFirst().answer(true)
        watch.refresh()
        suite.expect(seen == [true, false] && reads.isEmpty, "a stopped watch ignores its last answer")
    }
}
