// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

/// The real event tap on a port of its own, so nothing joins the system's
/// event chain: the test calls back the way macOS would.
enum EventTapTests {
    private final class System {
        var asked: (CGEventTapLocation, CGEventTapPlacement, CGEventTapOptions, CGEventMask)?
        var callback: CGEventTapCallBack!
        var context: UnsafeMutableRawPointer?
        let port = CFMachPortCreate(nil, { _, _, _, _ in }, nil, nil)!
        var heard: [CGEventType] = []
        var resumeAnswers: [Bool] = []
        var losses = 0

        func tap(on thread: InputThread = .main, refuses: Bool = false,
                 handler: @escaping EventTap.Handler) -> EventTap? {
            EventTap(EventTap.mask([.keyDown, .scrollWheel]), at: .cghidEventTap, place: .tailAppendEventTap,
                     options: .listenOnly, on: thread, resumes: { [self] in resumeAnswers.removeFirst() },
                     lost: { [self] in losses += 1 }, create: { [self] in
                         asked = ($0, $1, $2, $3)
                         (callback, context) = ($4, $5)
                         return refuses ? nil : port
                     }, handler: { [self] type, event in
                         heard.append(type)
                         return handler(type, event)
                     })
        }

        /// Whether the event is still on its way afterwards.
        func send(_ type: CGEventType, _ event: CGEvent = CGEvent(source: nil)!) -> Bool {
            callback(OpaquePointer(bitPattern: 1)!, type, event, context)?.takeUnretainedValue() === event
        }
    }

    private static func pass(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        Unmanaged.passUnretained(event)
    }

    static func run(_ suite: TestSuite) {
        let refused = System()
        suite.expect(refused.tap(refuses: true, handler: pass) == nil, "a tap the system refuses does not exist")
        suite.expect(refused.asked.map { $0 == .cghidEventTap && $1 == .tailAppendEventTap && $2 == .listenOnly
                        && $3 == 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.scrollWheel.rawValue } == true,
                     "and was asked for as wanted")
        handlerChecks(suite)
        gapChecks(suite)
        stopChecks(suite)
        retryChecks(suite)
    }

    private static func handlerChecks(_ suite: TestSuite) {
        let system = System()
        var tap: EventTap?
        var proxies: [CGEventTapProxy?] = []
        tap = system.tap { type, event in
            proxies.append(tap?.proxy)
            return type == .keyDown ? nil : Unmanaged.passUnretained(event)
        }
        suite.expect(!system.send(.keyDown) && system.send(.scrollWheel), "the handler decides what goes on")
        suite.expect(proxies == [OpaquePointer(bitPattern: 1), OpaquePointer(bitPattern: 1)] && tap?.proxy == nil,
                     "and knows where the event came in only while it handles it")
        tap?.stop()
    }

    /// macOS turns a tap off that takes too long, and tells it so.
    private static func gapChecks(_ suite: TestSuite) {
        let system = System()
        let tap = system.tap(handler: pass)
        for notice in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            system.resumeAnswers = [true]
            suite.expect(system.send(notice) && system.resumeAnswers.isEmpty && system.heard.isEmpty,
                         "a gap is a question for the owner, not an event")
        }
        WindowPreviewTests.spin(for: 0.05) { false }
        suite.expect(system.losses == 0, "a tap that goes on is not lost")

        system.resumeAnswers = [false]
        _ = system.send(.tapDisabledByTimeout)
        suite.expect(system.losses == 0 && WindowPreviewTests.spin { system.losses == 1 },
                     "one that may not go on is reported once its callback has returned")

        system.resumeAnswers = [false]
        _ = system.send(.tapDisabledByTimeout)
        tap?.stop()
        WindowPreviewTests.spin(for: 0.05) { false }
        suite.expect(system.losses == 1, "unless its owner has stopped it by then")
    }

    private static func stopChecks(_ suite: TestSuite) {
        // Stopped from its own handler, as a feature does when its key ends it.
        let system = System()
        weak var gone: EventTap?
        autoreleasepool {
            var tap: EventTap?
            tap = system.tap { _, _ in
                tap?.stop()
                tap = nil
                return nil
            }
            gone = tap
            suite.expect(!system.send(.keyDown) && gone != nil && CFMachPortIsValid(system.port),
                         "a handler that stops its tap still decides about its event")
            suite.expect(system.send(.keyDown) && system.send(.tapDisabledByUserInput)
                            && system.heard == [.keyDown] && gone?.isEnabled == false,
                         "events under way when a tap stops go on untouched, and its own shutdown is no gap")
            gone?.stop()
        }
        suite.expect(WindowPreviewTests.spin { gone == nil } && !CFMachPortIsValid(system.port),
                     "then it leaves the event chain and memory")

        let thread = InputThread("Bento Test Input")
        let old = System(), new = System()
        let first = old.tap(on: thread, handler: pass), second = new.tap(on: thread, handler: pass)
        first?.stop()
        // Without running main's loop: the thread takes the tap out by itself.
        let deadline = Date().addingTimeInterval(3)
        while CFMachPortIsValid(old.port), Date() < deadline { usleep(1000) }
        suite.expect(!CFMachPortIsValid(old.port) && CFMachPortIsValid(new.port),
                     "a tap served by another thread ends there and leaves the thread to the others")
        second?.stop()
    }

    private static func retryChecks(_ suite: TestSuite) {
        let retry = EventTapRetry()
        var syncs = 0
        retry.schedule { syncs += 1 }
        retry.schedule { syncs += 10 }
        suite.expect(syncs == 0 && WindowPreviewTests.spin { syncs > 0 } && syncs == 1, "a tap that failed gets another try")
        retry.schedule { syncs += 10 }
        let cancelled = EventTapRetry()
        cancelled.schedule { syncs += 10 }
        cancelled.reset()
        WindowPreviewTests.spin(for: 0.6) { false }
        suite.expect(syncs == 1, "one only, and none once it is no longer needed")
        cancelled.schedule { syncs += 1 }
        suite.expect(WindowPreviewTests.spin { syncs == 2 }, "until the next failure")
    }
}
