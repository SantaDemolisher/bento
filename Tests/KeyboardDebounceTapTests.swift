// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Darwin
import Foundation

enum KeyboardDebounceTapTests {
    // The tap handler is extracted from production on every test build. Only
    // the state it reads is supplied here; no event tap is installed.
    final class Service {
        let eventLock = NSLock()
        var state = KeyboardDebounceState()
        var config = KeyboardDebounceConfig(enabled: true, globalWindowMs: 50, keyWindows: [:])
    }

    final class MouseService {
        typealias UserDefaults = LinearScrollTapTests.StandardDefaults
        typealias EventTap = EventTapStandIn
        static let events: [CGEventType] = []
        static let thread = InputThread.main
        static let ownProcessID: Int64 = -1
        let eventLock = NSLock()
        var state = MouseClickDebounceState()
        var config = MouseClickDebounceConfig(enabled: false, windowMilliseconds: 25)
        var tap: EventTap?
        func installSleepObservers() {}
        func suspend() { tap = nil }
    }

    static func run(_ suite: TestSuite) {
        let service = Service()
        let timebase = EventTimestamp.machTimebase
        func ticks(milliseconds: UInt64) -> UInt64 {
            milliseconds * 1_000_000 * timebase.denom / timebase.numer
        }
        // Stamped in mach ticks like hardware keys at the HID tap, shortly
        // before now so every reading stays near the current uptime.
        let pressed = mach_absolute_time() - ticks(milliseconds: 500)
        func key(down: Bool, at timestamp: UInt64, repeating: Bool = false) -> CGEvent? {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: down)
            event?.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
            event?.setIntegerValueField(.keyboardEventAutorepeat, value: repeating ? 1 : 0)
            event?.timestamp = timestamp
            return event
        }
        func passes(_ event: CGEvent?) -> Bool {
            guard let event else { return false }
            return service.handle(type: event.type, event: event) != nil
        }

        let hardwareKeyDown = key(down: true, at: pressed)
        suite.expect(passes(hardwareKeyDown), "a real key press passes key debounce")
        // Quit Protection confirms a held press by posting a copy of the
        // hardware key down, which keeps its time and source process id of 0.
        let quitProtectionCopy = hardwareKeyDown?.copy()
        quitProtectionCopy?.setIntegerValueField(.eventSourceUserData, value: OwnKeyEvent.quitProtectionMarker)
        suite.expect(passes(quitProtectionCopy),
                     "the Quit Protection copy of a held key passes right after the real press")
        let unmarkedCopy = hardwareKeyDown?.copy()
        suite.expect(!passes(unmarkedCopy), "the same copy without the marker is dropped as chatter")

        let released = pressed + ticks(milliseconds: 80)
        suite.expect(passes(key(down: false, at: released)), "releasing the key passes")
        suite.expect(!passes(key(down: true, at: released + ticks(milliseconds: 20))),
                     "a new press 20 ms after the release is dropped")
        suite.expect(!passes(key(down: true, at: released + ticks(milliseconds: 40), repeating: true)),
                     "auto-repeat from the filtered press is dropped")
        suite.expect(!passes(key(down: false, at: released + ticks(milliseconds: 45))),
                     "the release of the filtered press is dropped")
        suite.expect(passes(key(down: true, at: released + ticks(milliseconds: 55))),
                     "a press 55 ms after the release, just past the 50 ms window, passes")
        suite.expect(passes(key(down: true, at: released + ticks(milliseconds: 70), repeating: true)),
                     "auto-repeat from the accepted press still passes")
        suite.expect(passes(key(down: false, at: released + ticks(milliseconds: 75))),
                     "the release of the accepted press still passes")

        let name = "com.sachinmitra.bento.tests.mouse-debounce.\(UUID().uuidString)"
        let defaults = Foundation.UserDefaults(suiteName: name)!
        let previousDefaults = MouseService.UserDefaults.standard
        MouseService.UserDefaults.standard = defaults
        defer {
            defaults.removePersistentDomain(forName: name)
            MouseService.UserDefaults.standard = previousDefaults
        }
        defaults.set(true, forKey: AppFeature.mouseClickDebounce.availabilityKey)
        defaults.set(true, forKey: DefaultsKey.mouseClickDebounceEnabled)
        defaults.set(25, forKey: DefaultsKey.mouseClickDebounceWindowMs)
        defer { EventTapStandIn.reset() }
        let mouse = MouseService()
        mouse.syncWithPreferences()
        func mousePasses(_ type: CGEventType, after milliseconds: UInt64) -> Bool {
            let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                mouseCursorPosition: .zero, mouseButton: .left)!
            event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
            event.timestamp = pressed + ticks(milliseconds: milliseconds)
            return mouse.handle(type: type, event: event) != nil
        }
        suite.expect(mousePasses(.leftMouseDown, after: 100), "the initial click passes")
        defaults.set(20, forKey: DefaultsKey.mouseClickDebounceWindowMs)
        mouse.syncWithPreferences()
        suite.expect(mousePasses(.leftMouseUp, after: 150) && !mousePasses(.leftMouseDown, after: 160),
                     "a window change during a held click still lets debounce recognize the following bounce")
        defaults.set(30, forKey: DefaultsKey.mouseClickDebounceWindowMs)
        mouse.syncWithPreferences()
        suite.expect(!mousePasses(.leftMouseDragged, after: 162) && !mousePasses(.leftMouseUp, after: 164),
                     "a window change during a filtered click still consumes its drag and release")
        _ = mousePasses(.leftMouseDown, after: 1000)
        mouse.suspend()
        mouse.syncWithPreferences()
        suite.expect(mousePasses(.leftMouseDown, after: 2000),
                     "a press whose release came while debounce was off does not swallow the next one")
    }
}
