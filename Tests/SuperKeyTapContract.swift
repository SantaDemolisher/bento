// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// Routes in-memory events through the production handlers in Quartz order. No
/// tap, mapping or input is posted.
enum SuperKeyTapContract {
    typealias EventTap = EventTapStandIn
    final class Queue {
        static let main = Queue()
        var pending: [() -> Void] = []
        var delayed: [DispatchWorkItem] = []
        func async(execute: @escaping () -> Void) { pending.append(execute) }
        func asyncAfter(deadline: DispatchTime, execute work: DispatchWorkItem) { delayed.append(work) }
        func sync(execute: () -> Void) { drain(); execute() }
        func drain() {
            while !pending.isEmpty { pending.removeFirst()() }
        }
        func advance() {
            let due = delayed
            delayed.removeAll()
            for work in due where !work.isCancelled { work.perform() }
        }
    }
    enum Clock {
        static var processInfo: Self.Type { Self.self }
        static var systemUptime: TimeInterval = 100
    }
    final class EventSystemClient {}
    struct MappingGuard {
        let source: SuperKeySource
        static func start(source: SuperKeySource) -> Self? { Self(source: source) }
        func stop() -> Bool { true }
    }
    final class MappingDefaults {
        private var values: [String: Any] = [:]
        func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
        func string(forKey key: String) -> String? { values[key] as? String }
        func set(_ value: Any, forKey key: String) { values[key] = value }
        func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    }
    final class Keyboard {
        weak var client: EventSystemClient?
        static let superMapping = [["HIDKeyboardModifierMappingSrc": NSNumber(value: SuperKeySource.capsLock.usage),
                                    "HIDKeyboardModifierMappingDst": NSNumber(value: SuperKeySupport.triggerUsage)]]
        var mapping: [[String: NSNumber]]?
        var lockOn = false
        var lockReadable = true
        var deviceWrites: [Bool] = []

        init(mapped: Bool) { mapping = mapped ? Self.superMapping : nil }
    }
    final class SessionActivity {
        static let shared = SessionActivity()
        let isActive = true
        func onChange(_ handler: @escaping (Bool) -> Void) {}
    }
    enum ShortcutCapture { static func end() {} }
    class State {
        typealias EventTap = EventTapStandIn
        typealias DispatchQueue = Queue
        typealias ProcessInfo = Clock
        static var shared = State()
        static var isEngaged = true
        static let mouseDownTypes: [CGEventType] = [.leftMouseDown]
        static let thread = InputThread.main
        let stateLock = NSLock()
        var state = SuperKeySupport.State()
        var eventSource = SuperKeySource.capsLock
        var source: SuperKeySource { eventSource }
        var soloAction = SuperKeySoloAction.inputSource
        var eventModifiers = SuperKeySupport.defaultModifiers
        var modifiers: GlobalShortcutModifiers { eventModifiers }
        var onHoldEnded: ((Bool) -> Void)?
        var wakeObserver: NSObjectProtocol?
        var tap: EventTap?
        var mouseTap: EventTap?
        var capturesMappedKeys = true
        var isRunning = true
        var mappingFailure: SuperKeyMappingFailure?
        var clearedMappings = 0
        let mappingQueue = Queue()
        var rawCapsLockCount: UInt = 0
        var soloCapsLockWrite: (tap: EventTap, count: UInt, on: Bool)?
        var lastMappingAt = Clock.systemUptime
        let mappingRepairInterval: TimeInterval = 3
        let hidutilPath = "/usr/bin/hidutil"
        let keyboardMatch = "keyboard"
        var hidutilReads = 0
        var repairs = 0
        var onMappingWrite: (() -> Void)?
        var presenceChecks = 0
        var presenceReadable = true
        let defaults = MappingDefaults()
        var pendingMappingEnableCount = 0
        var mappingGuard: MappingGuard?
        var keyboardRetry: DispatchWorkItem?
        var keyboardRetryDelay: TimeInterval = 0.25
        var keyboards: [Keyboard] = []
        typealias IOHIDServiceClient = Keyboard
        let kHIDPage_GenericDesktop = 1
        let kHIDUsage_GD_Keyboard = 6
        var releasedClientAccesses = 0
        var propertyReads: [String] = []
        var lockReadable = true
        var lockWritable = true
        var soloWrites: [Bool] = []
        static var inputSourceChanges = 0
        func AXIsProcessTrusted() -> Bool { true }
        func syncWithPreferences() {}
        func clearLeftoverMapping(synchronously: Bool = false) { clearedMappings += 1 }
        func forgetHeldKey() { state.reset() }
        func armHeldKeyWatchdog() {}
        func cancelHeldKeyWatchdog() {}
        func observeWake() {}
        static func hasKeyboardService() -> Bool? {
            shared.presenceChecks += 1
            return shared.presenceReadable ? !shared.keyboards.isEmpty : nil
        }
        func runHidutil(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
            if arguments.contains("--get") {
                hidutilReads += 1
                let blocks = keyboards.enumerated().map { index, keyboard in
                    let entries = (keyboard.mapping ?? []).map { entry in
                        "{ " + entry.map { "\($0.key) = \($0.value);" }.joined(separator: " ") + " }"
                    }
                    return "\(index) UserKeyMapping (\(entries.joined(separator: " ")))"
                }
                return (0, blocks.joined(separator: "\n"))
            }
            guard arguments.contains("--set"), let argument = arguments.last,
                  let properties = (try? JSONSerialization.jsonObject(with: Data(argument.utf8)))
                    as? [String: [[String: NSNumber]]],
                  let mappings = properties[SuperKeySupport.userMappingProperty] else { return (1, "") }
            repairs += 1
            onMappingWrite?()
            for keyboard in keyboards { keyboard.mapping = mappings }
            return (0, "")
        }
        func IOHIDEventSystemClientCreateSimpleClient(_ allocator: CFAllocator?) -> EventSystemClient {
            EventSystemClient()
        }
        func IOHIDEventSystemClientCopyServices(_ client: EventSystemClient) -> AnyObject? {
            for keyboard in keyboards { keyboard.client = client }
            return keyboards as NSArray
        }
        func IOHIDServiceClientConformsTo(_ keyboard: Keyboard, _ page: UInt32, _ usage: UInt32) -> Int {
            if keyboard.client == nil { releasedClientAccesses += 1 }
            return 1
        }
        func IOHIDServiceClientCopyProperty(_ keyboard: Keyboard, _ key: CFString) -> AnyObject? {
            if keyboard.client == nil { releasedClientAccesses += 1 }
            propertyReads.append(key as String)
            if key as String == SuperKeySupport.userMappingProperty { return keyboard.mapping as NSArray? }
            guard key as String == "HIDCapsLockState", keyboard.lockReadable else { return nil }
            return NSNumber(value: keyboard.lockOn)
        }
        func IOHIDServiceClientSetProperty(_ keyboard: Keyboard, _ key: CFString, _ value: CFBoolean) -> Bool {
            if keyboard.client == nil { releasedClientAccesses += 1 }
            guard key as String == "HIDCapsLockState" else { return false }
            keyboard.lockOn = CFBooleanGetValue(value)
            keyboard.deviceWrites.append(keyboard.lockOn)
            return true
        }
        func capsLockIsOn() -> Bool? { lockReadable ? keyboards.contains { $0.lockOn } : nil }
        @discardableResult func setCapsLock(_ on: Bool) -> Bool {
            guard lockWritable else { return false }
            soloWrites.append(on)
            for keyboard in keyboards { keyboard.lockOn = on }
            return true
        }
        // Production receives keys on its dedicated tap thread.
        func runOnMainIfNeeded(_ work: @escaping () -> Void) { Queue.main.async(execute: work) }
        static func postKey(_ code: CGKeyCode) -> Bool { true }
        static func selectNextInputSource() { inputSourceChanges += 1 }
    }
    class RecordingState {
        typealias DispatchQueue = Queue
        static var tap: EventTap?
        static var drainWatchdog: DispatchWorkItem?
        static var heldKeyCodes: Set<Int64> = []
        static var superState = SuperKeySupport.State()
        static var superKeyTap: EventTap?
        static var observingSession = false
        static var handler: ((Int64, GlobalShortcutModifiers, CGEventFlags) -> Void)?
        static func AXIsProcessTrusted() -> Bool { true }
    }
    static func key(_ code: Int64, down: Bool = true, flags: CGEventFlags = [],
                    timestamp: UInt64 = mach_absolute_time()) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)!
        event.flags = flags
        event.timestamp = timestamp
        return event
    }

    static func run(_ suite: TestSuite) {
        let cleanup = SuperKeyService()
        let native = Keyboard(mapped: false)
        native.lockOn = true
        cleanup.keyboards = [native]
        cleanup.clearUnmappedCapsLock(reportedOn: false)
        suite.expect(cleanup.propertyReads == [SuperKeySupport.userMappingProperty, "HIDCapsLockState"]
                     && native.deviceWrites == [false] && cleanup.releasedClientAccesses == 0
                     && native.client == nil,
                     "Caps Lock cleanup keeps the HID client alive through keyboard selection, property reads and reset, then releases it")
        State.isEngaged = true
        let service = SuperKeyService()
        EventTap.refuses = true
        service.start()
        suite.expect(EventTap.requests.count == 1 && !service.isRunning && !State.isEngaged && service.clearedMappings == 1
                     && service.mappingFailure == .keyboardTapRefused,
                     "a refused keyboard tap stops the key and reports why, found \(String(describing: service.mappingFailure))")
        EventTap.refuses = false
        defer {
            EventTap.reset()
            Queue.main.pending = []
            Queue.main.delayed = []
            State.shared = State()
            State.isEngaged = false
            State.inputSourceChanges = 0
            Clock.systemUptime = 100
            RecordingState.handler = nil
            RecordingState.superState.reset()
            RecordingState.superKeyTap = nil
            RecordingState.heldKeyCodes.removeAll()
            RecordingState.tap = nil
            RecordingState.observingSession = false
        }
        let trigger = SuperKeySupport.triggerKeyCode
        State.inputSourceChanges = 0

        for consumerStartsLast in [false, true] {
            EventTap.reset()
            let remapper = SuperKeyService()
            remapper.eventModifiers = [.control, .command]
            var seen: [(Int64, CGEventFlags)] = []
            var rawSeen: [(Int64, CGEventFlags)] = []
            func listen(at location: CGEventTapLocation) -> EventTap? {
                EventTap([.keyDown, .keyUp], at: location) { _, event in
                    let key = (event.getIntegerValueField(.keyboardEventKeycode), event.flags)
                    if location == .cghidEventTap { rawSeen.append(key) } else { seen.append(key) }
                    return Unmanaged.passUnretained(event)
                }
            }
            if consumerStartsLast { remapper.start() }
            _ = listen(at: .cghidEventTap)
            let consumer = listen(at: .cgSessionEventTap)
            if !consumerStartsLast { remapper.start() }
            for restarted in [false, true] {
                if restarted {
                    consumer?.stop()
                    _ = listen(at: .cgSessionEventTap)
                }
                seen = []
                rawSeen = []
                EventTap.send(key(trigger))
                EventTap.send(key(8, flags: .maskAlternate))
                EventTap.send(key(8, down: false, flags: .maskAlternate))
                EventTap.send(key(trigger, down: false))
                EventTap.send(key(9, flags: .maskShift))
                let expected = remapper.eventModifiers.cgFlags.union(.maskAlternate)
                suite.expect(seen.map { $0.0 } == [8, 8, 9]
                        && seen.map { $0.1 } == [expected, expected, .maskShift]
                        && !remapper.state.isHeld && State.inputSourceChanges == 0 && remapper.soloWrites.isEmpty,
                             "session shortcuts see both halves with chosen and physical modifiers, never F18, "
                             + "and release preserves ordinary typing (consumer last: \(consumerStartsLast), restart: \(restarted))")
                suite.expect(rawSeen.map { $0.0 } == [trigger, 8, 8, trigger, 9]
                        && rawSeen.map { $0.1 } == [[], .maskAlternate, .maskAlternate, [], .maskShift],
                             "HID head filters such as keyboard debounce retain the original keys and flags "
                             + "in either startup order (filter last: \(consumerStartsLast))")
            }
        }

        // A field still owns the trigger ahead of the remapper, including solo
        // presses that would otherwise switch layouts or post Escape.
        State.shared = service
        State.isEngaged = true
        EventTap.reset()
        func restart() {
            service.stop()
            service.start()
            service.capturesMappedKeys = true
        }
        restart()
        suite.expect(EventTap.chain.count == 2, "the Super key hears keys, and the clicks its modifiers join")
        var endings: [Bool] = []
        service.onHoldEnded = { endings.append($0) }
        EventTap.send(key(trigger))
        Queue.main.drain()
        suite.expect(endings.isEmpty, "a held Super key keeps the radial menu open")
        EventTap.send(key(trigger, down: false))
        Queue.main.drain()
        suite.expect(endings == [true], "and letting go tells it so, once")
        service.onHoldEnded = nil
        State.inputSourceChanges = 0
        restart()
        service.eventModifiers = [.control, .option, .command]
        var captured: [(Int64, GlobalShortcutModifiers)] = []
        let capture: (Int64, GlobalShortcutModifiers, CGEventFlags) -> Void = { code, modifiers, _ in
            captured.append((code, modifiers))
        }
        suite.expect(ShortcutRecordingTap.begin(capture), "the recorder starts a keyboard tap")
        var leaked = 0
        _ = EventTap([.keyDown, .keyUp]) { _, event in
            leaked += 1
            return Unmanaged.passUnretained(event)
        }
        restart()
        EventTap.send(key(trigger))
        EventTap.send(key(12, flags: .maskShift))
        EventTap.send(key(12, down: false, flags: .maskShift))
        EventTap.send(key(trigger, down: false))
        EventTap.send(key(trigger))
        EventTap.send(key(trigger, down: false))
        EventTap.send(key(0, flags: .maskCommand))
        EventTap.send(key(0, down: false, flags: .maskCommand))
        suite.expect(captured.map { $0.0 } == [12, 0]
                && captured.map { $0.1 } == [.validMask, .command]
                && leaked == 0 && State.inputSourceChanges == 0 && service.soloWrites.isEmpty && !service.state.isHeld,
                     "recording owns Super key chords and solo taps after a remapper restart, preserves ordinary shortcuts, "
                     + "and leaks no keys to a later session listener")

        // The kernel can already be sending F18 while readback is pending.
        captured = []
        State.isEngaged = false
        EventTap.send(key(trigger))
        EventTap.send(key(1))
        EventTap.send(key(1, down: false))
        EventTap.send(key(trigger, down: false))
        suite.expect(captured.map { $0.0 } == [1] && captured.first?.1 == service.eventModifiers,
                     "recording a chord before mapping confirmation captures the modifiers and never F18")

        EventTap.send(key(trigger))
        restart()
        EventTap.send(key(2))
        EventTap.send(key(2, down: false))
        suite.expect(captured.last?.0 == 2 && captured.last?.1 == [],
                     "a replacement tap cannot inherit a held trigger whose release was lost")
        service.stop()
        EventTap.send(key(trigger))
        EventTap.send(key(trigger, down: false))
        suite.expect(captured.last?.0 == trigger && captured.last?.1 == [],
                     "F18 remains recordable once the Super Key stops")
        suite.expect(EventTap.chain.count == 2 && service.mouseTap == nil && !service.capturesMappedKeys,
                     "and takes both taps out when it stops, leaving the recorder and the listener")
        restart()
        EventTap.send(key(trigger))
        service.state.reset()
        _ = service.handle(type: .keyDown, event: key(trigger))
        EventTap.mayRun = false
        service.tap?.turnOff()
        suite.expect(!service.state.isHeld, "a gap may have hidden the release")
        captured = []
        EventTap.send(key(trigger))
        EventTap.send(key(trigger, down: false))
        suite.expect(captured.map { $0.0 } == [trigger],
                     "a disabled tap does not reserve F18")
        service.stop()

        suite.expect(EventTap.send(key(3, down: false)) != nil,
                     "recording passes the release of a key held before it began")
        captured = []
        EventTap.send(key(0))
        EventTap.send(key(1))
        suite.expect(captured.map { $0.0 } == [0, 1],
                     "recording reads a second key while the first is still down")
        ShortcutRecordingTap.end()
        let firstRepeat = key(0)
        firstRepeat.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        suite.expect(EventTap.send(key(1, down: false)) == nil && RecordingState.tap != nil
                     && EventTap.send(firstRepeat) == nil
                     && EventTap.send(key(0, down: false)) == nil && RecordingState.tap == nil,
                     "the tap drains both keys and tears down after the final release")

        // HID hardware carries mach ticks; synthetic events carry nanoseconds.
        // Both must keep the same 500 ms tap/hold boundary on Apple Silicon.
        let timebase = EventTimestamp.machTimebase
        let now = mach_absolute_time()
        for hardware in [true, false] {
            for duration in [UInt64(300_000_000), 700_000_000] {
                let remapper = SuperKeyService()
                remapper.start()
                State.inputSourceChanges = 0
                let startTicks = now - 1_000_000_000 * timebase.denom / timebase.numer
                let endTicks = startTicks + duration * timebase.denom / timebase.numer
                let start = hardware ? startTicks : EventTimestamp.nanoseconds(ticks: startTicks, timebase: timebase)
                let end = hardware ? endTicks : EventTimestamp.nanoseconds(ticks: endTicks, timebase: timebase)
                _ = remapper.handle(type: .keyDown, event: key(trigger, timestamp: start))
                _ = remapper.handle(type: .keyUp, event: key(trigger, down: false, timestamp: end))
                Queue.main.drain()
                let longHold = duration > 500_000_000
                suite.expect(remapper.soloWrites == (longHold ? [true] : [])
                        && State.inputSourceChanges == (longHold ? 0 : 1),
                             "solo tap/hold timing survives the HID stage (hardware: \(hardware), ns: \(duration))")
            }
        }
        checkCapsLock(suite)
        checkKeyboardWait(suite)
    }

    private static func checkKeyboardWait(_ suite: TestSuite) {
        EventTap.reset()
        func otherTap() -> EventTap { EventTap([.keyDown]) { _, event in Unmanaged.passUnretained(event) }! }
        let service = SuperKeyService()
        State.shared = service
        State.isEngaged = false
        service.isRunning = false
        service.capturesMappedKeys = false

        func drainMapping() {
            service.mappingQueue.drain()
            Queue.main.drain()
        }
        service.start()
        drainMapping()
        guard let tap = service.tap else { return suite.expect(false, "the Super key starts a tap") }
        suite.expect(tap.isEnabled && !service.isRunning
                     && !State.isEngaged && service.mappingFailure == nil,
                     "a launch without a keyboard keeps the tap available and reports no conflict")

        let trigger = SuperKeySupport.triggerKeyCode
        let down = key(trigger)
        let chord = key(8)
        let up = key(trigger, down: false)
        let raw = key(service.source.keyCode)
        raw.type = .flagsChanged
        let keysPassed = [down, chord, up, raw].allSatisfy {
            service.handle(type: $0.type, event: $0)?.takeUnretainedValue() === $0
        }
        var captured: [Int64] = []
        ShortcutRecordingTap.handler = { code, _, _ in captured.append(code) }
        _ = ShortcutRecordingTap.handle(type: .keyDown, event: down)
        _ = ShortcutRecordingTap.handle(type: .keyUp, event: up)
        ShortcutRecordingTap.handler = nil
        suite.expect(keysPassed && chord.flags.isEmpty && !service.state.isHeld
                     && service.keyboardTapForRecording == nil && captured == [trigger],
                     "an unverified keyboard keeps its native modifier and F18, including when recording a shortcut")
        service.mappingDidFinish(.applied, for: otherTap(), publishingRunState: true)
        suite.expect(!service.isRunning && !State.isEngaged && service.soloWrites.isEmpty,
                     "a confirmation for another tap cannot activate the waiting tap")
        func fireRetry() {
            Queue.main.advance()
            drainMapping()
        }
        fireRetry()
        suite.expect(service.presenceChecks == 1 && service.keyboardRetry != nil
                     && service.hidutilReads == 1 && service.repairs == 0 && !service.isRunning
                     && service.mappingFailure == nil,
                     "an absent HID keyboard keeps the service waiting without launching another mapping command")
        service.keyboards = [Keyboard(mapped: false)]
        service.presenceReadable = false
        var capturedDuringWrite = false
        service.onMappingWrite = {
            let modified = key(8)
            let intercepted = service.handle(type: .keyDown, event: down) == nil
            _ = service.handle(type: .keyDown, event: modified)
            _ = service.handle(type: .keyUp, event: up)
            capturedDuringWrite = intercepted && modified.flags == service.eventModifiers.cgFlags
                && service.keyboardTapForRecording === tap && !service.isRunning
        }
        fireRetry()
        service.onMappingWrite = nil
        suite.expect(service.presenceChecks == 2 && service.keyboardRetry == nil
                     && capturedDuringWrite && service.isRunning && State.isEngaged
                     && service.soloWrites == [false],
                     "when the HID probe is unreadable the late keyboard is checked, armed before writing and activated without a raw press")
        service.presenceReadable = true

        var recordedModifiers: [GlobalShortcutModifiers] = []
        ShortcutRecordingTap.handler = { _, modifiers, _ in recordedModifiers.append(modifiers) }
        _ = ShortcutRecordingTap.handle(type: .keyDown, event: down)
        func wakeWithoutKeyboard() {
            service.keyboards = []
            service.confirmMapping(for: tap, publishingRunState: false)
            drainMapping()
        }
        wakeWithoutKeyboard()
        suite.expect(!service.isRunning && !State.isEngaged && service.keyboardTapForRecording == nil
                     && service.tap === tap && service.keyboardRetry != nil,
                     "waking before the keyboard clears active status and releases F18 while waiting")
        service.keyboards = [Keyboard(mapped: false)]
        fireRetry()
        _ = ShortcutRecordingTap.handle(type: .keyDown, event: chord)
        ShortcutRecordingTap.handler = nil
        suite.expect(service.isRunning && service.soloWrites == [false, false] && recordedModifiers == [[]],
                     "reconnecting after wake completes startup and a recorder hold from the old keyboard is forgotten")

        wakeWithoutKeyboard()
        service.keyboards = [Keyboard(mapped: false)]
        service.onMappingWrite = { service.keyboards = [] }
        fireRetry()
        service.onMappingWrite = nil
        suite.expect(!service.capturesMappedKeys && service.keyboardRetry != nil
                     && !service.isRunning && service.mappingFailure == nil,
                     "disconnecting between write and readback releases F18 and returns to waiting")
        let writesBeforeConflict = service.repairs
        let foreign = Keyboard(mapped: false)
        foreign.mapping = [["HIDKeyboardModifierMappingSrc": NSNumber(value: service.source.usage),
                            "HIDKeyboardModifierMappingDst": NSNumber(value: 0x700000029)]]
        service.keyboards = [foreign]
        Queue.main.advance()
        service.mappingQueue.drain()
        suite.expect(!service.capturesMappedKeys && service.repairs == writesBeforeConflict,
                     "a conflict on the arriving device never arms the tap or reaches a mapping write")
        Queue.main.drain()
        suite.expect(!service.isRunning && service.mappingFailure == .foreignMapping
                     && service.keyboardTapForRecording == nil && service.keyboardRetry == nil,
                     "a keyboard arriving with a conflicting mapping is refused without capturing F18")
        let reads = service.hidutilReads
        fireRetry()
        suite.expect(service.hidutilReads == reads && !service.isRunning,
                     "a refused activation does not keep retrying after it stops")

        for alreadyQueued in [false, true] {
            let disabled = SuperKeyService()
            State.shared = disabled
            let tap = otherTap()
            disabled.tap = tap
            disabled.mappingDidFinish(.noKeyboard, for: tap, publishingRunState: true)
            let scheduled = disabled.keyboardRetry
            if alreadyQueued { Queue.main.advance() }
            disabled.stop()
            Queue.main.advance()
            disabled.mappingQueue.drain()
            suite.expect(scheduled?.isCancelled == true && disabled.presenceChecks == 0
                         && disabled.repairs == 0 && !disabled.isRunning,
                         "disabling cancels a pending keyboard check, including one already on the mapping queue")
        }
    }

    private static func checkCapsLock(_ suite: TestSuite) {
        let service = SuperKeyService()
        service.soloAction = .capsLock
        service.defaults.set(true, forKey: DefaultsKey.superKeyMappingApplied)
        service.defaults.set(SuperKeySource.capsLock.rawValue, forKey: DefaultsKey.superKeyMappedSource)
        EventTap.reset()
        func restart() {
            service.tap?.stop()
            service.tap = EventTap([.keyDown, .keyUp, .flagsChanged], handler: service.handle)
        }
        restart()
        let first = Keyboard(mapped: true)
        let second = Keyboard(mapped: true)
        service.keyboards = [first, second]
        let trigger = SuperKeySupport.triggerKeyCode
        func flagsChanged(_ source: SuperKeySource, _ flags: CGEventFlags) -> CGEvent? {
            let raw = key(source.keyCode, flags: flags)
            raw.type = .flagsChanged
            return EventTap.send(raw)
        }
        func tapAlone(flags: CGEventFlags = []) {
            EventTap.send(key(trigger, flags: flags))
            EventTap.send(key(trigger, down: false, flags: flags))
        }

        tapAlone()
        Queue.main.drain()
        let echo = flagsChanged(.capsLock, .maskAlphaShift)
        Clock.systemUptime += 1
        service.mappingQueue.drain()
        service.finishStart()
        suite.expect(echo == nil && first.lockOn && second.lockOn && service.soloWrites == [true]
                && first.deviceWrites.isEmpty && second.deviceWrites.isEmpty,
               "a delayed lock notification and a late mapping confirmation preserve the solo tap on both keyboards")

        // The other ordering: a raw notification runs between F18 down and up.
        EventTap.send(key(trigger, flags: .maskAlphaShift))
        _ = flagsChanged(.capsLock, .maskAlphaShift)
        service.mappingQueue.drain()
        EventTap.send(key(trigger, down: false, flags: .maskAlphaShift))
        Queue.main.drain()
        _ = flagsChanged(.capsLock, [])
        service.mappingQueue.drain()
        suite.expect(!first.lockOn && !second.lockOn && service.soloWrites == [true, false],
                     "the second solo tap turns capitals off with a raw event before release and another after it")

        tapAlone()
        Queue.main.drain()
        let native = Keyboard(mapped: false)
        native.lockOn = true
        native.lockReadable = false
        service.keyboards.append(native)
        _ = flagsChanged(.capsLock, [])
        service.mappingQueue.drain()
        suite.expect(native.deviceWrites == [false] && native.mapping == nil && first.lockOn && second.lockOn
                && service.repairs == 0 && service.soloWrites == [true, false, true],
               "an unmapped keyboard still gets its own reset when the lock read fails and remapping is throttled")
        Clock.systemUptime += service.mappingRepairInterval
        native.lockOn = true
        var resetBeforeMapping = false
        service.onMappingWrite = { resetBeforeMapping = !native.lockOn }
        _ = flagsChanged(.capsLock, .maskAlphaShift)
        service.mappingQueue.drain()
        service.onMappingWrite = nil
        let attachWrites = native.deviceWrites
        // An unreadable native lock is reset on each raw event and again
        // when performMapping checks the device immediately before the write.
        suite.expect(resetBeforeMapping && attachWrites == [false, false, false]
                && native.mapping != nil && service.repairs == 1
                && first.deviceWrites.isEmpty && second.deviceWrites.isEmpty,
               "a raw press on a new keyboard is neutralized before its mapping is installed")

        service.eventSource = .rightCommand
        service.lockReadable = false
        tapAlone(flags: .maskAlphaShift)
        Queue.main.drain()
        let passes = flagsChanged(.capsLock, .maskAlphaShift)
        _ = flagsChanged(.rightCommand, .maskAlphaShift)
        service.mappingQueue.drain()
        suite.expect(passes != nil && service.soloWrites == [true, false, true, false]
                && first.deviceWrites.isEmpty && native.deviceWrites == attachWrites,
               "a right Command solo tap can toggle capitals from the event flags and its raw key leaves the lock alone")

        service.eventSource = .capsLock
        native.mapping = nil
        native.lockOn = true
        _ = flagsChanged(.capsLock, .maskAlphaShift)
        tapAlone()
        restart()
        Queue.main.drain()
        service.mappingQueue.drain()
        suite.expect(native.lockOn && service.soloWrites == [true, false, true, false]
                && native.deviceWrites == attachWrites,
               "queued solo and raw Caps Lock work cannot change the keyboard after that tap has stopped")

        native.lockOn = false
        service.lockReadable = true
        tapAlone()
        tapAlone()
        native.lockOn = true
        _ = flagsChanged(.capsLock, .maskAlphaShift)
        Queue.main.drain()
        service.mappingQueue.drain()
        suite.expect(service.soloWrites.suffix(2) == [true, false] && !first.lockOn
                && !second.lockOn && !native.lockOn,
               "two queued solo releases toggle in order even if a later native key turns the lock on before main runs")

        restart()
        first.lockOn = true
        service.lockWritable = false
        let previousWrites = service.soloWrites
        tapAlone(flags: .maskAlphaShift)
        Queue.main.drain()
        service.lockWritable = true
        service.finishStart()
        suite.expect(!first.lockOn && service.soloWrites == previousWrites + [false],
                     "a failed solo write on a new tap cannot suppress its initial reset")
    }
}
