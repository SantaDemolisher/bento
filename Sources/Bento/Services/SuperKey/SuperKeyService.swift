// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import CoreGraphics
import HIDEventSystem
import IOKit
import IOKit.hidsystem

/// The outcome of one mapping write. A missing keyboard is a transient
/// "not yet", not a refusal to show.
enum SuperKeyMappingResult: Equatable {
    case applied
    case noKeyboard
    case failed(SuperKeyMappingFailure)
}

/// Turns one key into the user's chosen modifiers: hidutil maps the source to
/// F18, and an event tap swallows F18 and adds the modifiers to whatever is
/// pressed while it is down. The mapping is taken back out whenever the
/// feature stops or the app quits, and is never applied without
/// Accessibility, so the source is never left as a dead key.
final class SuperKeyService: ObservableObject {
    static let shared = SuperKeyService()

    /// True while the tap is up and the mapping applied.
    @Published private(set) var isRunning = false
    @Published private(set) var isPausedForApplication = false
    @Published private(set) var mappingFailure: SuperKeyMappingFailure?
    @Published private(set) var modifiers = SuperKeySupport.defaultModifiers
    @Published private(set) var source = SuperKeySource.capsLock

    /// Published on the main thread after the system confirms the mapping.
    private(set) static var isEngaged = false

    /// The recorder sits ahead of our tap and must handle the same F18 events.
    var keyboardTapForRecording: EventTap? {
        guard let keyboard = stateLock.withLock({ capturesMappedKeys ? tap : nil }), keyboard.isEnabled
        else { return nil }
        return keyboard
    }

    /// True when the key was released; false when the hold was cancelled.
    var onHoldEnded: ((_ released: Bool) -> Void)?
    var isHeld: Bool { stateLock.withLock { state.isHeld } }

    private let hidutilPath = "/usr/bin/hidutil"
    private let keyboardMatch = "keyboard"

    private static let thread = InputThread("Bento Super Key")
    /// Protected by stateLock. Mapping work belongs to the tap it was asked
    /// for, and is dropped once a stop or a new tap has replaced that.
    private var tap: EventTap?
    private var mouseTap: EventTap?
    private static let mouseDownTypes: [CGEventType] = [
        .leftMouseDown, .rightMouseDown, .otherMouseDown,
    ]
    private let stateLock = NSLock()
    private var state = SuperKeySupport.State()
    /// Protected by stateLock. F18 is ours only once we write the mapping.
    private var capturesMappedKeys = false
    private var soloAction: SuperKeySoloAction = .none
    private var eventModifiers = SuperKeySupport.defaultModifiers
    private var eventSource = SuperKeySource.capsLock
    // Protected by stateLock. Orders Caps Lock events across the hop to main.
    private var rawCapsLockCount: UInt = 0
    private var soloCapsLockWrite: (tap: EventTap, count: UInt, on: Bool)?
    private var wakeObserver: NSObjectProtocol?
    private var exceptionObservation: AnyCancellable?
    /// Serial, so an apply and a clear never cross.
    private let mappingQueue = DispatchQueue(label: "com.sachinmitra.bento.superkey-mapping")
    /// Clears the mapping if this process is killed.
    private var mappingGuard: SuperKeyMappingGuard.Handle?
    /// Throttles repairs for a keyboard that arrives unmapped.
    private var lastMappingAt: TimeInterval = 0
    /// Makes a stop enqueue a clear behind a queued apply.
    private var pendingMappingEnableCount = 0
    private let mappingRepairInterval: TimeInterval = 3
    /// Main thread; scheduled only while no keyboard is present.
    private var keyboardRetry: DispatchWorkItem?
    private var keyboardRetryDelay: TimeInterval = 0.25
    /// Lets go of a press whose release never arrived, so the modifiers do
    /// not ride every keystroke from then on.
    private var heldKeyWatchdog: DispatchWorkItem?
    /// How often a held key is re-checked against the hardware (F18 does not
    /// autorepeat), from the first-repeat delay, bounded to 3...30 s.
    private var heldKeyTimeout: TimeInterval {
        let firstRepeat = NSEvent.keyRepeatDelay
        guard firstRepeat.isFinite, firstRepeat > 0 else { return 3 }
        return min(30, max(3, firstRepeat * 2))
    }

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in self?.syncWithPreferences() }
    }

    func syncWithPreferences() {
        let defaults = UserDefaults.standard
        let action = SuperKeySoloAction.sanitized(
            defaults.string(forKey: DefaultsKey.superKeySoloAction)
        )
        let modifiers = SuperKeySupport.modifiers(
            from: defaults.string(forKey: DefaultsKey.superKeyModifiers)
        )
        let source = SuperKeySource.sanitized(
            defaults.string(forKey: DefaultsKey.superKeySource)
        )
        let sourceChanged = self.source != source
        stateLock.withLock {
            soloAction = action
            eventModifiers = modifiers
            eventSource = source
        }
        self.modifiers = modifiers
        self.source = source
        let enabled = AppFeature.superKey.isAvailable
            && defaults.bool(forKey: DefaultsKey.superKeyEnabled)
            && SessionActivity.shared.isActive
        syncExceptionMonitoring(enabled: enabled && AXIsProcessTrusted())
        guard enabled, !isPausedForApplication else {
            stop()
            return
        }
        // A tap the system disabled may have missed a release; start over.
        if sourceChanged || tap?.isEnabled == false || mouseTap?.isEnabled == false { stop() }
        start()
    }

    /// Quitting clears the mapping synchronously.
    func suspend() {
        syncExceptionMonitoring(enabled: false)
        stop(synchronously: true)
    }

    private func syncExceptionMonitoring(enabled: Bool) {
        let exceptions = MouseAppExceptions.shared
        if enabled {
            if exceptionObservation == nil {
                exceptionObservation = exceptions.$runningScopes
                    .map { $0.contains(.superKey) }
                    .removeDuplicates()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.syncWithPreferences() }
            }
        } else {
            exceptionObservation = nil
        }
        // Tracking outlives a pause: the final app exit must restart the key.
        exceptions.setSourceTracking(enabled, for: .superKey)
        let paused = enabled && exceptions.runningScopes.contains(.superKey)
        if isPausedForApplication != paused { isPausedForApplication = paused }
    }

    private func start() {
        guard tap == nil else { return startMouseTap() }
        // Without Accessibility a mapping alone would be a dead key; this
        // also clears one left by a killed run.
        guard AXIsProcessTrusted() else {
            clearLeftoverMapping()
            isRunning = false
            return
        }
        forgetHeldKey()
        // The HID tail runs before every session consumer but after raw
        // filters and shortcut recording.
        guard let tap = EventTap([.keyDown, .keyUp, .flagsChanged], at: .cghidEventTap, place: .tailAppendEventTap,
                                 on: Self.thread, resumes: tapMayResume, lost: syncWithPreferences,
                                 handler: handle) else {
            clearLeftoverMapping()
            isRunning = false
            Self.isEngaged = false
            setMappingFailure(.keyboardTapRefused)
            return
        }
        stateLock.withLock { self.tap = tap }
        startMouseTap()
        confirmMapping(for: tap, publishingRunState: true)
    }

    /// Drag chords read modifiers off the mouse-down, so presses are stamped
    /// at the HID stage too. Moves and drags stay out of it to avoid per-move
    /// tap work.
    private func startMouseTap() {
        guard mouseTap == nil else { return }
        mouseTap = EventTap(Self.mouseDownTypes, at: .cghidEventTap, on: Self.thread, resumes: tapMayResume,
                            lost: syncWithPreferences, handler: handle)
    }

    private func tapMayResume() -> Bool {
        forgetHeldKey()
        return EventTap.mayRun
    }

    private func stop(synchronously: Bool = false) {
        cancelKeyboardWait()
        let stopped = stateLock.withLock { () -> EventTap? in
            defer { tap = nil }
            capturesMappedKeys = false
            return tap
        }
        stopped?.stop()
        mouseTap?.stop()
        mouseTap = nil
        forgetHeldKey()
        Self.isEngaged = false
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        clearLeftoverMapping(synchronously: synchronously)
        isRunning = false
        setMappingFailure(nil)
    }

    /// Also clears a mapping left behind by a killed run.
    private func clearLeftoverMapping(synchronously: Bool = false) {
        let mappingMayBeApplied = UserDefaults.standard.bool(
            forKey: DefaultsKey.superKeyMappingApplied
        ) || stateLock.withLock { pendingMappingEnableCount > 0 }
        if mappingMayBeApplied {
            applyMapping(false, synchronously: synchronously)
        }
    }

    /// Sleep can bring the keyboard back without the mapping.
    private func observeWake() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, let tap = self.tap else { return }
            self.confirmMapping(for: tap, publishingRunState: false)
        }
    }

    // MARK: - The key mapping

    private func applyMapping(_ enabled: Bool,
                              for expectedTap: EventTap? = nil,
                              checkingKeyboardPresence: Bool = false,
                              synchronously: Bool = false,
                              completion: ((SuperKeyMappingResult) -> Void)? = nil) {
        let source = stateLock.withLock { eventSource }
        stateLock.withLock {
            lastMappingAt = ProcessInfo.processInfo.systemUptime
            if enabled { pendingMappingEnableCount += 1 }
        }
        let work = { [weak self] in
            guard let self else { return }
            defer {
                if enabled {
                    self.stateLock.withLock { self.pendingMappingEnableCount -= 1 }
                }
            }
            if enabled {
                guard let expectedTap, self.isCurrent(expectedTap) else { return }
            }
            let defaults = UserDefaults.standard
            let previousMarker = defaults.bool(forKey: DefaultsKey.superKeyMappingApplied)
            let ownedSource = previousMarker ? SuperKeySource.sanitized(
                defaults.string(forKey: DefaultsKey.superKeyMappedSource)
            ) : nil
            let result: SuperKeyMappingResult
            if checkingKeyboardPresence, Self.hasKeyboardService() == false {
                result = .noKeyboard
            } else {
                result = self.performMapping(enabled, source: source, ownedSource: ownedSource,
                                             for: expectedTap)
            }
            if enabled, result == .noKeyboard {
                self.stateLock.withLock { self.capturesMappedKeys = false }
            }
            if !enabled {
                let guardConfirmed = self.mappingGuard?.stop() ?? false
                self.mappingGuard = nil
                let marker = SuperKeySupport.mappingMarkerAfterClear(
                    previous: previousMarker,
                    readbackConfirmed: result == .applied || guardConfirmed
                )
                defaults.set(marker, forKey: DefaultsKey.superKeyMappingApplied)
                if !marker { defaults.removeObject(forKey: DefaultsKey.superKeyMappedSource) }
            }
            if let completion {
                DispatchQueue.main.async { completion(result) }
            }
        }
        if synchronously {
            mappingQueue.sync(execute: work)
        } else {
            mappingQueue.async(execute: work)
        }
    }

    /// Applies or clears the mapping. System Settings' Modifier Keys rules are
    /// per-connection in hidd, so hidutil cannot see them.
    private func performMapping(_ enabled: Bool,
                                source: SuperKeySource,
                                ownedSource: SuperKeySource?,
                                for expectedTap: EventTap?) -> SuperKeyMappingResult {
        let report = Shell.run(
            hidutilPath,
            ["property", "--matching", keyboardMatch,
             "--get", SuperKeySupport.userMappingProperty]
        )
        guard report.status == 0 else { return .failed(.systemRefused) }
        let existing: [SuperKeyMapping]
        switch SuperKeySupport.readMappings(
            report.output,
            property: SuperKeySupport.userMappingProperty,
            ownedSource: ownedSource
        ) {
        case .noKeyboard:
            return .noKeyboard
        case .foreignMapping:
            return .failed(.foreignMapping)
        case .unreadable:
            return .failed(.systemRefused)
        case .consistent(let mappings):
            existing = mappings
        }
        guard !enabled || !SuperKeySupport.hasMappingConflict(
            in: existing,
            source: source,
            ownedSource: ownedSource
        )
        else { return .failed(.foreignMapping) }
        let wanted = SuperKeySupport.mappings(
            enablingSuperKey: enabled,
            existing: existing,
            source: source,
            ownedSource: ownedSource
        )
        if !enabled, ownedSource == nil,
           SuperKeySupport.mappingsMatch(existing, wanted) { return .applied }
        var startedGuard = false
        var mappingConfirmed = false
        if enabled {
            if let mappingGuard, mappingGuard.source != source {
                guard mappingGuard.stop() else { return .failed(.systemRefused) }
                self.mappingGuard = nil
            }
            if mappingGuard == nil {
                guard let guardHandle = SuperKeyMappingGuard.start(source: source) else {
                    return .failed(.systemRefused)
                }
                mappingGuard = guardHandle
                startedGuard = true
            }
            // Write-ahead marker, so a crash mid-write is cleaned up next launch.
            UserDefaults.standard.set(true, forKey: DefaultsKey.superKeyMappingApplied)
            UserDefaults.standard.set(source.rawValue, forKey: DefaultsKey.superKeyMappedSource)
        }
        defer {
            if startedGuard, !mappingConfirmed {
                stateLock.withLock { capturesMappedKeys = false }
                let cleared = mappingGuard?.stop() ?? false
                mappingGuard = nil
                if cleared {
                    UserDefaults.standard.set(false, forKey: DefaultsKey.superKeyMappingApplied)
                    UserDefaults.standard.removeObject(forKey: DefaultsKey.superKeyMappedSource)
                }
            }
        }
        // Clear a new keyboard's native lock while it is still unmapped.
        if enabled, source == .capsLock,
           !SuperKeySupport.mappingReportConfirms(report.output, expected: wanted) {
            clearUnmappedCapsLock(reportedOn: false)
        }
        if enabled {
            let armed = stateLock.withLock { () -> Bool in
                guard let tap, tap === expectedTap else { return false }
                capturesMappedKeys = true
                return true
            }
            guard armed else { return .failed(.systemRefused) }
        }
        let write = Shell.run(
            hidutilPath,
            ["property", "--matching", keyboardMatch,
             "--set", SuperKeySupport.mappingArgument(wanted)]
        )
        guard write.status == 0 else { return .failed(.systemRefused) }
        let readback = Shell.run(
            hidutilPath,
            ["property", "--matching", keyboardMatch,
             "--get", SuperKeySupport.userMappingProperty]
        )
        guard readback.status == 0 else { return .failed(.systemRefused) }
        mappingConfirmed = SuperKeySupport.mappingReportConfirms(readback.output, expected: wanted)
        if enabled, !mappingConfirmed, SuperKeySupport.reportsNoKeyboard(readback.output) {
            return .noKeyboard
        }
        return mappingConfirmed ? .applied : .failed(.systemRefused)
    }

    private func isCurrent(_ expectedTap: EventTap) -> Bool {
        stateLock.withLock { tap === expectedTap }
    }

    private func confirmMapping(for expectedTap: EventTap, publishingRunState: Bool,
                                checkingKeyboardPresence: Bool = false) {
        applyMapping(true, for: expectedTap,
                     checkingKeyboardPresence: checkingKeyboardPresence) { [weak self] result in
            self?.mappingDidFinish(result, for: expectedTap, publishingRunState: publishingRunState)
        }
    }

    private func mappingDidFinish(_ result: SuperKeyMappingResult, for expectedTap: EventTap,
                                  publishingRunState: Bool) {
        guard isCurrent(expectedTap) else { return }
        switch result {
        case .applied:
            cancelKeyboardWait()
            setMappingFailure(nil)
            if publishingRunState || !isRunning { finishStart() }
        case .noKeyboard:
            if keyboardRetry == nil {
                forgetHeldKey()
                ShortcutRecordingTap.resetSuperKey()
                isRunning = false
                Self.isEngaged = false
            }
            setMappingFailure(nil)
            waitForKeyboard(for: expectedTap)
        case .failed(let failure):
            if publishingRunState || keyboardRetry != nil {
                stop()
            } else {
                // Other keyboards can still be using a previously confirmed mapping.
                isRunning = false
            }
            setMappingFailure(failure)
        }
    }

    private func waitForKeyboard(for expectedTap: EventTap) {
        keyboardRetry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.confirmMapping(for: expectedTap, publishingRunState: true, checkingKeyboardPresence: true)
        }
        keyboardRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + keyboardRetryDelay, execute: work)
        keyboardRetryDelay = min(mappingRepairInterval, keyboardRetryDelay * 2)
    }

    private func cancelKeyboardWait() {
        keyboardRetry?.cancel()
        keyboardRetry = nil
        keyboardRetryDelay = 0.25
    }

    /// Nil when enumeration fails; only a known absence skips hidutil.
    private static func hasKeyboardService() -> Bool? {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        defer { withExtendedLifetime(client) {} }
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return nil }
        for service in services where IOHIDServiceClientConformsTo(
            service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)
        ) != 0 {
            // hidutil matches the primary usage, unlike ConformsTo.
            guard let page = IOHIDServiceClientCopyProperty(service, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber,
                  let usage = IOHIDServiceClientCopyProperty(service, kIOHIDPrimaryUsageKey as CFString) as? NSNumber
            else { return nil }
            if page.uint32Value == UInt32(kHIDPage_GenericDesktop),
               usage.uint32Value == UInt32(kHIDUsage_GD_Keyboard) { return true }
        }
        return false
    }

    private func finishStart() {
        // Caps Lock left on would have no way back once the key stops locking.
        let soloTapWrote = stateLock.withLock { soloCapsLockWrite.map { $0.tap === tap } ?? false }
        if source == .capsLock, !soloTapWrote {
            setCapsLock(false)
        }
        observeWake()
        isRunning = true
        Self.isEngaged = true
    }

    /// Avoids redrawing Settings on every repair.
    private func setMappingFailure(_ failure: SuperKeyMappingFailure?) {
        guard mappingFailure != failure else { return }
        mappingFailure = failure
    }

    /// A raw source press means a keyboard arrived unmapped; remap at most
    /// once per `mappingRepairInterval`.
    private func repairMappingIfStale(rawCapsLockOn: Bool?) {
        guard let tap = stateLock.withLock({ self.tap }) else { return }
        if let rawCapsLockOn {
            // Even a throttled repair neutralizes a new keyboard's lock.
            mappingQueue.async { [weak self] in
                guard let self, self.isCurrent(tap) else { return }
                self.clearUnmappedCapsLock(reportedOn: rawCapsLockOn)
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        let shouldRepair = stateLock.withLock {
            now - lastMappingAt >= mappingRepairInterval
        }
        if shouldRepair {
            confirmMapping(for: tap, publishingRunState: false)
        }
    }

    // MARK: - The tap

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let source = stateLock.withLock { eventSource }
        let event0 = SuperKeyService.classify(type: type, source: source, event: event)
        guard let decision = stateLock.withLock({ () -> SuperKeySupport.Decision? in
            guard state.shouldCapture(event0, enabled: capturesMappedKeys) else { return nil }
            return state.decide(event0)
        }) else { return Unmanaged.passUnretained(event) }
        // Only the key's own events arm the watchdog; other typing must not
        // keep a stuck hold alive.
        switch event0 {
        case .triggerDown:
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stateLock.withLock({ self.tap != nil && self.state.isHeld }) else { return }
                self.armHeldKeyWatchdog()
            }
        case .triggerUp:
            DispatchQueue.main.async { [weak self] in
                self?.cancelHeldKeyWatchdog()
                self?.onHoldEnded?(true)
            }
        case .otherKey, .otherModifier, .sourceKey:
            break
        }
        switch decision {
        case .pass:
            return Unmanaged.passUnretained(event)
        case .swallow:
            return nil
        case .addModifiers:
            let modifierFlags = stateLock.withLock { eventModifiers.cgFlags }
            event.flags = event.flags.union(modifierFlags)
            return Unmanaged.passUnretained(event)
        case .soloTap(repeated: let repeated):
            performSoloAction(longHold: false, repeated: repeated, flags: event.flags)
            return nil
        case .soloHold(repeated: let repeated):
            performSoloAction(longHold: true, repeated: repeated, flags: event.flags)
            return nil
        case .interceptAndRemap:
            if source == .capsLock { stateLock.withLock { rawCapsLockCount &+= 1 } }
            repairMappingIfStale(rawCapsLockOn: source == .capsLock ? event.flags.contains(.maskAlphaShift) : nil)
            return nil
        }
    }

    // MARK: - A press whose release never came

    private func armHeldKeyWatchdog() {
        heldKeyWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reevaluateHold() }
        heldKeyWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + heldKeyTimeout, execute: work)
    }

    /// Keeps a hold whose key is physically down; otherwise lets go.
    private func reevaluateHold() {
        guard stateLock.withLock({ tap != nil && state.isHeld }) else { return forgetHeldKey() }
        readPhysicalKeyDown { [weak self] physicalKeyDown in
            guard let self else { return }
            let stateThinksHeld = self.stateLock.withLock { self.state.isHeld }
            let tapAlive = self.stateLock.withLock { self.tap != nil }
            switch SuperKeySupport.heldKeyWatchdogOutcome(physicalKeyDown: physicalKeyDown,
                                                          stateThinksHeld: stateThinksHeld,
                                                          tapAlive: tapAlive) {
            case .reArm:
                self.armHeldKeyWatchdog()
            case .forget:
                self.forgetHeldKey()
            }
        }
    }

    /// Reads F18's hardware state off the main thread (keyState from a main
    /// queue block deadlocks); only `.hidSystemState` sees the remapped key.
    private func readPhysicalKeyDown(_ handler: @escaping (Bool) -> Void) {
        let key = CGKeyCode(SuperKeySupport.triggerKeyCode)
        DispatchQueue.global(qos: .userInitiated).async {
            let physicalKeyDown = CGEventSource.keyState(.hidSystemState, key: key)
            DispatchQueue.main.async { handler(physicalKeyDown) }
        }
    }

    private func cancelHeldKeyWatchdog() {
        heldKeyWatchdog?.cancel()
        heldKeyWatchdog = nil
    }

    /// State resets synchronously; callbacks run on the main thread.
    private func forgetHeldKey() {
        let wasHeld = stateLock.withLock { () -> Bool in
            let held = state.isHeld
            state.reset()
            return held
        }
        let notify = { [weak self] in
            self?.cancelHeldKeyWatchdog()
            if wasHeld { self?.onHoldEnded?(false) }
        }
        if Thread.isMainThread {
            notify()
        } else {
            DispatchQueue.main.async(execute: notify)
        }
    }

    private static func classify(type: CGEventType, source: SuperKeySource,
                                 event: CGEvent) -> SuperKeySupport.Event {
        // Before the keycode read: a mouse event's keycode reads as 0 (A).
        if mouseDownTypes.contains(type) { return .otherKey }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged {
            return keyCode == source.keyCode ? .sourceKey : .otherModifier
        }
        guard keyCode == SuperKeySupport.triggerKeyCode else { return .otherKey }
        let timestamp = EventTimestamp.nanoseconds(of: event)
        if type == .keyDown {
            return .triggerDown(
                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                hasPrimaryModifiers: !GlobalShortcutModifiers(cgFlags: event.flags).isEmpty,
                timestamp: timestamp
            )
        }
        return .triggerUp(timestamp: timestamp)
    }

    // MARK: - Tapped on its own

    private func performSoloAction(longHold: Bool, repeated: Bool, flags: CGEventFlags) {
        let action = stateLock.withLock { soloAction }
        switch SuperKeySupport.soloEffect(action: action,
                                          longHold: longHold,
                                          repeated: repeated) {
        case .none:
            return
        case .escape:
            runOnMainIfNeeded { _ = Self.postKey(CGKeyCode(kVK_Escape)) }
        case .capsLock:
            toggleCapsLock(flags: flags)
        case .inputSource:
            // Synchronous, so the next keystroke lands in the new source.
            Self.selectNextInputSource()
        }
    }

    private func runOnMainIfNeeded(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private static func postKey(_ keyCode: CGKeyCode) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return false }
        // The HID source can inherit a still-held physical modifier.
        down.flags = []
        up.flags = []
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
        return true
    }

    /// Selects the next enabled source directly, like the Input menu does.
    private static func selectNextInputSource() {
        let apply = {
            let sources = InputSourceSelection.selectableInputSources()
            let ids = sources.compactMap {
                InputSourceSelection.inputSourceString($0, property: kTISPropertyInputSourceID)
            }
            guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
            let currentID = InputSourceSelection.inputSourceString(current, property: kTISPropertyInputSourceID)
            guard let nextID = SuperKeySupport.nextInputSourceID(currentID: currentID,
                                                                 enabledIDs: ids),
                  let next = sources.first(where: {
                      InputSourceSelection.inputSourceString($0, property: kTISPropertyInputSourceID) == nextID
                  })
            else { return }
            _ = TISSelectInputSource(next)
        }
        // TIS is main-thread only; sync keeps the switch ahead of the next key.
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.sync(execute: apply)
        }
    }

    // MARK: - Caps Lock itself

    private func toggleCapsLock(flags: CGEventFlags) {
        let atRelease = stateLock.withLock { (tap: tap, raw: rawCapsLockCount, write: soloCapsLockWrite?.count) }
        runOnMainIfNeeded {
            guard let tap = atRelease.tap, self.isCurrent(tap) else { return }
            let (rawCount, lastWrite) = self.stateLock.withLock { (self.rawCapsLockCount, self.soloCapsLockWrite) }
            let wasOn: Bool
            if let lastWrite, lastWrite.tap === tap, lastWrite.count != atRelease.write {
                wasOn = lastWrite.on  // An earlier queued solo action just ran.
            } else if rawCount != atRelease.raw {
                wasOn = flags.contains(.maskAlphaShift)  // The live lock can already reflect a later raw press.
            } else {
                wasOn = self.capsLockIsOn() ?? flags.contains(.maskAlphaShift)
            }
            if self.setCapsLock(!wasOn) {
                self.stateLock.withLock {
                    self.soloCapsLockWrite = (tap, (lastWrite?.count ?? 0) &+ 1, !wasOn)
                }
            }
        }
    }

    /// Clears the lock only on keyboards that still have a native Caps Lock,
    /// so a solo tap on another device survives.
    private func clearUnmappedCapsLock(reportedOn: Bool) {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        // The services read and write properties through their client's connection.
        defer { withExtendedLifetime(client) {} }
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        for keyboard in services {
            guard IOHIDServiceClientConformsTo(keyboard, UInt32(kHIDPage_GenericDesktop),
                                               UInt32(kHIDUsage_GD_Keyboard)) != 0 else { continue }
            let mapping = IOHIDServiceClientCopyProperty(keyboard, SuperKeySupport.userMappingProperty as CFString)
            guard SuperKeySupport.hasNativeCapsLock(in: mapping) else { continue }
            let lockKey = "HIDCapsLockState" as CFString
            if reportedOn || IOHIDServiceClientCopyProperty(keyboard, lockKey) as? Bool != false {
                _ = IOHIDServiceClientSetProperty(keyboard, lockKey, kCFBooleanFalse)
            }
        }
    }

    private func withHIDSystem<T>(_ body: (io_connect_t) -> T?) -> T? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS
        else { return nil }
        defer { IOServiceClose(connection) }
        return body(connection)
    }

    private func capsLockIsOn() -> Bool? {
        withHIDSystem { connection in
            var state = false
            guard IOHIDGetModifierLockState(connection, Int32(kIOHIDCapsLockState), &state) == KERN_SUCCESS
            else { return nil }
            return state
        }
    }

    @discardableResult private func setCapsLock(_ on: Bool) -> Bool {
        withHIDSystem { connection in
            IOHIDSetModifierLockState(connection, Int32(kIOHIDCapsLockState), on) == KERN_SUCCESS
        } ?? false
    }
}
