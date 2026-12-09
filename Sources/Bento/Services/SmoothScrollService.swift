// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import QuartzCore

/// Turns mouse wheel ticks into short glides: a head tap swallows each tick
/// and replays its distance as continuous pixel events that ease out.
/// Trackpads and momentum pass through. The tick never reaches the
/// inverter's tail tap, so its flip and linear cap are applied here, and the
/// glide is marked so the inverter leaves it alone. Requires Accessibility.
final class SmoothScrollService: ObservableObject {
    static let shared = SmoothScrollService()

    /// True while the event tap is installed.
    @Published private(set) var isRunning = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var displayLink: CADisplayLink?
    private var frameTimer: Timer?
    private var schedulerDisplayID: CGDirectDisplayID?
    private var screenObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    /// Tap callback and timer both run on the main run loop, so no lock.
    private var engine = SmoothScrollSupport.Engine()
    private var targetLatch = SmoothScrollSupport.TargetLatch()
    /// An annotated copy keeps the window server's routing, so frames reach
    /// their receiver without moving the pointer.
    private var targetEvent: CGEvent?
    private var lastFrameTimestamp: TimeInterval?
    private var currentResponse = SmoothScrollSupport.defaultResponse
    private var currentCoast = SmoothScrollSupport.defaultCoast
    /// Sub-pixel leftovers kept between frames.
    private var carryVertical: Double = 0
    private var carryHorizontal: Double = 0
    /// Modifiers replayed on the glide frames.
    private var currentFlags: CGEventFlags = []
    private var currentScrollRedirected = false
    /// Continuous and discrete wheels measure distance differently, so a
    /// switch mid-glide drops the tail.
    private var glideFromContinuous = false
    /// A replayed frame that got back into this tap would be re-added and the
    /// glide would never end; the source pid backs up the glide's mark.
    private static let ownProcessID = Int64(getpid())
    /// Event-clock ns of the last gesture-phased (touch) event.
    private var lastGesturePhaseTimestamp: UInt64?
    private var tapCreationRetryUsed = false
    private var tapCreationRetryWork: DispatchWorkItem?

    private init() {
        // Fast user switching: no tap while this session is off screen.
        SessionActivity.shared.onChange { [weak self] _ in
            self?.syncWithPreferences()
        }
    }

    /// Applies the persisted preference; safe to call repeatedly.
    func syncWithPreferences() {
        let wanted = AppFeature.smoothScroll.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.smoothScrollEnabled)
        if SessionActivitySupport.tapShouldRun(featureWanted: wanted,
                                               accessibilityGranted: AXIsProcessTrusted(),
                                               sessionIsActive: SessionActivity.shared.isActive) {
            start()
        } else {
            stop()
        }
    }

    /// Force-stops the tap, e.g. before the app resets its permissions.
    func suspend() { stop() }

    private func start() {
        ScrollWheelHIDStage.shared.setWatching(true, for: .smoothScroll)
        guard tap == nil else {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            installScreenObserver()
            installSleepObserver()
            MouseAppExceptions.shared.setSourceTracking(true, for: .smoothScroll)
            isRunning = true
            return
        }
        MouseAppExceptions.shared.setSourceTracking(true, for: .smoothScroll)
        guard let tap = CGEvent.tapCreate(
            tap: ScrollWheelSupport.tapLocation,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << CGEventType.scrollWheel.rawValue),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<SmoothScrollService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            MouseAppExceptions.shared.setSourceTracking(false, for: .smoothScroll)
            ScrollWheelHIDStage.shared.setWatching(false, for: .smoothScroll)
            isRunning = false
            // A create that fails during the session handoff gets one more look once the switch settles.
            guard !tapCreationRetryUsed else { return }
            tapCreationRetryUsed = true
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.tapCreationRetryWork = nil
                self.syncWithPreferences()
            }
            tapCreationRetryWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
            return
        }

        tapCreationRetryUsed = false
        tapCreationRetryWork?.cancel()
        tapCreationRetryWork = nil
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        // Its isRunning is read from the tap callback, so it is built off the event path.
        _ = ScrollInverter.shared
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        installScreenObserver()
        installSleepObserver()
        isRunning = true
    }

    private func stop() {
        tapCreationRetryWork?.cancel()
        tapCreationRetryWork = nil
        tapCreationRetryUsed = false
        MouseAppExceptions.shared.setSourceTracking(false, for: .smoothScroll)
        ScrollWheelHIDStage.shared.setWatching(false, for: .smoothScroll)
        removeScreenObserver()
        removeSleepObserver()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        // A disabled tap keeps its place in the chain; hand it back.
        if let tap {
            CFMachPortInvalidate(tap)
        }
        tap = nil
        runLoopSource = nil
        stopGlide()
        isRunning = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Re-arm a tap macOS disabled, except in a switched-away session.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stopGlide()
            let wanted = AppFeature.smoothScroll.isAvailable
                && UserDefaults.standard.bool(forKey: DefaultsKey.smoothScrollEnabled)
            let shouldRearm = SessionActivitySupport.tapShouldRun(
                featureWanted: wanted,
                accessibilityGranted: AXIsProcessTrusted(),
                sessionIsActive: SessionActivity.shared.isActive
            )
            if shouldRearm, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.stop()
                    self?.syncWithPreferences()
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        // A remote screen's scroll was already shaped by the controlling Mac.
        guard ScrollWheelHIDStage.shared.passed(event) else {
            return Unmanaged.passUnretained(event)
        }
        if AppSwitcher.shared.scrollNavigationActive {
            stopGlide()
            return Unmanaged.passUnretained(event)
        }
        // Our own glide stream coming back through the tap.
        let sourceProcessID = event.getIntegerValueField(.eventSourceUnixProcessID)
        guard event.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.syntheticTag,
              sourceProcessID != Self.ownProcessID else {
            return Unmanaged.passUnretained(event)
        }
        // A stepped capture-loupe notch is a discrete command; fast loupe
        // zoom keeps the glide.
        if ScreenshotSelectionController.steppedLoupeNeedsRawWheel(
            optionPressed: event.flags.contains(.maskAlternate)) {
            stopGlide()
            return Unmanaged.passUnretained(event)
        }
        // Touch devices are already smooth; only mouse wheels glide.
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
        else {
            stopGlide()
            return Unmanaged.passUnretained(event)
        }
        // Apps on this feature's exception list get their wheel raw.
        let exceptions = MouseAppExceptions.shared
        guard !exceptions.excludesPointerTarget(
                .smoothScroll,
                at: event.location,
                sourceProcessID: sourceProcessID) else {
            stopGlide()
            return Unmanaged.passUnretained(event)
        }

        let defaults = UserDefaults.standard
        let direction = ScrollDirectionPreferences(defaults: defaults)
        let scrollTargetExcluded = exceptions.excludesPointerTarget(
            .scrollDirection,
            at: event.location,
            sourceProcessID: sourceProcessID
        )
        if !scrollTargetExcluded, direction.zoom.action(for: event) != nil {
            stopGlide()
            if ScrollInverter.shared.consumeZoom(event, direction: direction) { return nil }
            if !ScrollWheelTarget.shared.contains(event.location) { return Unmanaged.passUnretained(event) }
        }

        // Our own panels get the original notch, except the fast capture
        // loupe, which zooms with glide frames.
        guard let processID = pid_t(exactly: event.getIntegerValueField(.eventTargetUnixProcessID)),
              processID > 0,
              // AppKit translates Shift-wheel to horizontal on the CGEvent it wraps.
              // Read the window from the replay copy so the modifier sees the original axes.
              let template = event.copy(),
              let windowNumber = NSEvent(cgEvent: template)?.windowNumber, windowNumber > 0,
              Int64(processID) != Self.ownProcessID || ScreenshotSelectionController.isActiveLoupeWindow(windowNumber) else {
            stopGlide()
            return Unmanaged.passUnretained(event)
        }
        // The inverter never sees this tick, so its flip, redirect and speed
        // are applied here, honouring the inverter's own exception list.
        let wheelTapRunning = ScrollInverter.shared.isRunning
        let adjustDirectionHere = wheelTapRunning && !scrollTargetExcluded
        let horizontalModifier = adjustDirectionHere ? direction.horizontalModifier : nil
        let speed = ScrollSpeedPreferences(defaults: defaults)
        let speedKey = wheelTapRunning ? speed.matchingModifier(for: event, horizontalModifier: horizontalModifier,
            isExcepted: exceptions.excludesPointerTarget(.scrollSpeed, at: event.location, sourceProcessID: sourceProcessID),
            targetsOwnWindow: ScrollWheelTarget.shared.contains(event.location)) : nil
        let redirected: Bool
        if let modifier = horizontalModifier {
            redirected = ScrollWheelSupport.redirectVerticalScroll(event, modifier: modifier,
                targetsOwnWindow: ScrollWheelTarget.shared.contains(event.location))
        } else {
            redirected = false
        }
        // A tick with no glide distance still goes through the raw wheel tap.
        // Keep its speed key on the original; only the replay consumes it.
        var glideFlags = event.flags
        if let speedKey { glideFlags.remove(speedKey.flag) }
        guard !glideFlags.contains(.maskControl) else {
            stopGlide()
            return Unmanaged.passUnretained(event)
        }
        let invertVertical = adjustDirectionHere && direction.invertVertical ? -1.0 : 1.0
        let invertHorizontal = adjustDirectionHere && direction.invertHorizontal ? -1.0 : 1.0
        // Linear scrolling's cap is applied here for the same reason.
        let linearLinesPerNotch = ScrollWheelSupport.linearLinesPerNotch(
            defaults: defaults,
            isAvailable: AppFeature.linearScroll.isAvailable,
            isExcepted: {
                exceptions.excludesPointerTarget(
                    .linearScroll,
                    at: event.location,
                    sourceProcessID: sourceProcessID)
            })
        let shiftPressed = glideFlags.contains(.maskShift)
        let vertical: Double
        let horizontal: Double
        let step: Double
        if traits.isContinuous {
            // Already in pixels; no Shift redirect, since the system never
            // translates continuous events and apps see the replayed flag.
            let userStep = Double(SmoothScrollSupport.sanitizedStep(
                defaults.integer(forKey: DefaultsKey.smoothScrollStep)))
            let verticalFixedPoint = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
            let verticalPoint = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
            let horizontalFixedPoint = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
            let horizontalPoint = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
            if let linearLinesPerNotch {
                vertical = SmoothScrollSupport.linearContinuousDistance(
                    fixedPointDelta: verticalFixedPoint, pointDelta: verticalPoint,
                    step: userStep, linesPerNotch: linearLinesPerNotch) * invertVertical
                horizontal = SmoothScrollSupport.linearContinuousDistance(
                    fixedPointDelta: horizontalFixedPoint, pointDelta: horizontalPoint,
                    step: userStep, linesPerNotch: linearLinesPerNotch) * invertHorizontal
            } else {
                vertical = SmoothScrollSupport.continuousDistance(
                    fixedPointDelta: verticalFixedPoint, pointDelta: verticalPoint,
                    step: userStep) * invertVertical
                horizontal = SmoothScrollSupport.continuousDistance(
                    fixedPointDelta: horizontalFixedPoint, pointDelta: horizontalPoint,
                    step: userStep) * invertHorizontal
            }
            step = 1
        } else {
            // The fixed-point field carries the fractional ticks that
            // high-resolution wheels report while the integer field reads 0.
            let verticalLine = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
            let verticalFixedPoint = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
            let verticalPoint = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
            let horizontalLine = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
            let horizontalFixedPoint = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
            let horizontalPoint = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
            var verticalTicks = SmoothScrollSupport.ticks(line: Double(verticalLine),
                                                          fixedPoint: verticalFixedPoint)
            var horizontalTicks = SmoothScrollSupport.ticks(line: Double(horizontalLine),
                                                            fixedPoint: horizontalFixedPoint)
            // Linear scrolling counts notches, not the distance macOS scaled
            // them to, so a slow notch weighs as much as a fast one.
            if let linearLinesPerNotch {
                verticalTicks = ScrollWheelSupport.linearLines(
                    ticks: ScrollWheelSupport.discreteTicks(line: verticalLine,
                                                            fixedPoint: verticalFixedPoint,
                                                            point: verticalPoint),
                    linesPerNotch: linearLinesPerNotch)
                horizontalTicks = ScrollWheelSupport.linearLines(
                    ticks: ScrollWheelSupport.discreteTicks(line: horizontalLine,
                                                            fixedPoint: horizontalFixedPoint,
                                                            point: horizontalPoint),
                    linesPerNotch: linearLinesPerNotch)
            }
            let axes = SmoothScrollSupport.axes(
                vertical: verticalTicks,
                horizontal: horizontalTicks,
                shiftPressed: shiftPressed
            )
            vertical = axes.vertical * invertVertical
            horizontal = axes.horizontal * invertHorizontal
            step = Double(SmoothScrollSupport.sanitizedStep(
                defaults.integer(forKey: DefaultsKey.smoothScrollStep)))
        }
        guard vertical != 0 || horizontal != 0 else {
            return Unmanaged.passUnretained(event)
        }

        let retargeted = targetLatch.update(.init(
            point: event.location, processID: processID, windowNumber: windowNumber))
        targetEvent = template

        // A change of axis, device kind or target drops the old tail.
        if currentFlags.contains(.maskShift) != shiftPressed
            || currentScrollRedirected != redirected
            || glideFromContinuous != traits.isContinuous || retargeted {
            engine.reset()
            carryVertical = 0
            carryHorizontal = 0
        }
        let speedScale = speedKey == nil ? 1.0 : Double(speed.multiplier)
        let verticalDistance = vertical * step * speedScale
        let horizontalDistance = horizontal * step * speedScale
        carryVertical = SmoothScrollSupport.carry(carryVertical, continuing: verticalDistance)
        carryHorizontal = SmoothScrollSupport.carry(carryHorizontal, continuing: horizontalDistance)
        engine.add(vertical: verticalDistance, horizontal: horizontalDistance)
        currentFlags = glideFlags
        currentScrollRedirected = redirected
        currentResponse = SmoothScrollSupport.sanitizedResponse(
            defaults.integer(forKey: DefaultsKey.smoothScrollResponse)
        )
        currentCoast = SmoothScrollSupport.sanitizedCoast(
            defaults.integer(forKey: DefaultsKey.smoothScrollCoast)
        )
        glideFromContinuous = traits.isContinuous
        startGlideIfNeeded()
        // The tick itself is swallowed; the glide replays its distance.
        return nil
    }

    // MARK: - Glide

    private func startGlideIfNeeded() {
        let screen = NSScreen.withMouse
        var displayID: CGDirectDisplayID?
        if let candidate = screen?.displayID, candidate != 0 {
            displayID = candidate
        }
        if displayLink != nil, displayID == schedulerDisplayID { return }
        if frameTimer != nil, displayID == nil { return }

        stopFrameScheduler()
        if let screen, let displayID {
            let displayLink = screen.displayLink(
                target: self,
                selector: #selector(displayLinkDidFire(_:))
            )
            self.displayLink = displayLink
            schedulerDisplayID = displayID
            displayLink.add(to: .main, forMode: .common)
            return
        }

        lastFrameTimestamp = ProcessInfo.processInfo.systemUptime - SmoothScrollSupport.frameInterval
        let timer = Timer(timeInterval: SmoothScrollSupport.frameInterval, repeats: true) { [weak self] _ in
            self?.emitTimerFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
        emitTimerFrame()
    }

    private func stopGlide() {
        stopFrameScheduler()
        engine.reset()
        targetLatch.reset()
        targetEvent = nil
        carryVertical = 0
        carryHorizontal = 0
    }

    private func stopFrameScheduler() {
        // A scheduled display link retains its target until invalidated.
        displayLink?.invalidate()
        displayLink = nil
        frameTimer?.invalidate()
        frameTimer = nil
        schedulerDisplayID = nil
        lastFrameTimestamp = nil
    }

    @objc private func displayLinkDidFire(_ sender: CADisplayLink) {
        guard let displayLink, sender === displayLink else { return }
        let firstElapsed = sender.duration > 0 ? sender.duration : SmoothScrollSupport.frameInterval
        emitFrame(at: sender.timestamp, firstElapsed: firstElapsed)
    }

    private func emitTimerFrame() {
        emitFrame(
            at: ProcessInfo.processInfo.systemUptime,
            firstElapsed: SmoothScrollSupport.frameInterval
        )
    }

    private func emitFrame(at timestamp: TimeInterval, firstElapsed: TimeInterval) {
        let elapsed: TimeInterval
        if let lastFrameTimestamp {
            elapsed = timestamp - lastFrameTimestamp
        } else {
            elapsed = firstElapsed
        }
        lastFrameTimestamp = timestamp
        let frame = engine.advance(elapsed: elapsed, response: currentResponse, coast: currentCoast)

        // The frame that empties the budget is the glide's last, so it spends
        // the leftovers rather than saving them for a frame that never comes.
        if frame.vertical != 0 || frame.horizontal != 0 {
            post(vertical: frame.vertical, horizontal: frame.horizontal, landing: frame.finished)
        }
        if frame.finished {
            stopFrameScheduler()
            targetLatch.reset()
            targetEvent = nil
            carryVertical = 0
            carryHorizontal = 0
        }
    }

    private func installScreenObserver() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard self?.engine.isActive == true else { return }
            self?.startGlideIfNeeded()
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        screenObserver = nil
    }

    private func installSleepObserver() {
        guard sleepObserver == nil else { return }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopGlide()
        }
    }

    private func removeSleepObserver() {
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        sleepObserver = nil
    }

    private func post(vertical: Double, horizontal: Double, landing: Bool) {
        let up = landing
            ? (pixels: SmoothScrollSupport.finalPixels(vertical, carry: carryVertical), carry: 0)
            : SmoothScrollSupport.wholePixels(vertical, carry: carryVertical)
        let across = landing
            ? (pixels: SmoothScrollSupport.finalPixels(horizontal, carry: carryHorizontal), carry: 0)
            : SmoothScrollSupport.wholePixels(horizontal, carry: carryHorizontal)
        carryVertical = up.carry
        carryHorizontal = across.carry
        guard up.pixels != 0 || across.pixels != 0 else { return }
        guard let target = targetLatch.target, let event = targetEvent?.copy(),
              let pixels = CGEvent(scrollWheelEvent2Source: nil,
                                  units: .pixel,
                                  wheelCount: 2,
                                  wheel1: Self.pixelField(up.pixels),
                                  wheel2: Self.pixelField(across.pixels),
                                  wheel3: 0) else { return }
        // Keep the original routing metadata, but replace every wheel field
        // with the same continuous pixel event the glide generated before.
        for field: CGEventField in [
            .scrollWheelEventIsContinuous,
            .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventDeltaAxis3,
            .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventPointDeltaAxis3,
            .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase, .scrollWheelEventScrollCount
        ] {
            event.setIntegerValueField(field, value: pixels.getIntegerValueField(field))
        }
        for field: CGEventField in [
            .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis3
        ] {
            event.setDoubleValueField(field, value: pixels.getDoubleValueField(field))
        }
        event.setIntegerValueField(.eventSourceUserData, value: ScrollWheelSupport.syntheticTag)
        event.setIntegerValueField(.eventSourceUnixProcessID, value: Self.ownProcessID)
        event.flags = currentFlags
        event.timestamp = pixels.timestamp
        event.postToPid(target.processID)
    }

    /// A frame's distance as the event field wants it, never trapping on a
    /// value the math could not have produced.
    private static func pixelField(_ value: Double) -> Int32 {
        guard value.isFinite else { return 0 }
        return Int32(clamping: Int(min(max(value, -1_000_000), 1_000_000)))
    }

}
