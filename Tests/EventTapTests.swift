// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import CoreGraphics

/// The window server's side of an event tap, so nothing joins the real event
/// chain: the test calls back the way macOS would.
final class TapServer {
    final class Tap {
        let port = CFMachPortCreate(nil, { _, _, _, _ in }, nil, nil)!
        let place: String
        let types: Set<CGEventType>
        var isOn = false
        private let callback: CGEventTapCallBack
        private let context: UnsafeMutableRawPointer?

        fileprivate init(_ location: CGEventTapLocation, _ placement: CGEventTapPlacement, _ options: CGEventTapOptions,
                         _ mask: CGEventMask, _ callback: @escaping CGEventTapCallBack, _ context: UnsafeMutableRawPointer?) {
            place = [["HID", "session", "annotated"][Int(location.rawValue)],
                     placement == .headInsertEventTap ? "head" : "tail",
                     options == .listenOnly ? "listening" : ""].joined(separator: " ").trimmingCharacters(in: .whitespaces)
            types = Set((0..<64).filter { mask & 1 << $0 != 0 }.compactMap(CGEventType.init(rawValue:)))
            (self.callback, self.context) = (callback, context)
        }

        /// Whether the event is still on its way afterwards.
        @discardableResult
        func send(_ type: CGEventType, _ event: CGEvent = CGEvent(source: nil)!) -> Bool {
            callback(OpaquePointer(bitPattern: 1)!, type, event, context)?.takeUnretainedValue() === event
        }

        /// macOS turns off a tap that takes too long, and tells it so.
        @discardableResult
        func turnOff(_ notice: CGEventType = .tapDisabledByTimeout) -> Bool {
            isOn = false
            return send(notice)
        }
    }

    private(set) var taps: [Tap] = []
    var allows = true
    var refuses = false
    var running: [Tap] { taps.filter(\.isOn) }

    static func use(_ body: (TapServer) -> Void) {
        let server = TapServer(), real = EventTap.system
        func tap(_ port: CFMachPort) -> Tap? { server.taps.first { $0.port === port } }
        EventTap.system = .init(allowsTaps: { server.allows }, create: {
            guard !server.refuses else { return nil }
            server.taps.append(Tap($0, $1, $2, $3, $4, $5))
            return server.taps.last?.port
        }, enable: { tap($0)?.isOn = $1 }, isEnabled: { tap($0)?.isOn == true })
        body(server)
        EventTap.system = real
    }
}

extension EventTimestamp {
    /// The clock hardware events are stamped with.
    static func ticks(milliseconds: UInt64) -> UInt64 {
        milliseconds * 1_000_000 * machTimebase.denom / machTimebase.numer
    }
}

enum EventTapTests {
    static func run(_ suite: TestSuite) {
        TapServer.use { handlerChecks(suite, $0) }
        TapServer.use { gapChecks(suite, $0) }
        TapServer.use { stopChecks(suite, $0) }
        retryChecks(suite)
        ownerChecks(suite)
        TapServer.use { forgottenPressChecks(suite, $0) }
        TapServer.use { deadTapChecks(suite, $0) }
    }

    private static func pass(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        Unmanaged.passUnretained(event)
    }

    private static func handlerChecks(_ suite: TestSuite, _ server: TapServer) {
        server.refuses = true
        suite.expect(EventTap([.keyDown], handler: pass) == nil, "a tap the system refuses does not exist")
        server.refuses = false
        var tap: EventTap?
        var proxies: [CGEventTapProxy?] = []
        tap = EventTap([.keyDown, .scrollWheel]) { type, event in
            proxies.append(tap?.proxy)
            return type == .keyDown ? nil : Unmanaged.passUnretained(event)
        }
        let port = server.taps[0]
        suite.expect(port.isOn && port.place == "session head" && port.types == [.keyDown, .scrollWheel],
                     "a tap starts at once, for what it asked to hear")
        suite.expect(!port.send(.keyDown) && port.send(.scrollWheel), "the handler decides what goes on")
        suite.expect(proxies == [OpaquePointer(bitPattern: 1), OpaquePointer(bitPattern: 1)] && tap?.proxy == nil,
                     "and knows where the event came in only while it handles it")
        tap?.stop()
    }

    private static func gapChecks(_ suite: TestSuite, _ server: TapServer) {
        var heard = 0, losses = 0
        let tap = EventTap([.keyDown], lost: { losses += 1 }, handler: { _, event in
            heard += 1
            return Unmanaged.passUnretained(event)
        })
        for notice in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            suite.expect(server.taps[0].turnOff(notice) && server.taps[0].isOn && heard == 0,
                         "a gap ends at once and is no event for the handler")
        }
        WindowPreviewTests.spin(for: 0.05) { false }
        suite.expect(losses == 0, "a tap that goes on is not lost")

        server.allows = false
        server.taps[0].turnOff()
        suite.expect(losses == 0 && WindowPreviewTests.spin { losses == 1 } && tap?.isEnabled == false,
                     "one that may not go on is reported once its callback has returned")
        tap?.resume()
        suite.expect(tap?.isEnabled == true, "its owner can turn it back on")

        server.taps[0].turnOff()
        tap?.stop()
        tap?.resume()
        WindowPreviewTests.spin(for: 0.05) { false }
        suite.expect(losses == 1 && !server.taps[0].isOn, "but not once it is stopped, and then nobody is told")
    }

    private static func stopChecks(_ suite: TestSuite, _ server: TapServer) {
        // Stopped from its own handler, as a feature does when its key ends it.
        weak var gone: EventTap?
        var heard = 0
        autoreleasepool {
            var tap: EventTap?
            tap = EventTap([.keyDown]) { _, _ in
                heard += 1
                tap?.stop()
                tap = nil
                return nil
            }
            gone = tap
            suite.expect(!server.taps[0].send(.keyDown) && !server.taps[0].isOn && CFMachPortIsValid(server.taps[0].port),
                         "a handler that stops its tap still decides about its event")
            suite.expect(server.taps[0].send(.keyDown) && server.taps[0].turnOff(.tapDisabledByUserInput)
                            && !server.taps[0].isOn && heard == 1,
                         "events under way when a tap stops go on untouched, and its own shutdown is no gap")
            gone?.stop()
        }
        suite.expect(WindowPreviewTests.spin { gone == nil } && !CFMachPortIsValid(server.taps[0].port),
                     "then it leaves the event chain and memory")

        let thread = InputThread("Bento Test Input")
        let first = EventTap([.keyDown], on: thread, handler: pass), second = EventTap([.keyDown], on: thread, handler: pass)
        first?.stop()
        // Without running main's loop: the thread takes the tap out by itself.
        let deadline = Date().addingTimeInterval(3)
        while CFMachPortIsValid(server.taps[1].port), Date() < deadline { usleep(1000) }
        suite.expect(!CFMachPortIsValid(server.taps[1].port) && CFMachPortIsValid(server.taps[2].port),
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

    // MARK: - The features that listen

    /// A real service, from being turned on to being turned off.
    private struct Owner {
        let feature: AppFeature
        let settings: [String: Any]
        let taps: [String: Set<CGEventType>]
        let sync: () -> Void
        let suspend: () -> Void
        var isRunning: (() -> Bool)?
    }

    private static func ownerChecks(_ suite: TestSuite) {
        _ = NSApplication.shared
        let otherButtons: Set<CGEventType> = [.otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let everyButton = otherButtons.union([.leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                              .rightMouseDown, .rightMouseUp, .rightMouseDragged])
        let snippet = TextSnippet(trigger: ";b", replacement: "Bento")
        let owners: [Owner] = [
            Owner(feature: .keyboardDebounce, settings: [DefaultsKey.keyboardDebounceEnabled: true],
                  taps: ["HID head": [.keyDown, .keyUp]], sync: KeyboardDebounceService.shared.syncWithPreferences,
                  suspend: KeyboardDebounceService.shared.suspend, isRunning: { KeyboardDebounceService.shared.isRunning }),
            Owner(feature: .mouseClickDebounce, settings: [DefaultsKey.mouseClickDebounceEnabled: true],
                  taps: ["HID head": everyButton], sync: MouseClickDebounceService.shared.syncWithPreferences,
                  suspend: MouseClickDebounceService.shared.suspend),
            Owner(feature: .mouseNavigation, settings: [DefaultsKey.mouseNavigationEnabled: true],
                  taps: ["HID head": otherButtons], sync: MouseNavigationService.shared.syncWithPreferences,
                  suspend: MouseNavigationService.shared.suspend, isRunning: { MouseNavigationService.shared.isRunning }),
            Owner(feature: .mouseButtonShortcuts, settings: [DefaultsKey.mouseButtonShortcutsEnabled: true,
                                                             DefaultsKey.mouseButtonShortcuts: ["3": "command:11"]],
                  taps: ["session head": otherButtons], sync: MouseButtonShortcutService.shared.syncWithPreferences,
                  suspend: MouseButtonShortcutService.shared.suspend,
                  isRunning: { MouseButtonShortcutService.shared.isRunning }),
            Owner(feature: .finderCutPaste, settings: [DefaultsKey.finderCutPasteEnabled: true],
                  taps: ["session head": [.keyDown]], sync: FinderCutPaste.shared.syncWithPreferences,
                  suspend: FinderCutPaste.shared.suspend, isRunning: { FinderCutPaste.shared.isRunning }),
            Owner(feature: .textSnippets, settings: [DefaultsKey.textSnippetsEnabled: true,
                                                     DefaultsKey.textSnippets: TextSnippetSupport.encode([snippet])!,
                                                     AppFeature.commandBar.availabilityKey: false],
                  taps: ["session head": [.keyDown, .leftMouseDown, .rightMouseDown]],
                  sync: TextSnippetService.shared.syncWithPreferences, suspend: TextSnippetService.shared.suspend,
                  isRunning: { TextSnippetService.shared.isRunning }),
            Owner(feature: .smoothScroll, settings: [DefaultsKey.smoothScrollEnabled: true],
                  taps: ["annotated head": [.scrollWheel], "HID tail": [.scrollWheel]],
                  sync: SmoothScrollService.shared.syncWithPreferences, suspend: SmoothScrollService.shared.suspend,
                  isRunning: { SmoothScrollService.shared.isRunning }),
            Owner(feature: .scrollInverter, settings: [DefaultsKey.scrollInverterEnabled: true],
                  taps: ["annotated tail": [.scrollWheel, .flagsChanged], "HID tail": [.scrollWheel]],
                  sync: ScrollInverter.shared.syncWithPreferences, suspend: ScrollInverter.shared.suspend,
                  isRunning: { ScrollInverter.shared.isRunning }),
            Owner(feature: .windowMaximizer, settings: [DefaultsKey.windowMaximizeEnabled: true],
                  taps: ["session head": [.leftMouseDown, .leftMouseUp]], sync: WindowMaximizer.shared.syncWithPreferences,
                  suspend: WindowMaximizer.shared.stop, isRunning: { WindowMaximizer.shared.isRunning }),
            Owner(feature: .dockClick, settings: [DefaultsKey.dockClickMinimize: true],
                  taps: ["session head": [.leftMouseDown, .leftMouseDragged, .leftMouseUp]],
                  sync: DockClickService.shared.syncWithPreferences, suspend: DockClickService.shared.suspend),
            Owner(feature: .quitWindowProtection, settings: [DefaultsKey.quitProtectionQuitEnabled: true],
                  taps: ["session head": [.keyDown, .keyUp, .flagsChanged]],
                  sync: QuitProtectionService.shared.syncWithPreferences, suspend: QuitProtectionService.shared.suspend,
                  isRunning: { QuitProtectionService.shared.isRunning }),
        ]
        for owner in owners { TapServer.use { check(suite, owner, $0) } }
    }

    /// What was typed before key debounce stopped says nothing about the next press.
    private static func forgottenPressChecks(_ suite: TestSuite, _ server: TapServer) {
        let defaults = UserDefaults.standard, service = KeyboardDebounceService.shared
        let settings: [String: Any] = [AppFeature.keyboardDebounce.availabilityKey: true,
                                       DefaultsKey.keyboardDebounceEnabled: true, DefaultsKey.keyboardDebounceWindowMs: 50]
        for (key, value) in settings { defaults.set(value, forKey: key) }
        service.syncWithPreferences()
        let start = mach_absolute_time() - EventTimestamp.ticks(milliseconds: 500)
        func passes(down: Bool, after milliseconds: UInt64) -> Bool {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: down)!
            event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
            event.timestamp = start + EventTimestamp.ticks(milliseconds: milliseconds)
            return server.running.first?.send(down ? .keyDown : .keyUp, event) == true
        }
        suite.expect(passes(down: true, after: 0) && passes(down: false, after: 20) && !passes(down: true, after: 30)
                        && !passes(down: false, after: 32), "key debounce drops a bounce")
        server.running.forEach { $0.turnOff() }
        suite.expect(passes(down: true, after: 40), "but not the first press after macOS had turned it off")
        suite.expect(passes(down: false, after: 60), "whose release passes too")
        service.suspend()
        service.syncWithPreferences()
        suite.expect(passes(down: true, after: 70), "nor the first one after it was stopped and started again")
        service.suspend()
        for key in settings.keys { defaults.removeObject(forKey: key) }
    }

    /// A tap that died in the middle of a press never hears its release.
    private static func deadTapChecks(_ suite: TestSuite, _ server: TapServer) {
        let defaults = UserDefaults.standard, service = MouseButtonShortcutService.shared
        let settings: [String: Any] = [AppFeature.mouseButtonShortcuts.availabilityKey: true,
                                       DefaultsKey.mouseButtonShortcutsEnabled: true,
                                       DefaultsKey.mouseButtonShortcuts: ["3": "command:11"]]
        for (key, value) in settings { defaults.set(value, forKey: key) }
        // Settings asks for a button here, so the press is kept without its shortcut being typed.
        service.setCapturing(true)
        let press = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center)!
        press.setIntegerValueField(.mouseEventButtonNumber, value: 4)
        suite.expect(server.running.first?.send(.otherMouseDown, press) == false, "a button pressed for Settings is kept")
        for tap in server.running { tap.isOn = false }
        service.setCapturing(false)
        suite.expect(service.isRunning && server.running.count == 1,
                     "the buttons work again at once when the tap holding a press died, instead of waiting for its release")
        // Nothing may be typed or clicked for real when this fails.
        server.allows = false
        service.suspend()
        for key in settings.keys { defaults.removeObject(forKey: key) }
    }

    private static func check(_ suite: TestSuite, _ owner: Owner, _ server: TapServer) {
        let defaults = UserDefaults.standard, name = "\(owner.feature)"
        func set(_ isOn: Bool) {
            for (key, value) in owner.settings { isOn ? defaults.set(value, forKey: key) : defaults.removeObject(forKey: key) }
            owner.sync()
        }
        var isOn: Bool {
            Dictionary(server.running.map { ($0.place, $0.types) }) { first, _ in first } == owner.taps
                && server.running.count == owner.taps.count && owner.isRunning?() != false
        }
        var isOff: Bool { server.running.isEmpty && owner.isRunning?() != true }
        /// The threads that serve them take taps out a moment later.
        func isGone() -> Bool {
            WindowPreviewTests.spin { isOff && server.taps.allSatisfy { !CFMachPortIsValid($0.port) } }
        }

        defaults.set(true, forKey: owner.feature.availabilityKey)
        set(false)
        suite.expect(isOff, "\(name): off until it is turned on")
        set(true)
        suite.expect(isOn, "\(name): listens where it should, found \(server.running.map { ($0.place, $0.types) })")
        owner.sync()
        suite.expect(isOn && server.taps.count == owner.taps.count, "\(name): once, however often settings change")

        server.running.forEach { $0.turnOff() }
        suite.expect(isOn, "\(name): goes on after macOS turned it off")
        for tap in server.running { tap.isOn = false }
        owner.sync()
        suite.expect(isOn, "\(name): and also when that went unnoticed")

        server.allows = false
        server.running.forEach { $0.turnOff() }
        suite.expect(isGone(), "\(name): ends when it is no longer allowed")
        server.allows = true
        server.refuses = true
        owner.sync()
        suite.expect(isOff, "\(name): does not claim to run when macOS refuses")
        server.refuses = false
        owner.sync()
        suite.expect(isOn, "\(name): comes back")

        defaults.set(false, forKey: owner.feature.availabilityKey)
        owner.sync()
        suite.expect(isOff, "\(name): goes with its feature")
        defaults.set(true, forKey: owner.feature.availabilityKey)
        owner.sync()
        suite.expect(isOn, "\(name): and returns with it")
        owner.suspend()
        suite.expect(isOff, "\(name): can be ended at once")
        set(false)
        suite.expect(isGone(), "\(name): leaves nothing in the event chain")
        defaults.removeObject(forKey: owner.feature.availabilityKey)
    }
}
