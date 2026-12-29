// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// How the switcher finds windows through Accessibility and what it makes of
/// an app's answers.
enum SwitcherAccessibilityTests {
    static func run(_ suite: TestSuite) {
        windowEventChecks(suite)
        subscriptionChecks(suite)
        tapThreadChecks(suite)
        resolverChecks(suite)
        remoteLookupChecks(suite)
        answerChecks(suite)
        partialAnswerChecks(suite)
        windowKindChecks(suite)
        focusWatcherChecks(suite)
    }

    /// The real watcher, on its own thread, asking a simulated app.
    private static func focusWatcherChecks(_ suite: TestSuite) {
        let changed = kAXFocusedWindowChangedNotification
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [1, 2])
            desktop.addApp(20, "Browser", windows: [3, 4])
            desktop.frontmost = 10
            desktop.apps[10]?.focused = 1
            desktop.apps[20]?.error = .cannotComplete
            let tracker = WindowUseTracker.shared
            func uses(_ id: CGWindowID) -> Bool {
                WindowPreviewTests.spin { tracker.frontAppFocus(for: desktop.frontmost!).windowID == id }
            }
            /// Long enough for the watcher to have done what it should not.
            func isLeftAlone(_ id: CGWindowID?) -> Bool {
                WindowPreviewTests.spin(for: 0.3) { false }
                return tracker.frontAppFocus(for: desktop.frontmost!).windowID == id
            }
            tracker.start()
            suite.expect(uses(1), "the window in use when Bento starts is asked for")
            desktop.apps[10]?.focused = 2
            desktop.notify(changed, from: AXUIElementCreateApplication(10))
            suite.expect(uses(2), "a focus change is followed")

            desktop.activate(20)
            suite.expect(isLeftAlone(nil), "an app that is still launching has no window in use")
            desktop.apps[20]?.focused = 3
            desktop.apps[20]?.error = .success
            suite.expect(uses(3), "and is asked again until it answers")
            desktop.apps[20]?.focused = 4
            desktop.notify(changed, from: AXUIElementCreateApplication(10))
            suite.expect(isLeftAlone(3), "the app left behind is no longer listened to")
            desktop.notify(changed, from: AXUIElementCreateApplication(20))
            suite.expect(uses(4), "the one in front is")

            desktop.activate(10)
            let wasKnown = tracker.apps.contains(10)
            desktop.exit(10)
            desktop.activate(20)
            suite.expect(wasKnown && !tracker.apps.contains(10), "an app that quit is forgotten")

            tracker.stop()
            desktop.activate(20)
            suite.expect(!desktop.isObservingActivations && tracker.windows.isEmpty && isLeftAlone(nil),
                         "with its features off nothing is remembered")
            desktop.apps[20]?.focused = 3
            tracker.start()
            suite.expect(uses(3), "and turning one on starts over")
            tracker.stop()
            WindowPreviewTests.spin(for: 0.1) { false }
        }
    }

    /// The window server names a window in the first four bytes of what it sends.
    private static func windowEventChecks(_ suite: TestSuite) {
        typealias Event = SwitcherWindowEvents.Event
        var payload: [CGWindowID] = [77, 5]
        let cases: [(id: UInt32, event: Event?)] = [
            (804, .destroyed(77)), (806, .changed(77)), (807, .changed(77)), (808, .focused(77)), (811, .changed(77)),
            (815, .changed(77)), (816, .changed(77)), (1325, .membershipChanged), (1326, .membershipChanged),
            (1329, .spacesChanged), (1401, .spacesChanged), (805, nil),
        ]
        for (id, event) in cases {
            suite.expect(SwitcherWindowEvents.decode(id, &payload, 8) == event, "window server event \(id)")
        }
        suite.expect(SwitcherWindowEvents.decode(804, &payload, 4) == .destroyed(77)
                        && SwitcherWindowEvents.decode(804, &payload, 3) == .destroyed(0)
                        && SwitcherWindowEvents.decode(804, nil, 8) == .destroyed(0),
                     "a payload too short for a window names none")
    }

    /// What the stand-ins for the window server's C calls were asked, which cannot capture anything.
    private enum Server {
        static var callback: SwitcherWindowEvents.NotificationCallback?
        static var registered: [UInt32] = []
        static var requested: [Set<CGWindowID>] = []
        static var refuses = false
    }

    private static func subscriptionChecks(_ suite: TestSuite) {
        let saved = SwitcherWindowEvents.shared
        defer { SwitcherWindowEvents.shared = saved }
        let events = SwitcherWindowEvents(register: { _, callback, event, _ in
            guard !Server.refuses || event != 811 else { return .failure }
            Server.callback = callback
            Server.registered.append(event)
            return .success
        }, request: { _, ids, count in
            Server.requested.append(Set(UnsafeBufferPointer(start: ids, count: Int(count))))
            return Server.refuses ? .failure : .success
        })
        SwitcherWindowEvents.shared = events
        var heard: [SwitcherWindowEvents.Event] = []
        func start() -> Bool { events.start { heard.append($0) } }
        func send(_ id: CGWindowID) {
            var id = id
            Server.callback?(808, &id, 4, nil, 0)
        }
        func deliver() { WindowPreviewTests.spin(for: 0.05) { false } }

        Server.refuses = true
        suite.expect(!start() && Server.registered.count == 10, "a refused event has to be polled for")
        Server.refuses = false
        suite.expect(start() && Server.registered.count == 11 && Server.registered.last == 811,
                     "and is asked for again without repeating the others")

        Server.requested = []
        Server.refuses = true
        let refused = events.watch([4])
        Server.refuses = false
        suite.expect(!refused && events.watch([4]) && events.watch([4]) && Server.requested == [[4], [4]],
                     "a refused window subscription is retried and an accepted one is reused: \(Server.requested)")
        suite.expect(events.watch([4, 5]) && Server.requested.last == [4, 5], "a new window is subscribed to")

        send(1)
        deliver()
        suite.expect(heard == [.focused(1)], "a running switcher hears the event")
        send(2)
        events.stop()
        send(3)
        deliver()
        suite.expect(heard == [.focused(1)] && Server.requested.last == [] && events.session == nil,
                     "a stopped one hears nothing")
        _ = start()
        send(4)
        events.stop()
        _ = start()
        deliver()
        suite.expect(heard == [.focused(1)], "an event queued before a stop never reaches the next session")
        send(5)
        deliver()
        suite.expect(heard == [.focused(1), .focused(5)], "which hears its own")
        events.stop()
    }

    /// The tap's thread, over a port that hears nothing from the system.
    private static func tapThreadChecks(_ suite: TestSuite) {
        final class Heard {
            var callback: CGEventTapCallBack?
            var context: UnsafeMutableRawPointer?
            var ports: [CFMachPort] = []
            var routed: [CGEventType] = []
            var started: [Bool] = []
        }
        func tap(_ heard: Heard, accepted: Bool = true) -> SwitcherEventTap {
            SwitcherEventTap(route: { type, _ in
                heard.routed.append(type)
                return nil
            }, create: { _, callback, context in
                (heard.callback, heard.context) = (callback, context)
                guard accepted, let port = CFMachPortCreate(nil, { _, _, _, _ in }, nil, nil) else { return nil }
                heard.ports.append(port)
                return port
            }, onStart: { heard.started.append($0) })
        }
        let event = CGEvent(source: nil)!
        let refused = Heard()
        let refusedTap = tap(refused, accepted: false)
        suite.expect(WindowPreviewTests.spin { refused.started == [false] } && !refusedTap.isInstalled
                        && !refusedTap.perform {}, "a tap the system refuses says so and runs nothing")
        let old = Heard(), new = Heard()
        let tapOne = tap(old)
        suite.expect(WindowPreviewTests.spin { old.started == [true] } && tapOne.isInstalled, "a tap says it started")
        func send(_ type: CGEventType, to heard: Heard) -> Bool {
            heard.callback!(OpaquePointer(bitPattern: 1)!, type, event, heard.context) == nil
        }
        suite.expect(send(.keyDown, to: old) && send(.tapDisabledByTimeout, to: old)
                        && old.routed == [.keyDown, .tapDisabledByTimeout], "a running tap passes on what it hears")
        var order: [Int] = []
        let isBusy = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        tapOne.perform {
            order.append(Thread.isMainThread ? 0 : 1)
            isBusy.signal()
            release.wait()
        }
        tapOne.perform { order.append(2) }
        isBusy.wait()
        // The old thread is still at work while its replacement starts.
        tapOne.stop()
        let tapTwo = tap(new)
        suite.expect(!tapOne.isInstalled && !tapOne.isLive && !tapOne.enable() && !tapOne.perform { order.append(3) }
                        && WindowPreviewTests.spin { new.started == [true] } && tapTwo.isInstalled,
                     "a replacement starts without waiting for the thread of the stopped tap")
        suite.expect(!send(.tapDisabledByUserInput, to: old) && !send(.tapDisabledByTimeout, to: old)
                        && old.routed.count == 2,
                     "a stopped tap keeps its own shutdown from the switcher")
        release.signal()
        suite.expect(WindowPreviewTests.spin { !CFMachPortIsValid(old.ports[0]) } && order == [1, 2]
                        && CFMachPortIsValid(new.ports[0]),
                     "the old thread finishes its work in order and closes only its own port: \(order)")
        tapTwo.stop()
        suite.expect(WindowPreviewTests.spin { !CFMachPortIsValid(new.ports[0]) } && new.ports.count == 1,
                     "each tap makes one port")
        // Stopping can meet the thread at any point of its start.
        let hasStopped = (0..<200).map { round in
            let heard = Heard()
            weak let tap = tap(heard)
            Thread.sleep(forTimeInterval: Double(round) * 0.000_002)
            tap?.stop()
            return { tap == nil }
        }
        suite.expect(WindowPreviewTests.spin { hasStopped.allSatisfy { $0() } },
                     "a tap stopped while it starts leaves no thread behind")
    }

    // MARK: - Finding one window's element

    private static func resolverChecks(_ suite: TestSuite) {
        typealias Change = (SwitcherDesktop) -> Void
        func published(_ ids: CGWindowID...) -> Change {
            { desktop in desktop.windows.forEach { desktop[$0.id].isPublished = ids.contains($0.id) } }
        }
        // 77 is wanted, 88 is its sibling, and 78 is an element that answers with 77's id or misbehaves.
        let cases: [(name: String, change: Change, found: Bool)] = [
            ("a published window resolves without substituting its sibling", published(88, 77), true),
            ("the main-window reference resolves a window the list omits", {
                published()($0); $0.apps[10]?.main = 77
            }, true),
            ("a sibling main window does not hide the exact focused target", {
                published()($0); $0.apps[10]?.main = 88; $0.apps[10]?.focused = 77
            }, true),
            ("a published child reporting its window's id is not the window", { $0[77].role = kAXGroupRole }, false),
            ("a window whose role times out is not vouched for", { $0[77].errors[kAXRoleAttribute] = .cannotComplete },
             false),
            ("an app that answers nothing yields no window", { $0.apps[10]?.error = .cannotComplete }, false),
            ("an ordinary read never opts into the remote scan", {
                published()($0); $0.remoteElements = [0: 77]
            }, false),
        ]
        for test in cases {
            SwitcherDesktop.use { desktop in
                desktop.addApp(10, "Editor", windows: [88, 77])
                test.change(desktop)
                let element = AXWindowResolver.element(for: 77, in: AXUIElementCreateApplication(10))
                suite.expect((element == desktop.element(77)) == test.found && (element == nil) != test.found
                                && desktop.tokens.isEmpty, test.name)
                if test.found {
                    suite.expect(desktop.timeouts.last { $0.element == "77" }?.seconds == 0.35,
                                 "\(test.name), and gets the timeout of an ordinary action")
                }
            }
        }
        for (id, owner, requested) in [(CGWindowID(0), pid_t(10), pid_t(10)), (77, getpid(), getpid()), (77, 0, 0),
                                       (77, 10, 20), (77, 99, 99)] {
            SwitcherDesktop.use { desktop in
                desktop.addApp(10, "Editor", windows: [77])
                desktop.addApp(getpid(), "Bento")
                desktop.apps[0] = .init(name: "Kernel")
                suite.expect(AXWindowResolver.element(for: id, in: AXUIElementCreateApplication(owner),
                                                      pid: requested) == nil
                                && desktop.reads.isEmpty && desktop.tokens.isEmpty,
                             "window \(id) of \(owner) asked for as \(requested) stops before any Accessibility "
                                 + "request")
            }
        }

        // The deadline variant used on pointer callbacks.
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [88, 77])
            let app = AXUIElementCreateApplication(10)
            func find() -> AXUIElement? {
                AXWindowResolver.publishedElement(for: 77, in: app, deadline: desktop.clock + 0.1)
            }
            suite.expect(find() == desktop.element(77)
                            && desktop.timeouts.allSatisfy { $0.seconds > 0 && $0.seconds <= 0.05 },
                         "a pointer callback finds a published window with short timeouts only")
            desktop.refuses = { $0 == "timeout of 88" }
            suite.expect(find() == desktop.element(77), "a stale sibling does not hide the window from it")
            desktop.refuses = { _ in false }
            desktop[88].idError = .cannotComplete
            suite.expect(find() == nil && !desktop.reads.suffix(2).contains("id of 77"),
                         "a pointer callback gives up on an app that stops answering")
            desktop[88].idError = .success
            desktop.onRead = { _ in desktop.clock += 0.06 }
            suite.expect(find() == nil, "a pointer callback ends at its deadline")
            // 40 ms an answer: the list, one id and one role are late already.
            desktop.clearLog()
            desktop.windows = [desktop[77]]
            desktop.onRead = { _ in desktop.clock += 0.04 }
            suite.expect(find() == nil && desktop.reads.count == 3
                            && desktop.timeouts.last.map { $0.seconds < 0.021 } == true,
                         "every request of a pointer callback shares one budget")
        }
        for reference in [\SwitcherDesktop.App.main, \.focused] {
            SwitcherDesktop.use { desktop in
                desktop.addApp(10, "Editor", windows: [88, 77])
                desktop[77].isPublished = false
                desktop.apps[10]?.main = 88
                desktop.apps[10]?[keyPath: reference] = 77
                suite.expect(AXWindowResolver.publishedElement(for: 77, in: AXUIElementCreateApplication(10),
                                                               deadline: desktop.clock + 0.1) == desktop.element(77),
                             "a pointer callback finds a window only the main or focused reference names")
            }
        }
        for attribute in [kAXWindowsAttribute, kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            SwitcherDesktop.use { desktop in
                desktop.addApp(10, "Editor", windows: [77])
                desktop[77].isPublished = false
                desktop.onRead = { if $0.hasPrefix(attribute) { desktop.apps[10]?.error = .cannotComplete } }
                suite.expect(AXWindowResolver.publishedElement(for: 77, in: AXUIElementCreateApplication(10),
                                                               deadline: desktop.clock + 0.1) == nil
                                && desktop.reads.last == "\(attribute) of app 10",
                                    "an unanswered \(attribute) stops a pointer callback")
            }
        }
    }

    // MARK: - The scan for windows on hidden Spaces

    private static func remoteLookupChecks(_ suite: TestSuite) {
        func scan(_ remote: [UInt64: CGWindowID], for ids: Set<CGWindowID> = [77], budget: TimeInterval = 0.15,
                  isCancelled: @escaping (SwitcherDesktop) -> Bool = { _ in false },
                  change: (SwitcherDesktop) -> Void = { _ in },
                  _ check: (SwitcherDesktop, Set<CGWindowID>) -> Bool, _ name: String) {
            SwitcherDesktop.use { desktop in
                desktop.addApp(10, "Editor", windows: [77, 78, 88])
                for index in desktop.windows.indices { desktop.windows[index].isPublished = false }
                desktop.remoteElements = remote
                change(desktop)
                let found = AXWindowResolver.elementsOnHiddenSpace(windowIDs: ids, pid: 10, budget: budget) {
                    isCancelled(desktop)
                }
                suite.expect(found.allSatisfy { $1 == desktop.element($0) } && check(desktop, Set(found.keys)), name)
            }
        }
        let limit = Int(AXWindowResolver.remoteElementIDLimit)
        scan([0: 88, 2: 77], { $1 == [77] && $0.tokens.count == 3 && Array($0.tokens[0]).count == 20
            && Array($0.tokens[0].prefix(4)) == [10, 0, 0, 0]
                   && Array($0.tokens[0][8..<12]) == [0x6f, 0x63, 0x6f, 0x63] },
             "the scan passes siblings, stops at its window and builds the tokens macOS expects")
        scan([5: 88, 9: 77], for: [0, 77, 88], { $1 == [77, 88] && $0.tokens.count == 10 },
             "one scan finds every wanted window of an app and ignores id zero")
        scan([:], { $1.isEmpty && $0.tokens.count == limit },
             "a window that is not there ends the scan at its element limit")
        scan([0: 88, 1: 77], change: { $0[88].role = kAXButtonRole },
             { $1 == [77] && !$0.reads.contains("AXRole of 88") },
             "a role is only asked of an element with a wanted id")
        scan([0: 77], change: { $0[77].role = kAXButtonRole }, { $1.isEmpty && $0.tokens.count == limit },
             "a child with the window's id does not end the scan")
        scan([0: 77, 1: 88, 2: 78], for: [77, 88, 78], change: { $0[88].idError = .cannotComplete },
             { $1.isEmpty && $0.tokens.count == 2 && !$0.reads.contains("AXRole of 88") },
             "an id that times out ends the scan and drops earlier matches of the stalled app")
        scan([0: 77, 1: 88, 2: 78], for: [77, 88, 78], change: { $0[88].errors[kAXRoleAttribute] = .cannotComplete },
             { $1.isEmpty && $0.tokens.count == 2 }, "a role that times out ends the scan the same way")
        scan([0: 88, 1: 77], change: { desktop in desktop.refuses = { $0 == "timeout of 88" } },
             { $1 == [77] && !$0.reads.contains("id of 88") },
             "an element that refuses a timeout is never asked anything")
        scan(Dictionary(uniqueKeysWithValues: (0..<32).map { ($0, 88) }), budget: 0.125,
             change: { desktop in desktop.onRead = { _ in desktop.clock += 0.05 } },
             { $1.isEmpty && $0.tokens.count == 3 && abs(($0.timeouts.last?.seconds ?? 0) - 0.025) < 0.001 },
             "slow answers end the scan at its budget, and the last request gets only what is left of it")
        scan([0: 77], budget: 0.05, change: { desktop in desktop.onRead = { _ in desktop.clock += 0.05 } },
             { $1.isEmpty && !$0.reads.contains("AXRole of 77") },
             "an id that arrives at the deadline starts no role request")
        scan([0: 77, 1: 88], isCancelled: { !$0.reads.isEmpty }, { $1.isEmpty && $0.reads == ["id of 77"] },
             "a cancelled scan asks nothing more")
        for (ids, pid, budget) in [(Set<CGWindowID>(), pid_t(10), 0.15), ([0], 10, 0.15), ([77], 0, 0.15),
                                   ([77], getpid(), 0.15), ([77], 10, 0), ([77], 10, .infinity)] {
            SwitcherDesktop.use { desktop in
                desktop.remoteElements = [0: 77]
                suite.expect(AXWindowResolver.elementsOnHiddenSpace(windowIDs: ids, pid: pid, budget: budget).isEmpty
                                && desktop.tokens.isEmpty, "a scan for \(ids) of \(pid) within \(budget)s never starts")
            }
        }
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [77])
            desktop[77].isPublished = false
            desktop.remoteElements = [3: 77]
            let app = AXUIElementCreateApplication(10)
            suite.expect(AXWindowResolver.element(for: 77, in: app, pid: 10) == desktop.element(77)
                            && desktop.timeouts.last?.seconds == 0.35,
                         "an action can reach an unpublished window and gets its ordinary timeout back")
            AccessibilityPort.current.remoteElement = nil
            suite.expect(AXWindowResolver.element(for: 77, in: app, pid: 10) == nil,
                         "a macOS without the private symbol only loses the scan")
            let count = desktop.timeouts.count
            suite.expect(!AXWindowResolver.prepareForRequest(app, deadline: desktop.clock)
                            && desktop.timeouts.count == count,
                         "a spent budget never sets a zero timeout, which would restore the system's long one")
        }
    }

    // MARK: - An app's answer

    /// What the app says about its windows.
    private static func answer(_ desktop: SwitcherDesktop, normalLevel: Set<CGWindowID>? = nil,
                               isCancelled: () -> Bool = { false }) -> AppWindowAnswer? {
        AppWindowAnswer(desktop.snapshot(10)!, normalLevelWindowIDs: normalLevel ?? Set(desktop.windows.map(\.id)),
                        snapshot: desktop.enumeration, isCancelled: isCancelled)
    }

    private static func answerChecks(_ suite: TestSuite) {
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: Array(1...48))
            for index in 0..<48 {
                desktop.windows[index].isFullscreen = index % 3 == 1
                desktop.windows[index].isMinimized = index % 3 == 2
            }
            desktop.apps[10]?.main = 1
            desktop.apps[10]?.focused = 3
            let full = answer(desktop)
            suite.expect(full?.windows.map(\.id) == Array(1...48) && full?.focusedWindowID == 3
                            && desktop.reads.filter { $0.hasPrefix("batch") }.count == 48
                            && desktop.reads.filter { $0.hasPrefix("id") }.count == 48
                            && desktop.reads.filter { $0.hasSuffix("app 10") }.count == 3,
                         "48 windows cost one batched read and one id each, and the app is asked three things")
            suite.expect(full?.windows.allSatisfy { window in
                let model = desktop[window.id]
                return window.title == model.title && window.frame == model.frame
                       && window.isMinimized == model.isMinimized
                    && window.isNativeFullscreen == model.isFullscreen && window.isFullscreen == model.isFullscreen
            } == true, "one read keeps each window's title, frame, minimized and fullscreen state")
        }
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [1, 2, 3])
            desktop[2].isPublished = false
            desktop[3].frame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
            desktop.apps[10]?.main = 2
            desktop.apps[10]?.focused = 2
            let read = answer(desktop)
            suite.expect(read?.windows.map(\.id) == [1, 3, 2] && read?.focusedWindowID == 2,
                         "a main or focused window the list left out joins the answer once")
            suite.expect(read?.byID[3]?.isFullscreen == true && read?.byID[3]?.isNativeFullscreen == false,
                         "a screen-sized window reads as fullscreen without claiming a fullscreen Space")
            suite.expect(answer(desktop, isCancelled: { desktop.reads.contains("batch of 1") }) == nil
                            && desktop.reads.filter { $0 == "batch of 3" }.count == 1,
                         "a cancelled read publishes nothing and asks no further window")
        }
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [1])
            desktop[1].subrole = kAXFloatingWindowSubrole
            desktop.apps[10]?.main = 1
            desktop.apps[10]?.focused = 1
            let read = answer(desktop)
            suite.expect(read?.windows.isEmpty == true && read?.rejectedWindowIDs == [1] && read?.focusedWindowID == nil
                            && read?.showsNoWindow == true && desktop.reads.filter { $0 == "batch of 1" }.count == 1,
                         "a rejected panel is read once, is no source, and leaves its app without a window")
        }
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor")
            suite.expect(answer(desktop)?.showsNoWindow == true, "an app that lists nothing has no window")
            desktop.apps[10]?.error = .cannotComplete
            desktop.clearLog()
            suite.expect(answer(desktop) == nil && desktop.reads == ["AXWindows of app 10"],
                         "an app that does not respond is asked only once")
            desktop.apps[10] = .init(name: "wine-preloader")
            suite.expect(answer(desktop) == nil, "an empty answer of a compatibility layer proves nothing")
        }
    }

    private static func partialAnswerChecks(_ suite: TestSuite) {
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [1, 2, 3])
            desktop[2].errors[""] = .cannotComplete
            desktop[3].subrole = kAXFloatingWindowSubrole
            var read = answer(desktop)
            suite.expect(read?.windows.map(\.id) == [1] && read?.rejectedWindowIDs == [3]
                            && read?.isUnanswered(2) == true
                            && read?.isUnanswered(3) == false && read?.showsNoWindow == false
                            && desktop.reads.filter { $0.hasSuffix("of 2") } == ["batch of 2", "id of 2"],
                         "a timed-out window stays undecided beside its siblings, without asking it for each attribute")
            desktop[2].idError = .cannotComplete
            read = answer(desktop)
            suite.expect(read?.isUnanswered(2) == true && read?.isUnanswered(99) == true,
                         "a timed-out window without an id leaves every undescribed surface undecided")
            desktop.windows.remove(at: 0)
            suite.expect(answer(desktop)?.showsNoWindow == false,
                         "an app that answered nothing yet may still have a window")
        }
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [1, 2])
            desktop[1].errors[""] = .cannotComplete
            desktop[2].errors[""] = .cannotComplete
            desktop[1].tags = 1 << 18
            suite.expect(answer(desktop)?.showsNoWindow == false,
                         "a timed-out window that could be real blocks an app entry")
            desktop[2].tags = 1 << 18
            suite.expect(answer(desktop)?.showsNoWindow == true,
                         "timed-out helpers kept out of window cycling do not block an app entry")
        }

        // One attribute missing or broken must not lose a window that others identify.
        typealias Change = (inout SwitcherDesktop.Window) -> Void
        let timeout = AXError.cannotComplete
        let cases: [(name: String, change: Change, kept: Bool, unanswered: Bool)] = [
            ("unsupported fullscreen", { $0.errors["AXFullScreen"] = .attributeUnsupported }, true, false),
            ("missing optional values", {
                $0.errors = [kAXPositionAttribute: .noValue, kAXSizeAttribute: .noValue, kAXTitleAttribute: timeout]
            }, true, false),
            ("a missing subrole", { $0.subrole = nil }, true, false),
            ("a timed-out subrole", { $0.errors[kAXSubroleAttribute] = timeout }, false, true),
            ("a timed-out role without a subrole", { $0.errors[kAXRoleAttribute] = timeout; $0.subrole = nil }, false,
             true),
            ("a timed-out role of a standard window", { $0.errors[kAXRoleAttribute] = timeout }, true, false),
            ("a fullscreen window with timed-out kinds", {
                $0.isFullscreen = true; $0.errors = [kAXRoleAttribute: timeout, kAXSubroleAttribute: timeout]
            }, true, false),
            ("a minimized window with a timed-out subrole", {
                $0.isMinimized = true; $0.errors[kAXSubroleAttribute] = timeout
            }, true, false),
            ("a fullscreen subrole alone", {
                $0.subrole = "AXFullScreenWindow"; $0.errors = ["AXFullScreen": .attributeUnsupported,
                                                                kAXRoleAttribute: timeout]
            }, true, false),
            ("a button", { $0.role = kAXButtonRole; $0.subrole = nil }, false, false),
        ]
        for test in cases {
            SwitcherDesktop.use { desktop in
                desktop.addApp(10, "Editor", windows: [1])
                test.change(&desktop.windows[0])
                let read = answer(desktop)
                suite.expect((read?.byID[1] != nil) == test.kept && read?.isUnanswered(1) == test.unanswered,
                             "\(test.name): listed \(test.kept), undecided \(test.unanswered)")
            }
        }
        SwitcherDesktop.use { desktop in
            desktop.addApp(10, "Editor", windows: [1])
            AccessibilityPort.current.readAll = { _,
                                                 _ in (.success, [kAXWindowRole, kAXStandardWindowSubrole, "yes",
                                                                  5] as [Any]) }
            let window = answer(desktop)?.byID[1]
            suite.expect(window?.title == "" && window?.frame == nil && window?.isNativeFullscreen == false
                            && window?.isMinimized == false, "short or mistyped answers fall back to safe values")
        }
    }

    // MARK: - Which kinds of window count

    private static func windowKindChecks(_ suite: TestSuite) {
        struct Kind {
            var bundleID: String? = "com.example.editor"
            var name = "Editor"
            var role = kAXWindowRole
            var subrole = kAXUnknownSubrole
            var fillsScreen = false
            var isNormalLevel = true
            var canMinimize: Bool? = false
            var tags: UInt64 = 1
        }
        let cycle: UInt64 = 1 << 18
        let cases: [(name: String, kind: Kind, listed: Bool)] = [
            ("an undescribed window at the normal level", Kind(), true),
            ("an undescribed window above it", Kind(isNormalLevel: false), false),
            ("an undescribed window that fills the screen", Kind(fillsScreen: true, isNormalLevel: false), true),
            ("a screen-sized element that is no window", Kind(role: kAXGroupRole, fillsScreen: true), false),
            ("an undescribed helper kept out of cycling", Kind(tags: 786_946), false),
            ("another helper kept out of cycling", Kind(tags: 795_138), false),
            ("a screen-sized helper kept out of cycling", Kind(fillsScreen: true, tags: cycle), false),
            ("a hosted window with its own chrome",
             Kind(bundleID: nil, name: "wine-preloader", isNormalLevel: false), true),
            ("a floating panel", Kind(subrole: kAXFloatingWindowSubrole), false),
            ("a floating panel with a minimize button", Kind(subrole: kAXFloatingWindowSubrole, canMinimize: true),
             false),
            ("a floating playback surface that fills the screen",
             Kind(subrole: kAXFloatingWindowSubrole, fillsScreen: true, isNormalLevel: false), true),
            // A hidden app's ordinary windows read as dialogs (issue #2279).
            ("a dialog that can be minimized", Kind(subrole: kAXDialogSubrole, canMinimize: true), true),
            ("a dialog that cannot", Kind(subrole: kAXDialogSubrole), false),
            ("a dialog without a minimize button", Kind(subrole: kAXDialogSubrole, canMinimize: nil), false),
            ("a minimizable dialog above the normal level",
             Kind(subrole: kAXDialogSubrole, fillsScreen: true, isNormalLevel: false, canMinimize: true), false),
            ("a minimizable dialog kept out of cycling",
             Kind(subrole: kAXDialogSubrole, canMinimize: true, tags: cycle), false),
            ("a media app's floating workspace", Kind(bundleID: "com.adobe.AfterEffects.application",
                                                      subrole: kAXFloatingWindowSubrole, isNormalLevel: false), true),
            ("a media app's undescribed workspace",
             Kind(bundleID: "com.adobe.PremierePro.26", isNormalLevel: false), true),
            ("a media app's dialog", Kind(bundleID: "com.adobe.AfterEffects.application", subrole: kAXDialogSubrole),
             false),
        ]
        for test in cases {
            SwitcherDesktop.use { desktop in
                desktop.addApp(10, test.kind.name, windows: [1])
                desktop.apps[10]?.bundleID = test.kind.bundleID
                desktop[1].role = test.kind.role
                desktop[1].subrole = test.kind.subrole
                desktop[1].tags = test.kind.tags
                desktop[1].minimizeButton = test.kind.canMinimize
                if test.kind.fillsScreen { desktop[1].frame = CGRect(x: 0, y: 0, width: 1921, height: 1079) }
                let read = answer(desktop, normalLevel: test.kind.isNormalLevel ? [1] : [])
                suite.expect((read?.byID[1] != nil) == test.listed,
                             "\(test.name) is \(test.listed ? "" : "not ")a window")
                if !test.listed, test.kind.role == kAXWindowRole {
                    suite.expect(read?.rejectedWindowIDs == [1], "\(test.name) is remembered as rejected")
                }
            }
        }
        for (bundleID, supported) in [("com.adobe.premierepro.2024", true), ("com.adobe.Premiere.15", true),
                                      ("com.adobe.mediaencoder.2024", true), ("com.adobe.Audition", true),
                                      ("com.adobe.CharacterAnimator.Beta", true), ("com.adobe.Photoshop", false),
                                      ("com.example.premiere", false)] {
            suite.expect(SwitcherSupport.isSupportedMediaFloatingWindow(bundleIdentifier: bundleID,
                                                                        subrole: kAXFloatingWindowSubrole) == supported,
                         "\(bundleID) \(supported ? "may" : "may not") list floating windows")
        }
        let layers: [(bundleID: String?, path: String?, name: String?, isLayer: Bool)] = [
            (nil, "/usr/local/bin/wine64-preloader", "wine64-preloader", true),
            // A bottle loader renamed after the program it hosts.
            (nil, "/Users/u/Library/Bottles/games/winetemp-8f3a21/Launcher", "Launcher", true),
            (nil, nil, "wine-preloader", true), (nil, "", "wine-preloader", true),
            ("com.example.native", "/Applications/Native.app/Contents/MacOS/wine64-preloader", "wine64-preloader",
             false),
            (nil, "/usr/bin/python3", "python3", false), (nil, "/usr/bin/python3", "wine", false),
                (nil, nil, nil, false),
        ]
        for layer in layers {
            suite.expect(SwitcherSupport.isCompatibilityLayerApp(
                bundleIdentifier: layer.bundleID, executablePath: layer.path,
                    localizedName: layer.name) == layer.isLayer,
                         "\(layer.path ?? layer.name ?? "an unknown process") "
                             + "\(layer.isLayer ? "hosts" : "does not host") programs")
        }
    }
}
