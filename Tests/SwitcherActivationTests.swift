// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// What bringing a window forward asks of the window server and of the app, in order.
enum SwitcherActivationTests {
    typealias Change = (SwitcherDesktop) -> Void

    static func run(_ suite: TestSuite) {
        firstPassChecks(suite)
        supersedingChecks(suite)
        restoreObserverChecks(suite)
        retryChecks(suite)
        sourceChecks(suite)
        minimizeRestoreChecks(suite)
        minimizePromotionChecks(suite)
        minimizedStateChecks(suite)
        hopChecks(suite)
        focusWithoutRaiseChecks(suite)
    }

    /// Editor (10) shows window 1 in front of Browser (20) with windows 2 and 3.
    static func desktop(_ change: Change = { _ in }, _ body: (SwitcherDesktop) -> Void) {
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [1])
            desktop.addApp(20, "Browser", windows: [2, 3])
            desktop.frontmost = 10
            desktop.apps[10]?.focused = 1
            desktop.apps[20]?.focused = 2
            change(desktop)
            body(desktop)
        }
    }

    private static let editor = WindowActivator.Source(pid: 10, windowID: 1)

    private static func item(_ desktop: SwitcherDesktop, _ id: CGWindowID, host: pid_t? = nil) -> SwitcherItem {
        let window = desktop[id]
        return .window(id: id, title: window.title, appName: "App", pid: host ?? window.owner,
                       windowOwnerPID: window.owner,
                       isOnScreen: window.isOnScreen, isMinimized: window.isMinimized,
                       isFullscreen: window.isFullscreen,
                       frame: window.frame)
    }

    /// What was asked for, without the observers.
    private static func requests(_ desktop: SwitcherDesktop) -> [String] {
        desktop.log.filter { !$0.hasPrefix("observe") }
    }

    private static func prepared(_ id: CGWindowID, _ pid: pid_t = 20) -> [String] {
        ["AXMainWindow=\(id) of app \(pid)", "AXFocusedWindow=\(id) of app \(pid)", "AXMain=true of \(id)",
         "AXFocused=true of \(id)", "AXRaise \(id)"]
    }

    private static func focused(_ id: CGWindowID, _ pid: pid_t = 20) -> [String] {
        ["AXMainWindow=\(id) of app \(pid)", "AXFocusedWindow=\(id) of app \(pid)", "AXRaise \(id)",
         "AXMain=true of \(id)", "AXFocused=true of \(id)"]
    }

    // MARK: - The first pass

    private static func firstPassChecks(_ suite: TestSuite) {
        let front = ["front 3", "press 3"]
        let fallback = ["activate 20"]
        let cases: [(name: String, change: Change, log: [String])] = [
            ("a window comes forward alone", { _ in }, prepared(3) + front + focused(3)),
            ("a refused front request", { $0.refuses = { $0 == "front 3" } },
             prepared(3) + ["front 3"] + fallback + focused(3)),
            ("a refused press", { $0.refuses = { $0 == "press 3" } }, prepared(3) + front + fallback + focused(3)),
            ("no way to send events", { _ in DesktopPort.current.post = nil }, prepared(3) + fallback + focused(3)),
            ("no front request", { _ in DesktopPort.current.setFront = nil }, prepared(3) + fallback + focused(3)),
            ("a process without an identity", { _ in DesktopPort.current.process = { _ in nil } },
             prepared(3) + fallback + focused(3)),
            ("a window Accessibility lost", { $0[3].isPublished = false }, front + fallback),
            ("a refused raise", { $0.refuses = { $0 == "AXRaise 3" } }, prepared(3) + front + focused(3) + fallback),
            ("a hidden app is shown first", { $0.apps[20]?.isHidden = true },
             ["unhide 20"] + prepared(3) + front + focused(3)),
            ("Wine captures the mouse, so it gets no press",
             { $0.apps[20]?.executablePath = "/opt/wine/bin/wine64-preloader" },
             prepared(3) + ["front 3"] + focused(3)),
            ("Wine known by its process name alone", {
                $0.apps[20]?.name = "wine64-preloader"
                DesktopPort.current.post = nil
            },
             prepared(3) + ["front 3"] + focused(3)),
            ("a refused Wine request", {
                $0.apps[20]?.executablePath = "/opt/wine/bin/wine64-preloader"
                $0.refuses = { $0 == "front 3" }
            }, prepared(3) + ["front 3"] + fallback + focused(3)),
            ("without Accessibility", { $0.isTrusted = false }, front + fallback),
            ("an app that is gone", { $0.apps[20] = nil }, []),
        ]
        for test in cases {
            desktop { desktop in
                let target = item(desktop, 3)
                test.change(desktop)
                WindowActivator.activate(target, retry: false)
                let before = requests(desktop)
                desktop.settle()
                suite.expect(requests(desktop) == test.log, "\(test.name): \(requests(desktop))")
                suite.expect(before.filter { $0 == "AXRaise 3" }.count <= 1,
                             "\(test.name): the pass that can wait on the app runs off main")
            }
        }
        desktop { desktop in
            WindowActivator.activate(item(desktop, 3), retry: false)
            let press = desktop.posted.first ?? []
            suite.expect(desktop.posted.count == 1 && press.count == 0x100 && press[0x04] == 0xf8 && press[0x08] == 1
                            && press[0x3a] == 0x10,
                         "the event that makes the window key is a lone press")
            let point = press.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0x20, as: CGPoint.self) }
            suite.expect(point.x > 100_000 && point.y > 100_000, "the press lands far outside any window")
        }
        // A helper renders the browser's window: its host's menus come first.
        desktop { desktop in
            desktop.addApp(21, "Helper", windows: [4])
            WindowActivator.activate(item(desktop, 4, host: 20), retry: false)
            desktop.settle()
            suite.expect(requests(desktop) == prepared(4, 21) + ["activate 20", "front 4", "press 4"] + focused(4, 21),
                         "a hosted window activates its host before its own process: \(requests(desktop))")
        }
        desktop { desktop in
            desktop.addApp(21, "Helper", windows: [4, 5])
            WindowActivator.activate(item(desktop, 4, host: 20), source: editor)
            desktop.settle()
            desktop.frontmost = 21
            desktop.apps[21]?.focused = 5
            desktop.clearLog()
            desktop.advance(by: 1)
            suite.expect(requests(desktop).contains("front 4"),
                         "a helper in front with another of its windows still gets a second pass")
        }
        // Recovery belongs to the app only while it is still in front.
        for (name, frontmost, recovers) in [("another app", 10, false), ("another process of the app", 22, true),
                                            ("nothing", nil, false)] as [(String, pid_t?, Bool)] {
            desktop { desktop in
                desktop.addApp(22, "Browser")
                desktop.refuses = { $0 == "AXRaise 3" }
                desktop.heldLanes = [.main]
                WindowActivator.activate(item(desktop, 3), retry: false)
                desktop.settle()
                desktop.frontmost = frontmost
                desktop.heldLanes = []
                desktop.settle()
                suite.expect(desktop.log.contains("activate 20") == recovers,
                             "a failed raise activates the app with \(name) in front: \(recovers)")
            }
        }
        desktop { desktop in
            WindowActivator.activate(.appOnly(appName: "Browser", pid: 20))
            desktop.advance(by: 1)
            suite.expect(requests(desktop) == ["activate 20 with all windows", "reopen 20"],
                         "an app chosen without a window brings all of its windows once")
        }
        // Leaving fullscreen can swallow the activation of a whole app.
        for (name, during, repeats) in [("while the source is still in front", { $0.frontmost = 10 }, 3),
                                        ("until the user moves on", { $0.activate(30) }, 0),
                                        ("until the user returns to the source", {
                                            $0.activate(20)
                                            $0.advance(by: 0.2)
                                            $0.activate(10)
                                        }, 1),
                                        ("until a newer switch",
                                         { _ in WindowActivator.supersedePendingActivations(for: 10) }, 0)]
            as [(String, Change, Int)] {
            desktop({ $0.addApp(30, "Notes") }) { desktop in
                desktop.refuses = { $0.hasPrefix("activate 20") }
                WindowActivator.activate(.appOnly(appName: "Browser", pid: 20),
                                         source: .init(pid: 10, windowID: 1, wasFullscreen: true))
                desktop.clearLog()
                during(desktop)
                desktop.advance(by: 1)
                suite.expect(desktop.log == Array(repeating: "activate 20 with all windows", count: repeats)
                                && !desktop.isObservingActivations,
                             "an app activation out of fullscreen repeats \(name): \(desktop.log)")
            }
        }
    }

    // MARK: - Moving on

    private static func key(from pid: pid_t = 999, after delay: TimeInterval = 1,
                            type: CGEventType = .keyDown) -> NSEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!
        event.type = type
        event.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(pid))
        event.timestamp = CGEventTimestamp((ProcessInfo.processInfo.systemUptime + delay) * 1_000_000_000)
        return NSEvent(cgEvent: event)!
    }

    private static func supersedingChecks(_ suite: TestSuite) {
        // Whatever the pass is doing, the write in progress is the last one.
        let steps = ["AXMinimized of 3", "AXMainWindow=3 of app 20", "AXFocusedWindow=3 of app 20", "AXRaise 3",
                     "AXMain=true of 3"]
        for step in steps {
            for (name, moveOn) in [("a newer switch", { _ in WindowActivator.supersedePendingActivations(for: 10) }),
                                   ("a key press", { $0.send(key()) })] as [(String, Change)] {
                desktop { desktop in
                    WindowActivator.activate(item(desktop, 3), retry: false)
                    desktop.clearLog()
                    let stop: (String) -> Void = { [unowned desktop] in if $0 == step { moveOn(desktop) } }
                    desktop.onRead = stop
                    desktop.onChange = stop
                    desktop.settle()
                    let done = steps.firstIndex(of: step)!
                    suite.expect(requests(desktop) == Array(focused(3).prefix(done)),
                                 "\(name) during \(step) ends the pass there: \(requests(desktop))")
                }
            }
        }
        for (name, event, ends) in [("typing", key(), true), ("the event that chose the window", key(after: -1), false),
                                    ("Bento's own travel keys", key(from: getpid()), false)]
            as [(String, NSEvent, Bool)] {
            desktop { desktop in
                WindowActivator.activate(item(desktop, 3))
                desktop.clearLog()
                suite.expect(desktop.isMonitoringInput, "a pending activation watches for input")
                desktop.send(event)
                desktop.advance(by: 1)
                suite.expect(requests(desktop).isEmpty == ends, "\(name) ends the pending focus: \(ends)")
                suite.expect(!desktop.isMonitoringInput, "\(name): the last pass stops watching")
            }
        }
    }

    /// Watching for the window to leave the Dock is one more request that the
    /// app may refuse, or answer after the user moved on.
    private static func restoreObserverChecks(_ suite: TestSuite) {
        let watch = "observe AXWindowDeminiaturized of 3", watched = "observed AXWindowDeminiaturized of 3"
        for (step, refused) in [("observer for 20", false), ("observer for 20", true), (watch, false), (watch, true)] {
            for (name, moveOn) in [("no interruption", nil),
                                   ("a newer switch", { _ in WindowActivator.supersedePendingActivations(for: 10) }),
                                   ("a key press", { $0.send(key()) })] as [(String, Change?)] {
                desktop({ $0[3].isMinimized = true }) { desktop in
                    if refused { desktop.refuses = { $0 == step } }
                    WindowActivator.activate(item(desktop, 3), retry: false)
                    desktop.clearLog()
                    desktop.onChange = { [unowned desktop] in if $0 == step { moveOn?(desktop) } }
                    desktop.settle()
                    let test = "\(name) while \(step) is \(refused ? "refused" : "answered")"
                    suite.expect(requests(desktop) == (moveOn == nil ? ["AXMinimized=false of 3"] + focused(3) : []),
                                 "\(test) \(moveOn == nil ? "still restores" : "never restores") the window: "
                                     + "\(requests(desktop))")
                    suite.expect(desktop.log.contains(watched) == (desktop.log.contains(watch) && !refused)
                                    && desktop.observed.isEmpty,
                                 "\(test): only a watch that began is ended: \(desktop.log)")
                }
            }
        }
    }

    // MARK: - Repeats

    /// A window that leaves the Dock takes a while, and another app may show in between.
    private static func minimizedRetryChecks(_ suite: TestSuite) {
        func retry(from source: pid_t?, minimized: Bool = true, known: Set<CGWindowID> = []) -> WindowFocusRetry {
            WindowFocusRetry(.init(windowID: 3, appPID: 20, ownerPID: 20), sourcePID: source,
                             startedMinimized: minimized, wasRestored: false, knownWindowIDs: known)
        }
        for (name, source, front, states, continues) in [
            ("still in the Dock", 10, 20, [true, true], true),
            ("still in the Dock behind an unknown app", nil, 30, [true], true),
            ("still in the Dock when the user went elsewhere", 10, 30, [true], false),
            ("back, behind an unknown app", nil, 30, [false], false),
            ("back", 10, 20, [true, false, false], true),
            ("back and minimized again", 10, 20, [true, false, true], false),
            ("without an answer and still in the Dock", 10, 20, [nil, true], true),
        ] as [(String, pid_t?, pid_t, [Bool?], Bool)] {
            let retry = retry(from: source)
            let answers = states.map { retry.shouldContinue(.init(isMinimized: $0), frontmost: front) }
            suite.expect(answers.dropLast().allSatisfy { $0 } && answers.last == continues,
                         "a restored window that is \(name) is \(continues ? "still" : "no longer") asked for: "
                             + "\(answers)")
        }
        suite.expect(!retry(from: 10, minimized: false).shouldContinue(.init(isMinimized: true), frontmost: 20),
                     "a window that was never in the Dock and is there now is left there")
        for (known, seen, front, asks) in [([], [3, 9], 20, false), ([5], [3, 5], 20, false), ([5], [3, 9], 20, true),
                                           ([5], [3, 9], 10, false)]
            as [(Set<CGWindowID>, Set<CGWindowID>, pid_t, Bool)] {
            let retry = retry(from: 10, known: known)
            suite.expect(retry.needsFocusedWindow(.init(windowIDs: seen), frontmost: front) == asks,
                         "only a window new to the app in front makes its focus worth asking for: \(known), \(seen)")
        }
    }

    private static func retryChecks(_ suite: TestSuite) {
        /// Raising is what a second pass does; the app may need it when it missed the first.
        let cases: [(name: String, change: Change, isRepeated: Bool)] = [
            ("the app reports another of its windows", { $0.apps[20]?.focused = 2 }, true),
            ("the app names no focused window", { $0.apps[20]?.focused = nil }, true),
            ("the window has the keyboard", { _ in }, false),
            ("the source is still in front", { $0.frontmost = 10 }, true),
            ("nothing is in front", { $0.frontmost = nil }, true),
            ("another app is in front", { $0.frontmost = 30 }, false),
            ("the user minimized it", { $0.frontmost = 10; $0[3].isMinimized = true }, false),
            ("a dialog opened and took the keyboard", {
                $0.windows.insert(.init(id: 9, owner: 20, title: "Save"), at: 0)
                $0.apps[20]?.focused = 9
            }, false),
            ("a panel that was there before has the keyboard", { $0.apps[20]?.focused = 5 }, true),
            ("the app quit", { $0.apps[20] = nil }, false),
        ]
        for remembers in [false, true] {
            for test in cases {
                desktop { desktop in
                    desktop.addApp(30, "Notes")
                    desktop.windows.append(.init(id: 5, owner: 20, layer: 3, subrole: kAXFloatingWindowSubrole))
                    let snapshot = remembers
                        ? SwitcherWindowServerSnapshot(DesktopPort.current.windows(.optionAll)) : nil
                    WindowActivator.activate(item(desktop, 3), source: editor, windowServerSnapshot: snapshot)
                    desktop.settle()
                    test.change(desktop)
                    desktop.clearLog()
                    desktop.advance(by: 0.11)
                    let early = requests(desktop)
                    desktop.advance(by: 1)
                    suite.expect(early.isEmpty && requests(desktop).contains("front 3") == test.isRepeated,
                                 "a second pass when \(test.name), snapshot \(remembers): \(test.isRepeated)")
                }
            }
        }
        minimizedRetryChecks(suite)
        // The user leaves while the app is slow to name its focused window.
        desktop { desktop in
            desktop.addApp(30, "Notes")
            WindowActivator.activate(item(desktop, 3), source: editor)
            desktop.settle()
            desktop.windows.insert(.init(id: 9, owner: 20), at: 0)
            desktop.apps[20]?.focused = 2
            desktop.clearLog()
            desktop.onRead = { [unowned desktop] in if $0 == "AXFocusedWindow of app 20" { desktop.frontmost = 30 } }
            desktop.advance(by: 1)
            let stoodDown = requests(desktop)
            desktop.frontmost = 10
            desktop.advance(by: 1)
            suite.expect(stoodDown.isEmpty && requests(desktop).isEmpty,
                         "a late answer cannot bring back a window the user left")
        }
        // Fullscreen animates, so its passes run at three times and never stop at the first success.
        desktop { desktop in
            var source = editor
            source.wasFullscreen = true
            WindowActivator.activate(item(desktop, 3), source: source)
            desktop.settle()
            var times: [Int] = []
            let start = desktop.clock
            desktop.onChange = { [unowned desktop] in
                if $0 == "front 3" { times.append(Int(((desktop.clock - start) * 100).rounded())) }
            }
            desktop.advance(by: 2)
            suite.expect(times == [18, 38, 68], "a switch out of fullscreen repeats while macOS animates: \(times)")
        }
        // A window in the Dock is restored by the focus pass, once its app is in front.
        desktop { desktop in
            desktop[3].isMinimized = true
            WindowActivator.activate(item(desktop, 3), retry: false)
            desktop.settle()
            suite.expect(requests(desktop) == ["front 3", "press 3", "AXMinimized=false of 3"] + focused(3),
                         "a minimized window comes forward and then leaves the Dock: \(requests(desktop))")
        }
        desktop { desktop in
            desktop[3].isMinimized = true
            desktop.onChange = { [unowned desktop] in if $0 == "front 3" { desktop.apps[20]?.focused = 3 } }
            WindowActivator.activate(item(desktop, 3), retry: false)
            desktop.settle()
            suite.expect(requests(desktop).last == "AXMinimized=false of 3",
                         "a window that returns with the keyboard is left alone")
        }
        desktop { desktop in
            desktop[3].isMinimized = true
            desktop.announcesRestores = false
            AccessibilityPort.current.uptime = { [unowned desktop] in desktop.clock += 0.05; return desktop.clock }
            WindowActivator.activate(item(desktop, 3), retry: false)
            desktop.settle()
            suite.expect(requests(desktop).suffix(6) == ["AXMinimized=false of 3"] + focused(3),
                         "an app that never says its window is back is focused anyway: \(requests(desktop))")
        }
    }

    // MARK: - The window switched from

    private static func sourceChecks(_ suite: TestSuite) {
        let cases: [(name: String, change: Change, source: WindowActivator.Source, log: [String], staged: Bool)] = [
            ("the source goes behind the target", { _ in }, editor, ["AXRaise 1", "AXRaise 3"] + prepared(3).dropLast(),
             true),
            ("a target already in front is not covered", { $0.frontmost = 20 }, editor,
             ["AXRaise 3"] + prepared(3).dropLast(), true),
            ("a target with the keyboard needs nothing", {
                $0.frontmost = 20
                $0.apps[20]?.focused = 3
                $0.windows.sort { a, _ in a.id == 3 }
            }, editor, [], true),
            ("a source on another desktop", { $0[1].spaces = [2] }, editor, [], false),
            ("a target on another desktop", { $0[3].spaces = [2] }, editor, [], false),
            ("without Accessibility", { $0.isTrusted = false }, editor, [], false),
            ("a source without a window", { _ in }, .init(pid: 10), [], false),
            ("a source of the same app", { _ in }, .init(pid: 20, windowID: 2), [], false),
            ("Bento's own editor", { _ in }, .init(pid: WindowActivator.ownPID, windowID: 1, windowOwnerPID: 10), [],
             false),
            ("a minimized source", { $0[1].isMinimized = true }, editor, [], false),
            ("a source that cannot be found", { $0[1].isPublished = false; $0.apps[10]?.focused = nil }, editor, [],
             false),
            ("a target that cannot be found", { $0[3].isPublished = false }, editor, [], false),
            ("a source that refuses", { $0.refuses = { $0 == "AXRaise 1" } }, editor,
             ["AXRaise 1", "AXRaise 3"] + prepared(3).dropLast(), false),
        ]
        for test in cases {
            desktop(test.change) { desktop in
                desktop.remoteElements = [0: 1, 1: 3]
                let target = WindowActivator.Target(windowID: 3, appPID: 20, ownerPID: 20)
                let staged = WindowActivator.stageSource(test.source, behind: target) {
                    true
                }
                suite.expect(desktop.log == test.log && staged == test.staged && desktop.tokens.isEmpty,
                             "\(test.name): \(desktop.log), staged \(staged)")
            }
        }
        // Staging twice would raise the source over a target that still settles.
        for (name, frontmost, change, stagings) in [
            ("the target stays in front", 20, { _ in }, 0), ("the source is in front again", 10, { _ in }, 1),
            ("nothing is in front", nil, { _ in }, 1),
            ("the first staging was not confirmed", 20, { $0.refuses = { $0 == "AXFocusedWindow=3 of app 20" } }, 1),
            ("the source was minimized", 20, { $0[1].isMinimized = true }, 1),
        ] as [(String, pid_t?, Change, Int)] {
            desktop(change) { desktop in
                desktop.heldLanes = [.writes]
                WindowActivator.activate(item(desktop, 3), source: editor)
                desktop.apps[20]?.focused = 2
                desktop.heldLanes = []
                desktop.settle()
                desktop[1].isMinimized = false
                desktop.frontmost = frontmost
                desktop.apps[20]?.focused = 2
                desktop.clearLog()
                desktop.advance(by: 1)
                suite.expect(desktop.log.contains("front 3")
                                && desktop.reads.filter { $0 == "AXMinimized of 1" }.count == stagings,
                             "a second pass stages the source again when \(name): \(stagings)")
            }
        }
        desktop { desktop in
            WindowActivator.activate(item(desktop, 3), retry: false, source: editor)
            suite.expect(!desktop.log.contains("AXRaise 1"), "staging waits for its own lane")
            WindowActivator.supersedePendingActivations(for: 10)
            desktop.clearLog()
            desktop.settle()
            suite.expect(desktop.log.isEmpty && desktop.reads.isEmpty,
                         "a newer switch cancels staging before it asks anything")
        }
    }

    /// Minimizing the window a switch brought forward returns to the window it came from.
    private static func minimizeRestoreChecks(_ suite: TestSuite) {
        let returned = prepared(1, 10) + ["front 1", "press 1"]
        let cases: [(name: String, source: WindowActivator.Source, during: Change, log: [String])] = [
            ("the source window returns alone", editor, { _ in }, returned),
            ("a source without a window raises no other", .init(pid: 10), { _ in }, ["activate 10"]),
            ("a hidden source is shown first", editor, { $0.apps[10]?.isHidden = true }, ["unhide 10"] + returned),
            ("a source that quit", editor, { $0.apps[10] = nil }, []),
            ("a newer switch", editor, { _ in WindowActivator.supersedePendingActivations(for: 20) }, []),
            ("the source is already in front", editor, { $0.frontmost = 10 }, []),
            ("the user went to another app", editor, { $0.activate(30) }, []),
        ]
        for test in cases {
            desktop({ $0.addApp(30, "Notes") }) { desktop in
                WindowActivator.activate(item(desktop, 3), retry: false, source: test.source)
                desktop.settle()
                desktop.clearLog()
                test.during(desktop)
                desktop[3].isMinimized = true
                desktop.notify(kAXWindowMiniaturizedNotification, from: desktop.element(3))
                desktop.settle()
                suite.expect(Array(requests(desktop).prefix(max(1, test.log.count))) == test.log,
                             "minimizing the target, \(test.name): \(requests(desktop))")
                desktop.advance(by: 2)
                suite.expect(!desktop.isObservingActivations, "\(test.name): nothing is watched afterwards")
            }
        }
        desktop { desktop in
            desktop.refuses = { $0.hasPrefix("observe AXWindowMiniaturized") }
            WindowActivator.activate(item(desktop, 3), retry: false, source: editor)
            suite.expect(!desktop.isObservingActivations && desktop.observed.isEmpty,
                         "an app that refuses the observer is left alone")
        }
    }

    /// The Dock animation lasts a while, and the system promotes a window of its own choice during it.
    private static func minimizePromotionChecks(_ suite: TestSuite) {
        let returned = prepared(1, 10) + ["front 1", "press 1"]
        let minimize = "AXPressed", focus = kAXFocusedWindowChangedNotification, done
            = kAXWindowMiniaturizedNotification
        func minimized(_ desktop: SwitcherDesktop) { desktop[3].isMinimized = true }
        /// The system shows window 2, the target's sibling, instead.
        func promoted(_ desktop: SwitcherDesktop) { desktop.apps[20]?.focused = 2 }
        let cases: [(name: String, steps: [(notification: String, change: Change)], asks: Int, isWatching: Bool)] = [
            ("the button is pressed", [(minimize, minimized)], 1, true),
            ("the button is pressed and the window stays", [(minimize, { _ in })], 0, true),
            ("another window takes the focus first", [(minimize, promoted)], 1, true),
            ("the focus moves without a minimize", [(focus, promoted)], 0, true),
            ("the focus moves after the press", [(minimize, { _ in }), (focus, promoted)], 1, false),
            ("the user is elsewhere when the focus moves",
             [(minimize, { _ in }), (focus, { minimized($0); $0.frontmost = 30 })], 0, true),
            ("the system shows another app meanwhile",
             [(minimize, { _ in }), ("", { minimized($0); $0.activate(30) })], 1, true),
            ("the focus moves once it is minimized", [(done, minimized), (focus, promoted)], 2, false),
            ("it is minimized twice", [(done, minimized), (done, { _ in })], 1, true),
            ("another app comes forward", [("", { $0.activate(30) })], 0, false),
            ("another process of the target's app comes forward", [("", { $0.activate(21) })], 0, true),
            ("Bento comes forward", [("", { $0.activate(WindowActivator.ownPID) })], 0, true),
        ]
        for test in cases {
            desktop({
                $0.addApp(30, "Notes")
                $0.addApp(21, "Browser")
            }) { desktop in
                WindowActivator.activate(item(desktop, 3), retry: false, source: editor)
                desktop.settle()
                desktop.apps[20]?.focused = 3
                desktop.clearLog()
                // The source never comes forward by itself here, so each request shows.
                desktop.refuses = { $0.hasPrefix("front") || $0.hasPrefix("activate") }
                for (notification, change) in test.steps {
                    change(desktop)
                    guard !notification.isEmpty else { continue }
                    let source = [minimize: desktop.button(3), done: desktop.element(3)][notification]
                        ?? AXUIElementCreateApplication(20)
                    desktop.notify(notification, from: source)
                    desktop.settle()
                }
                let asked = requests(desktop).filter { $0 == "front 1" }.count
                suite.expect(asked == test.asks && desktop.isObservingActivations == test.isWatching,
                             "minimizing after a switch, \(test.name): asked \(asked) times, "
                                 + "\(desktop.isObservingActivations ? "still" : "no longer") watching")
                desktop.advance(by: 2)
                if [minimize, done].contains(test.steps[0].notification) {
                    suite.expect(!desktop.isObservingActivations, "\(test.name): the watch ends with the animation")
                }
            }
        }
    }

    // MARK: - Minimized or not

    private static func minimizedStateChecks(_ suite: TestSuite) {
        // The list can be stale; the window server's tags decide, then the app.
        let cases: [(name: String, change: Change, isMinimized: Bool)] = [
            ("the window server says so", { $0[3].isMinimized = true }, true),
            ("the window server says it is restored", { $0[3].axTitle = "" }, false),
            ("the app says so without tags", {
                $0[3].isMinimized = true
                DesktopPort.current.details = { _ in nil }
            }, true),
            ("nobody says, so the list does", {
                $0.isTrusted = false
                DesktopPort.current.details = { _ in nil }
            }, true),
        ]
        for test in cases {
            desktop { desktop in
                var listed = item(desktop, 3)
                listed.isMinimized = test.name.hasPrefix("nobody")
                test.change(desktop)
                WindowActivator.activate(listed, retry: false)
                suite.expect(desktop.log.contains("AXRaise 3") != test.isMinimized || !desktop.isTrusted,
                             "a minimized window is not prepared early: \(test.name)")
            }
        }
        desktop { desktop in
            suite.expect(WindowActivator.windowMinimizedState(windowID: 3, pid: 20) == false,
                         "a window answers for itself")
            desktop[3].errors[kAXMinimizedAttribute] = .cannotComplete
            suite.expect(WindowActivator.windowMinimizedState(windowID: 3, pid: 20) == nil
                            && WindowActivator.windowMinimizedState(windowID: 8, pid: 20) == nil,
                         "a state the app cannot give stays unknown")
            desktop.isTrusted = false
            desktop.clearLog()
            suite.expect(WindowActivator.windowMinimizedState(windowID: 2, pid: 20) == nil && desktop.reads.isEmpty,
                         "without Accessibility it stays unknown and nothing is asked")
        }
        // Minimizing: the attribute first, then the button of an app that ignores it.
        for (name, change, minimized, log, accepted) in [
            ("minimize", { _ in }, true, ["AXMinimized=true of 3"], true),
            ("already minimized", { $0[3].isMinimized = true }, true, [], true),
            ("restore", { $0[3].isMinimized = true }, false, ["AXMinimized=false of 3"], true),
            ("a refused restore", { $0[3].isMinimized = true; $0.refuses = { $0.hasPrefix("AX") } }, false,
             ["AXMinimized=false of 3"], false),
            ("a refused minimize", { $0.refuses = { $0.hasPrefix("AXMin") } }, true,
             ["AXMinimized=true of 3", "AXPress button 3"], true),
            ("a refused minimize without a working button",
             { $0.refuses = { $0.hasPrefix("AX") }; $0[3].minimizeButton = false }, true,
             ["AXMinimized=true of 3"], false),
        ] as [(String, Change, Bool, [String], Bool)] {
            desktop(change) { desktop in
                let result = WindowActivator.setWindowMinimized(minimized, windowID: 3, pid: 20)
                suite.expect(desktop.log == log && result == accepted, "\(name): \(desktop.log), \(result)")
            }
        }
    }

    // MARK: - Another desktop

    private static func hopChecks(_ suite: TestSuite) {
        for (name, change, pid, log, succeeded) in [
            ("a parked window travels alone", { $0[3].isPublished = false; $0.remoteElements = [4: 3] }, 20,
             prepared(3), true),
            ("a refused raise is reported", { $0.refuses = { $0 == "AXRaise 3" } }, 20, prepared(3), false),
            ("a window that cannot be found", { $0[3].isPublished = false; $0.remoteElements = [:] }, 20, [], false),
            ("without Accessibility", { $0.isTrusted = false }, 20, [], false),
            ("Bento itself", { _ in }, getpid(), [], false), ("no process", { _ in }, 0, [], false),
        ] as [(String, Change, pid_t, [String], Bool)] {
            desktop(change) { desktop in
                let result = WindowActivator.raiseWindowOnHiddenSpace(.init(windowID: 3, appPID: pid, ownerPID: pid))
                suite.expect(desktop.log == log && result == succeeded, "\(name): \(desktop.log), \(result)")
            }
        }
    }

    // MARK: - Focus without raising

    /// Focus follows the mouse: the keyboard moves, the stacking order stays.
    private static func focusWithoutRaiseChecks(_ suite: TestSuite) {
        let same: CGWindowID? = 2
        let cases: [(name: String, focused: CGWindowID?, change: Change, early: [String], late: [String], result: Bool)]
            = [
            ("another app", nil, { _ in }, ["make 3 key", "focus 3"], [], true),
            ("the same app", same, { _ in }, ["unfocus 2"], ["make 3 key", "focus 3"], true),
            ("no way to send events", same, { _ in DesktopPort.current.post = nil }, [], [], false),
            ("a process without an identity", nil, { _ in DesktopPort.current.process = { _ in nil } }, [], [], false),
            ("a refused release", same, { $0.refuses = { $0 == "unfocus 2" } }, ["unfocus 2"], [], false),
            ("a refused activation", nil, { $0.refuses = { $0 == "make 3 key" } }, ["make 3 key", "focus 3"], [], true),
            ("no activation request", nil, { _ in DesktopPort.current.setFront = nil }, ["focus 3"], [], true),
            ("a refused focus", same, { $0.refuses = { $0 == "focus 3" } }, ["unfocus 2"],
             ["make 3 key", "focus 3", "focus 2"], false),
            ("a refused focus after the app moved on", same,
             { $0.refuses = { $0 == "focus 3" }; $0.apps[20]?.focused = 5 },
             ["unfocus 2"], ["make 3 key", "focus 3"], false),
        ]
        for test in cases {
            desktop({ desktop in
                desktop.windows.append(.init(id: 5, owner: 20))
                desktop.frontmost = 20
                test.change(desktop)
            }) { desktop in
                var result: Bool?
                SpaceWindowBridge.focusWithoutRaise(3, ownerPID: 20, replacing: test.focused, while: { true }) {
                    result = $0
                }
                let early = desktop.log
                desktop.advance(by: 0.1)
                suite.expect(early == test.early && desktop.log == test.early + test.late && result == test.result,
                             "focus without raising, \(test.name): \(desktop.log), "
                                 + "\(result.map(String.init) ?? "no answer")")
            }
        }
        for startsCurrent in [false, true] {
            desktop({ $0.frontmost = 20 }) { desktop in
                var isCurrent = startsCurrent
                var result: Bool?
                SpaceWindowBridge.focusWithoutRaise(3, ownerPID: 20, replacing: 2, while: { isCurrent }) { result = $0 }
                isCurrent = false
                desktop.advance(by: 0.1)
                suite.expect(desktop.log == (startsCurrent ? ["unfocus 2", "focus 2"] : []) && result == false,
                             "a hover that ended "
                                 + "\(startsCurrent ? "meanwhile gives the keyboard back" : "before does nothing")")
            }
        }
    }
}
