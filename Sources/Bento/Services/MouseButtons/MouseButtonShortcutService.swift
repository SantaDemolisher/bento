// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Combine
import CoreGraphics

/// Types a keyboard shortcut when an extra mouse button is pressed; the
/// mapped button's whole click is consumed. One button may instead hold and
/// drag for Spaces and Mission Control: that press is only held back, and
/// becomes an ordinary click again if released without moving.
final class MouseButtonShortcutService: ObservableObject {
    static let shared = MouseButtonShortcutService()
    /// Marks a press this service replays, so its own tap lets it through.
    private static let replayedPressMarker: Int64 = 0x564F5253
    private(set) static var hasActiveSideWheelInterest = false

    @Published private(set) var isRunning = false
    /// The last extra button or side-wheel direction seen while Settings captures.
    @Published private(set) var lastInputSeen: Int64?

    /// While Settings captures a press, the other button-owning taps let
    /// every extra button through to this service. Main thread only.
    private(set) static var isCaptureActive = false

    private var mappings: [Int64: GlobalShortcut] = [:]
    private var tap: EventTap?
    private var tapIncludesSideWheel = false
    private var isCapturing = false
    private var isCapturingSpacesGesture = false
    /// Buttons whose Down was consumed; their Drag and Up are consumed too,
    /// so a mapping removed mid-press never leaks half a click.
    private var consumedButtons: Set<Int64> = []
    /// The tap only waits for the Up of a consumed press; no new press is claimed.
    private var isDraining = false
    private var restartAfterDrain = false
    /// Keeps side-wheel input from claiming a trackpad's phaseless tail.
    private var lastGesturePhaseTimestamp: UInt64?
    private var wantsSideWheelEvents = false
    private var sideWheelGesture = MouseButtonShortcutSupport.SideWheelGestureGate()
    private var spacesButton: Int64?
    private var spacesGesture: SpacesGesturePress?

    /// A held press that may still become a drag; `down` is replayed if it never does.
    private struct SpacesGesturePress {
        let button: Int64
        let down: CGEvent
        let followsDrag: Bool
        var tracker: MouseSpacesGestureSupport.Tracker
    }

    private init() {
        // A switched-away session must not keep a filter tap alive.
        SessionActivity.shared.onChange { [weak self] active in
            guard let self else { return }
            if active {
                self.syncWithPreferences()
            } else {
                self.tearDownTap(replayPendingSpacesPress: false)
            }
        }
    }

    func syncWithPreferences() {
        let defaults = UserDefaults.standard
        mappings = MouseButtonShortcutSupport.decode(
            defaults.dictionary(forKey: DefaultsKey.mouseButtonShortcuts) as? [String: String])
        wantsSideWheelEvents = isEnabled && (isCapturing
            || mappings[MouseButtonShortcutSupport.sideWheelLeftInput] != nil
            || mappings[MouseButtonShortcutSupport.sideWheelRightInput] != nil)
        spacesButton = MouseButtonShortcutSupport.spacesGestureButton()
        guard EventTap.mayRun else {
            tearDownTap(replayPendingSpacesPress: false)
            return
        }
        if let spacesGesture, spacesGesture.button != spacesButton {
            flushSpacesPress()
        }
        guard isWanted else {
            stop()
            return
        }
        // A tap the system disabled never revives on its own and can no
        // longer deliver a pending Up, so rebuild it rather than drain it.
        if tap?.isEnabled == false { tearDownTap(replayPendingSpacesPress: false) }
        if isDraining, tap != nil {
            restartAfterDrain = true
            return
        }
        start()
    }

    private var isEnabled: Bool {
        AppFeature.mouseButtonShortcuts.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled)
    }

    private var isWanted: Bool {
        (isEnabled && !mappings.isEmpty) || isCapturing || spacesButton != nil
    }

    /// Stops the tap now, without waiting for a pending Up.
    func suspend() {
        tearDownTap(replayPendingSpacesPress: EventTap.mayRun)
    }

    /// Starts and stops reporting which extra button arrives, for Settings.
    func setCapturing(_ capturing: Bool, forSpacesGesture: Bool = false) {
        let capturesSpaces = capturing && forSpacesGesture
        guard isCapturing != capturing || isCapturingSpacesGesture != capturesSpaces else { return }
        isCapturing = capturing
        isCapturingSpacesGesture = capturesSpaces
        Self.isCaptureActive = capturing
        lastInputSeen = nil
        syncWithPreferences()
    }

    private func start() {
        if tap != nil, tapIncludesSideWheel != wantsSideWheelEvents {
            if !consumedButtons.isEmpty {
                Self.hasActiveSideWheelInterest = false
                MouseAppExceptions.shared.setSourceTracking(false, for: .buttonShortcuts)
                isDraining = true
                restartAfterDrain = true
                isRunning = false
                return
            }
            tearDownTap()
        }
        if tap == nil {
            tap = EventTap([.otherMouseDown, .otherMouseUp, .otherMouseDragged]
                            + (wantsSideWheelEvents ? [.scrollWheel] : []),
                           resumes: resumesAfterGap,
                           lost: { [unowned self] in
                               tearDownTap(replayPendingSpacesPress: false)
                               syncWithPreferences()
                           }, handler: handle)
            tapIncludesSideWheel = tap != nil && wantsSideWheelEvents
        }
        isRunning = tap != nil
        Self.hasActiveSideWheelInterest = tapIncludesSideWheel
        MouseAppExceptions.shared.setSourceTracking(tapIncludesSideWheel, for: .buttonShortcuts)
    }

    /// Releases may have gone by unseen while macOS had the tap turned off.
    private func resumesAfterGap() -> Bool {
        sideWheelGesture.reset()
        flushSpacesPress()
        // Keep custody only of buttons still held.
        consumedButtons = consumedButtons.filter {
            MouseButtonShortcutSupport.isPressed($0, pressedButtons: NSEvent.pressedMouseButtons)
        }
        let onlyDrains = !isWanted || restartAfterDrain
        guard EventTap.mayRun, !onlyDrains || !consumedButtons.isEmpty else { return false }
        if onlyDrains {
            isDraining = true
            isRunning = false
        }
        return true
    }

    private func stop() {
        Self.hasActiveSideWheelInterest = false
        MouseAppExceptions.shared.setSourceTracking(false, for: .buttonShortcuts)
        restartAfterDrain = false
        // Stay up in drain mode until a consumed press releases, or the
        // app would receive half a click; handle() finishes the teardown.
        if !consumedButtons.isEmpty, tap != nil {
            isDraining = true
            isRunning = false
            return
        }
        tearDownTap()
    }

    private func tearDownTap(replayPendingSpacesPress: Bool = true) {
        Self.hasActiveSideWheelInterest = false
        MouseAppExceptions.shared.setSourceTracking(false, for: .buttonShortcuts)
        if replayPendingSpacesPress {
            flushSpacesPress()
        } else {
            spacesGesture = nil
        }
        tap?.stop()
        tap = nil
        tapIncludesSideWheel = false
        consumedButtons.removeAll()
        lastGesturePhaseTimestamp = nil
        sideWheelGesture.reset()
        isDraining = false
        restartAfterDrain = false
        isRunning = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .scrollWheel {
            return handleSideWheel(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.replayedPressMarker {
            return Unmanaged.passUnretained(event)
        }
        let button = event.getIntegerValueField(.mouseEventButtonNumber)

        if type == .otherMouseDown {
            if isDraining {
                return Unmanaged.passUnretained(event)
            }
            if isCapturing {
                // Capture reports every button, even one it will refuse, and
                // consumes the ones it can bind. The middle button is only
                // captured for the Spaces drag.
                let consumesPress = isCapturingSpacesGesture
                    ? MouseSpacesGestureSupport.canBind(button)
                    : MouseButtonShortcutSupport.canMap(button)
                // Publishing can finish capture synchronously. Take custody
                // first so stopping capture still drains this press's release.
                if consumesPress { consumedButtons.insert(button) }
                lastInputSeen = button
                return consumesPress ? nil : Unmanaged.passUnretained(event)
            }
            // Excepted apps keep their buttons; capture above still works there.
            guard !MouseAppExceptions.shared.excludesActionTarget(.buttonShortcuts, at: event.location) else {
                return Unmanaged.passUnretained(event)
            }
            if button == spacesButton {
                return armSpacesGesture(event, button: button)
            }
            guard let shortcut = MouseButtonShortcutSupport.firesShortcut(
                for: button,
                isAvailable: AppFeature.mouseButtonShortcuts.isAvailable,
                isEnabled: UserDefaults.standard.bool(forKey: DefaultsKey.mouseButtonShortcutsEnabled),
                mappings: mappings,
                claimedByWheel: RadialMenuSupport.claimsMouseButton)
            else { return Unmanaged.passUnretained(event) }
            consumedButtons.insert(button)
            post(shortcut)
            return nil
        }

        if let gesture = spacesGesture, gesture.button == button {
            switch type {
            case .otherMouseDragged:
                advanceSpacesGesture(to: event.location)
                return nil
            case .otherMouseUp:
                spacesGesture = nil
                guard gesture.tracker.didFire else {
                    // Only a click: replay the press so this release closes it.
                    replaySpacesPress(gesture.down, at: event.location)
                    return Unmanaged.passUnretained(event)
                }
            default:
                return nil
            }
        }

        guard consumedButtons.contains(button) else {
            return Unmanaged.passUnretained(event)
        }
        if type == .otherMouseUp {
            consumedButtons.remove(button)
            // Finish the drain outside the callback, off the tap's own stack.
            if isDraining, consumedButtons.isEmpty {
                let shouldRestart = restartAfterDrain
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isDraining, self.consumedButtons.isEmpty else { return }
                    self.tearDownTap()
                    if shouldRestart {
                        self.syncWithPreferences()
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Spaces and Mission Control drag

    /// Holds the bound button's press back while it may still become a drag.
    /// Without a copy to give back, the press is not held at all.
    private func armSpacesGesture(_ event: CGEvent, button: Int64) -> Unmanaged<CGEvent>? {
        guard let down = event.copy() else { return Unmanaged.passUnretained(event) }
        spacesGesture = SpacesGesturePress(
            button: button,
            down: down,
            followsDrag: UserDefaults.standard.bool(forKey: DefaultsKey.mouseSpacesGestureFollowsDrag),
            tracker: .init(origin: event.location))
        return nil
    }

    private func advanceSpacesGesture(to point: CGPoint) {
        guard var gesture = spacesGesture else { return }
        let action = gesture.tracker.advance(to: point,
                                             now: ProcessInfo.processInfo.systemUptime)
        spacesGesture = gesture
        guard let action else { return }
        consumedButtons.insert(gesture.button)
        perform(MouseSpacesGestureSupport.resolved(action, followsDrag: gesture.followsDrag))
    }

    /// Presses the system's own shortcut for the command; simulated touch
    /// gestures are refused. A shortcut switched off in System Settings does nothing.
    private func perform(_ action: MouseSpacesGestureSupport.Action) {
        let shortcut: SpaceWindowBridge.SpaceShortcut?
        switch action {
        case .spaceLeft: shortcut = SpaceWindowBridge.spaceShortcut(.left)
        case .spaceRight: shortcut = SpaceWindowBridge.spaceShortcut(.right)
        case .missionControl: shortcut = SpaceWindowBridge.spaceShortcut(.missionControl)
        case .appExpose: shortcut = SpaceWindowBridge.spaceShortcut(.appExpose)
        }
        guard let shortcut else { return }
        SpaceWindowBridge.pressSpaceShortcut(shortcut)
    }

    /// Gives up a held press outside the release that would normally close it.
    private func flushSpacesPress() {
        guard let gesture = spacesGesture else { return }
        spacesGesture = nil
        // Replay only while a release is still coming, or the press would stick.
        guard !gesture.tracker.didFire,
              MouseButtonShortcutSupport.isPressed(
                  gesture.button, pressedButtons: NSEvent.pressedMouseButtons
              ) else { return }
        replaySpacesPress(gesture.down)
    }

    /// Replays a held press at the release point and current time, so the
    /// app reads one short click.
    private func replaySpacesPress(_ down: CGEvent, at point: CGPoint? = nil) {
        if let point { down.location = point }
        down.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        down.setIntegerValueField(.eventSourceUserData, value: Self.replayedPressMarker)
        if let proxy = tap?.proxy {
            // Lands ahead of the event the handler returns.
            down.tapPostEvent(proxy)
        } else {
            down.post(tap: .cgSessionEventTap)
        }
    }

    private func handleSideWheel(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        if AppSwitcher.shared.scrollNavigationActive {
            return Unmanaged.passUnretained(event)
        }
        guard Self.hasActiveSideWheelInterest,
              !isDraining,
              event.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.syntheticTag,
              event.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.horizontalRedirectTag,
              let input = sideWheelInput(for: event) else {
            return Unmanaged.passUnretained(event)
        }
        let timestamp = UInt64(event.timestamp)
        if isCapturing {
            guard sideWheelGesture.shouldFire(input, at: timestamp) else { return nil }
            // Report after the callback returns, so Settings may tear the tap down.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isCapturing else { return }
                self.lastInputSeen = input
            }
            return nil
        }
        guard let shortcut = mappings[input] else { return Unmanaged.passUnretained(event) }
        let sourceProcessID = event.getIntegerValueField(.eventSourceUnixProcessID)
        if MouseAppExceptions.shared.excludesActionTarget(
            .buttonShortcuts, at: event.location, sourceProcessID: sourceProcessID) {
            return Unmanaged.passUnretained(event)
        }
        guard sideWheelGesture.shouldFire(input, at: timestamp) else { return nil }
        post(shortcut)
        return nil
    }

    private func sideWheelInput(for event: CGEvent) -> Int64? {
        let traits = ScrollWheelEventTraits(
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            scrollCount: event.getIntegerValueField(.scrollWheelEventScrollCount)
        )
        let timestamp = UInt64(event.timestamp)
        let secondsSinceGesturePhase = lastGesturePhaseTimestamp.map {
            Double(timestamp &- $0) / 1_000_000_000.0
        }
        if traits.momentumPhase != 0 || traits.scrollPhase != 0 {
            lastGesturePhaseTimestamp = timestamp
        }
        guard ScrollWheelSupport.isMouseWheel(
            traits,
            secondsSinceLastGesturePhase: secondsSinceGesturePhase) else { return nil }
        // Saved side-wheel directions were recorded after Scroll Direction.
        let wheel = ScrollInverter.directionApplied(to: event)
        return MouseButtonShortcutSupport.sideWheelInput(
            isContinuous: traits.isContinuous,
            vertical: (
                line: Double(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
                fixedPoint: wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
                point: Double(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
            ),
            horizontal: (
                line: Double(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis2)),
                fixedPoint: wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
                point: Double(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
            )
        )
    }

    /// Posts the key with the flags a real press carries, and no Unicode
    /// string (which breaks menu key equivalents), at the HID tap so system
    /// and other apps' shortcuts see it too.
    private func post(_ shortcut: GlobalShortcut) {
        guard shortcut.hasUsableKeyCode else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source,
                                 virtualKey: CGKeyCode(shortcut.keyCode),
                                 keyDown: true),
              let up = CGEvent(keyboardEventSource: source,
                               virtualKey: CGKeyCode(shortcut.keyCode),
                               keyDown: false) else { return }
        let flags = shortcut.syntheticEventFlags
        down.flags = flags
        up.flags = CGEventSource.flagsState(.hidSystemState)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
