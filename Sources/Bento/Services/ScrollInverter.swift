// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine
import CoreGraphics

/// The raw mouse wheel tap, appended after the smooth-scroll tap: linear
/// scrolling's cap, horizontal redirection, scroll speed, zoom and the
/// direction flip, each with its own app exception list. Trackpads are left
/// alone. Requires Accessibility.
final class ScrollInverter: ObservableObject {
    static let shared = ScrollInverter()

    /// True while the wheel tap is installed, for any feature it serves.
    @Published private(set) var isRunning = false

    private static let ownProcessID = Int64(getpid())

    /// A copy of the wheel flipped the way this tap would, for session taps
    /// that consume it before it gets here.
    static func directionApplied(to event: CGEvent) -> CGEvent {
        let traits = ScrollWheelEventTraits(
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            scrollCount: event.getIntegerValueField(.scrollWheelEventScrollCount)
        )
        let direction = ScrollDirectionPreferences(defaults: UserDefaults.standard)
        guard direction.invertVertical || direction.invertHorizontal,
              ScrollWheelSupport.isMouseWheel(traits, secondsSinceLastGesturePhase: nil),
              ScrollWheelHIDStage.shared.passed(event),
              !MouseAppExceptions.shared.excludesPointerTarget(
                  .scrollDirection, at: event.location,
                  sourceProcessID: event.getIntegerValueField(.eventSourceUnixProcessID)),
              let turned = event.copy() else { return event }
        ScrollWheelSupport.applyDirection(to: turned, isContinuous: traits.isContinuous,
                                          invertVertical: direction.invertVertical,
                                          invertHorizontal: direction.invertHorizontal,
                                          horizontalModifier: nil)
        return turned
    }

    private var tap: EventTap?
    /// Tap callback only: last touch-phase timestamp and linear carry.
    private var lastGesturePhaseTimestamp: UInt64?
    private var linearCarryVertical: Double = 0
    private var linearCarryHorizontal: Double = 0
    private let pinchZoomLock = NSLock()
    private var zoomState = ScrollZoomGestureState()
    private let retry = EventTapRetry()

    private init() {
        // Fast user switching: no tap while this session is off screen.
        SessionActivity.shared.onChange { [weak self] _ in
            self?.syncWithPreferences()
        }
    }

    /// Applies the persisted preference; safe to call repeatedly.
    func syncWithPreferences() {
        let direction = ScrollDirectionPreferences()
        pinchZoomLock.withLock {
            let pinchLocation = zoomState.pinchLocation
            if zoomState.update(direction.zoom) {
                postPinch(phase: 4, magnification: 0, at: pinchLocation)
            }
        }
        let speedWanted = Self.scrollSpeedWanted
        if direction.isEnabled || Self.linearScrollWanted || speedWanted, EventTap.mayRun {
            ScrollWheelTarget.shared.setEnabled(
                direction.horizontalModifier != nil
                    || direction.zoom.isEnabled
                    || speedWanted)
            start()
        } else {
            stop()
        }
    }

    /// Force-stops the tap, e.g. before the app resets its permissions.
    func suspend() { stop() }

    private static var linearScrollWanted: Bool {
        AppFeature.linearScroll.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.linearScrollEnabled)
    }

    private static var scrollSpeedWanted: Bool {
        AppFeature.scrollSpeed.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.scrollSpeedEnabled)
    }

    /// Track each exception list only while its feature is on.
    private func setSourceTracking(_ running: Bool) {
        let exceptions = MouseAppExceptions.shared
        exceptions.setSourceTracking(running && ScrollDirectionPreferences().isEnabled, for: .scrollDirection)
        exceptions.setSourceTracking(running && Self.linearScrollWanted, for: .linearScroll)
        exceptions.setSourceTracking(running && Self.scrollSpeedWanted, for: .scrollSpeed)
    }

    private func start() {
        ScrollWheelHIDStage.shared.setWatching(true, for: .wheelTap)
        // Before the tap: its thread may bring the first event at once.
        setSourceTracking(true)
        if let tap {
            tap.resume()
        } else {
            tap = EventTap([.scrollWheel, .flagsChanged], at: ScrollWheelSupport.tapLocation,
                           place: .tailAppendEventTap, on: .pointer, lost: syncWithPreferences, handler: handle)
        }
        isRunning = tap != nil
        guard isRunning else {
            ScrollWheelTarget.shared.setEnabled(false)
            setSourceTracking(false)
            ScrollWheelHIDStage.shared.setWatching(false, for: .wheelTap)
            return retry.schedule(syncWithPreferences)
        }
        retry.reset()
        pinchZoomLock.withLock { zoomState.start() }
    }

    private func stop() {
        pinchZoomLock.withLock {
            let pinchLocation = zoomState.pinchLocation
            if zoomState.stop() { postPinch(phase: 4, magnification: 0, at: pinchLocation) }
        }
        ScrollWheelTarget.shared.setEnabled(false)
        retry.reset()
        setSourceTracking(false)
        ScrollWheelHIDStage.shared.setWatching(false, for: .wheelTap)
        tap?.stop()
        tap = nil
        linearCarryVertical = 0
        linearCarryHorizontal = 0
        isRunning = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .flagsChanged {
            guard event.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.syntheticTag else {
                return Unmanaged.passUnretained(event)
            }
            pinchZoomLock.withLock {
                if let modifier = zoomState.pinchModifier,
                   event.flags.intersection([.maskShift, .maskAlternate, .maskControl, .maskCommand]) != modifier.flag {
                    endPinchZoomLocked()
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        // A remote screen's scroll was already shaped by the controlling Mac.
        guard ScrollWheelHIDStage.shared.passed(event) else {
            return Unmanaged.passUnretained(event)
        }
        // Smooth scrolling already flipped its glide; the only scroll events
        // this app posts are those frames.
        let sourceProcessID = event.getIntegerValueField(.eventSourceUnixProcessID)
        guard event.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.syntheticTag,
              sourceProcessID != Self.ownProcessID else {
            return Unmanaged.passUnretained(event)
        }

        let traits = ScrollWheelEventTraits(
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            scrollCount: event.getIntegerValueField(.scrollWheelEventScrollCount)
        )
        let timestamp = EventTimestamp.nanoseconds(of: event)
        let secondsSinceGesturePhase = lastGesturePhaseTimestamp.map {
            Double(timestamp &- $0) / 1_000_000_000.0
        }
        if traits.momentumPhase != 0 || traits.scrollPhase != 0 {
            lastGesturePhaseTimestamp = timestamp
        }

        guard ScrollWheelSupport.isMouseWheel(traits,
                                              secondsSinceLastGesturePhase: secondsSinceGesturePhase)
        else { return Unmanaged.passUnretained(event) }

        let defaults = UserDefaults.standard
        let direction = ScrollDirectionPreferences(defaults: defaults)
        let directionApplies = direction.isEnabled
            && !MouseAppExceptions.shared.excludesPointerTarget(
                .scrollDirection, at: event.location, sourceProcessID: sourceProcessID)
        if directionApplies, !AppSwitcher.shared.scrollNavigationActive,
           direction.zoom.action(for: event) != nil {
            if consumeZoom(event, direction: direction) { return nil }
            // Our panels decline zoom but still use their ordinary wheel path.
            if !ScrollWheelTarget.shared.contains(event.location) { return Unmanaged.passUnretained(event) }
        }
        let horizontalModifier = directionApplies ? direction.horizontalModifier : nil
        let speed = ScrollSpeedPreferences(defaults: defaults)
        let speedKey = speed.matchingModifier(for: event, horizontalModifier: horizontalModifier,
            isExcepted: MouseAppExceptions.shared.excludesPointerTarget(
                .scrollSpeed, at: event.location, sourceProcessID: sourceProcessID),
            targetsOwnWindow: ScrollWheelTarget.shared.contains(event.location))
        let speedMultiplier = speedKey == nil ? 1 : speed.multiplier
        if let speedKey { event.flags.remove(speedKey.flag) }
        // Redirect before linear rounding, so the carry follows the real axis.
        if let horizontalModifier {
            ScrollWheelSupport.redirectVerticalScroll(event, modifier: horizontalModifier,
                targetsOwnWindow: ScrollWheelTarget.shared.contains(event.location))
        }
        // Control left over is native zoom; leave its distance alone.
        let nativeZoom = event.flags.contains(.maskControl)
        let linesPerNotch = nativeZoom ? nil : ScrollWheelSupport.linearLinesPerNotch(
            defaults: defaults,
            isAvailable: AppFeature.linearScroll.isAvailable,
            isExcepted: {
                MouseAppExceptions.shared.excludesPointerTarget(
                    .linearScroll,
                    at: event.location,
                    sourceProcessID: sourceProcessID)
            })
        if let linesPerNotch {
            // Capture both axes first: a line write rederives the other fields.
            let rawVertical = ScrollWheelAxisDelta(event, axis: .vertical)
            let rawHorizontal = ScrollWheelAxisDelta(event, axis: .horizontal)
            let linearVertical = ScrollWheelSupport.linearDelta(
                rawVertical, isContinuous: traits.isContinuous,
                linesPerNotch: linesPerNotch, speedMultiplier: speedMultiplier, carry: linearCarryVertical)
            let linearHorizontal = ScrollWheelSupport.linearDelta(
                rawHorizontal, isContinuous: traits.isContinuous,
                linesPerNotch: linesPerNotch, speedMultiplier: speedMultiplier, carry: linearCarryHorizontal)
            linearCarryVertical = linearVertical.carry
            linearCarryHorizontal = linearHorizontal.carry
            // A fraction of a notch is carried rather than sent as no movement.
            if rawVertical.hasMovement || rawHorizontal.hasMovement,
               !linearVertical.delta.hasMovement, !linearHorizontal.delta.hasMovement {
                return nil
            }
            // Write every moving axis back, even an unchanged line: that is
            // what clears a high-resolution wheel's leftover fraction.
            ScrollWheelSupport.writeLinear(
                vertical: rawVertical.hasMovement ? linearVertical.delta : nil,
                horizontal: rawHorizontal.hasMovement ? linearHorizontal.delta : nil,
                to: event, isContinuous: traits.isContinuous)
        } else {
            // Drop the carry once linear scrolling stops applying.
            linearCarryVertical = 0
            linearCarryHorizontal = 0
        }

        // Linear scrolling already applied the speed.
        let rawMultiplier = linesPerNotch == nil ? speedMultiplier : 1
        if directionApplies || rawMultiplier != 1 {
            ScrollWheelSupport.applyDirection(
                to: event, isContinuous: traits.isContinuous,
                invertVertical: directionApplies && direction.invertVertical,
                invertHorizontal: directionApplies && direction.invertHorizontal,
                horizontalModifier: nil, speedMultiplier: rawMultiplier
            )
        }
        return Unmanaged.passUnretained(event)
    }

    /// Turns a configured zoom wheel into a pinch; called by both wheel taps.
    func consumeZoom(_ event: CGEvent, direction: ScrollDirectionPreferences) -> Bool {
        guard !AppSwitcher.shared.scrollNavigationActive else { return false }
        guard let action = direction.zoom.action(for: event) else { return false }
        guard !ScrollWheelTarget.shared.contains(event.location) else {
            pinchZoomLock.withLock {
                endPinchZoomLocked()
            }
            return false
        }
        let delta = ScrollWheelSupport.zoomDelta(action.delta, axis: action.axis,
                                                  invertVertical: direction.invertVertical,
                                                  invertHorizontal: direction.invertHorizontal)
        return pinchZoomLock.withLock {
            guard zoomState.accepts(direction.zoom) else { return false }
            postPinchZoomLocked(delta, modifier: action.modifier, at: event.location)
            return true
        }
    }

    private func postPinchZoomLocked(_ delta: Double, modifier: ScrollHorizontalModifier, at point: CGPoint) {
        let previous = zoomState.pinchLocation
        let transition = zoomState.beginPinch(modifier, at: point)
        if transition.endPrevious { postPinch(phase: 4, magnification: 0, at: previous) }
        if transition.begin { postPinch(phase: 1, magnification: 0, at: point) }
        postPinch(phase: 2, magnification: delta * 0.005, at: point)
    }

    private func endPinchZoomLocked() {
        let point = zoomState.pinchLocation
        if zoomState.endPinch() { postPinch(phase: 4, magnification: 0, at: point) }
    }

    private func postPinch(phase: Int64, magnification: Double, at point: CGPoint?) {
        guard let gesture = CGEvent(source: nil) else { return }
        if let point { gesture.location = point }
        gesture.type = CGEventType(rawValue: UInt32(NSEvent.EventType.gesture.rawValue))!
        gesture.setIntegerValueField(CGEventField(rawValue: 110)!, value: 8)
        gesture.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase)
        gesture.setDoubleValueField(CGEventField(rawValue: 113)!, value: magnification)
        gesture.post(tap: .cgSessionEventTap)
    }
}
