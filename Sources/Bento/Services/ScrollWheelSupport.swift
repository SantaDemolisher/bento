// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import CoreGraphics

enum ScrollHorizontalModifier: String, CaseIterable {
    case shift, option, control, command

    init(storageValue: String?) {
        self = storageValue.flatMap(Self.init(rawValue:)) ?? .shift
    }

    var flag: CGEventFlags {
        switch self {
        case .shift: return .maskShift
        case .option: return .maskAlternate
        case .control: return .maskControl
        case .command: return .maskCommand
        }
    }

    func isHeldAlone(in flags: CGEventFlags) -> Bool {
        flags.intersection([.maskShift, .maskAlternate, .maskControl, .maskCommand]) == flag
    }
}

enum ScrollZoomModifier: String, CaseIterable {
    case none, option, control, command

    init(storageValue: String?) {
        self = storageValue.flatMap(Self.init(rawValue:)) ?? .none
    }

    var modifier: ScrollHorizontalModifier? {
        ScrollHorizontalModifier(rawValue: rawValue)
    }
}

enum ScrollWheelAxis {
    case vertical, horizontal
}

struct ScrollZoomAction {
    let axis: ScrollWheelAxis
    let modifier: ScrollHorizontalModifier
    let delta: Double
}

struct ScrollZoomPreferences: Equatable {
    let pinchZoom: ScrollHorizontalModifier?

    var isEnabled: Bool {
        pinchZoom != nil
    }

    init(isAvailable: Bool, boolFor: (String) -> Bool, stringFor: (String) -> String?) {
        func modifier(_ enabled: String, _ key: String) -> ScrollHorizontalModifier? {
            isAvailable && boolFor(enabled) ? ScrollZoomModifier(storageValue: stringFor(key)).modifier : nil
        }
        pinchZoom = modifier(DefaultsKey.pinchZoomEnabled, DefaultsKey.pinchZoomModifier)
    }

    func action(for event: CGEvent) -> ScrollZoomAction? {
        guard let modifier = pinchZoom else { return nil }
        for axis in [ScrollWheelAxis.vertical, .horizontal] {
            if let delta = ScrollWheelSupport.zoomDelta(event, modifier: modifier, axis: axis) {
                return ScrollZoomAction(axis: axis, modifier: modifier, delta: delta)
            }
        }
        return nil
    }
}

struct ScrollZoomGestureState {
    private(set) var preferences: ScrollZoomPreferences?
    private(set) var pinchModifier: ScrollHorizontalModifier?
    private(set) var pinchLocation: CGPoint?
    private var acceptsEvents = false

    mutating func update(_ preferences: ScrollZoomPreferences) -> Bool {
        guard self.preferences != preferences else { return false }
        self.preferences = preferences
        acceptsEvents = false
        return endPinch()
    }

    mutating func start() { acceptsEvents = preferences?.isEnabled == true }

    mutating func stop() -> Bool {
        acceptsEvents = false
        preferences = nil
        return endPinch()
    }

    func accepts(_ preferences: ScrollZoomPreferences) -> Bool {
        acceptsEvents && self.preferences == preferences
    }

    mutating func beginPinch(_ modifier: ScrollHorizontalModifier, at point: CGPoint) -> (endPrevious: Bool, begin: Bool) {
        // AppKit latches a gesture to its starting view, so a moved pointer
        // starts a new one.
        let changed = pinchModifier != modifier || pinchLocation != point
        let endPrevious = changed && pinchModifier != nil
        pinchModifier = modifier
        pinchLocation = point
        return (endPrevious, changed)
    }

    mutating func endPinch() -> Bool {
        guard pinchModifier != nil else { return false }
        pinchModifier = nil
        pinchLocation = nil
        return true
    }
}

/// The direction features' effective settings, shared by both wheel taps.
struct ScrollDirectionPreferences {
    let invertVertical: Bool
    let invertHorizontal: Bool
    let horizontalModifier: ScrollHorizontalModifier?
    let zoom: ScrollZoomPreferences

    var isEnabled: Bool {
        invertVertical || invertHorizontal || horizontalModifier != nil || zoom.isEnabled
    }

    init(isAvailable: (AppFeature) -> Bool,
         boolFor: (String) -> Bool,
         stringFor: (String) -> String?) {
        invertVertical = isAvailable(.scrollInverter) && boolFor(DefaultsKey.scrollInverterEnabled)
        invertHorizontal = isAvailable(.scrollInverter) && boolFor(DefaultsKey.scrollInverterHorizontalEnabled)
        horizontalModifier = isAvailable(.scrollHorizontal) && boolFor(DefaultsKey.scrollHorizontalEnabled)
            ? ScrollHorizontalModifier(storageValue: stringFor(DefaultsKey.scrollHorizontalModifier)) : nil
        zoom = ScrollZoomPreferences(isAvailable: isAvailable(.scrollZoom),
                                     boolFor: boolFor, stringFor: stringFor)
    }

    init(defaults: UserDefaults = .standard) {
        self.init(isAvailable: { defaults.bool(forKey: $0.availabilityKey) },
                  boolFor: { defaults.bool(forKey: $0) },
                  stringFor: { defaults.string(forKey: $0) })
    }
}

struct ScrollWheelEventTraits: Equatable {
    let isContinuous: Bool
    let momentumPhase: Int64
    let scrollPhase: Int64
    let scrollCount: Int64
}

struct ScrollWheelInversionPlan: Equatable {
    let vertical: Bool
    let horizontal: Bool
}

/// A scroll event's three delta fields for one axis.
struct ScrollWheelAxisDelta: Equatable {
    var line: Int64
    var point: Int64
    var fixedPoint: Double

    var hasMovement: Bool { line != 0 || point != 0 || fixedPoint != 0 }
}

extension ScrollWheelAxisDelta {
    init(_ event: CGEvent, axis: ScrollWheelAxis) {
        line = event.getIntegerValueField(axis == .vertical ? .scrollWheelEventDeltaAxis1 : .scrollWheelEventDeltaAxis2)
        point = event.getIntegerValueField(axis == .vertical ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2)
        fixedPoint = event.getDoubleValueField(axis == .vertical ? .scrollWheelEventFixedPtDeltaAxis1 : .scrollWheelEventFixedPtDeltaAxis2)
    }
}

/// Wheel helpers shared by the scroll inverter and smooth scrolling.
enum ScrollWheelSupport {
    /// Both wheel taps sit here, where events carry their target window.
    static let tapLocation: CGEventTapLocation = .cgAnnotatedSessionEventTap

    /// How long after a phased event a phaseless one still counts as touch.
    static let touchGestureGraceSeconds: TimeInterval = 1.0

    /// Marks a smooth glide frame so no wheel feature handles it twice.
    static let syntheticTag: Int64 = 0x564F5253  // "VORS"
    /// Marks a redirected vertical wheel, so side-wheel shortcuts skip it.
    static let horizontalRedirectTag: Int64 = 0x564F5248  // "VORH"

    /// Points in one scroll line; the fixed-point delta counts lines.
    static let pointsPerLine: Double = 10

    /// Turns a vertical-only tick sideways while `modifier` is held alone,
    /// consuming the modifier so the app does not act on it again.
    @discardableResult
    static func redirectVerticalScroll(_ event: CGEvent, modifier: ScrollHorizontalModifier,
                                       targetsOwnWindow: @autoclosure () -> Bool = false) -> Bool {
        guard modifier.isHeldAlone(in: event.flags) else { return false }

        guard isVerticalOnly(event) else { return false }
        // Our own windows use these modifiers for their own gestures.
        guard !targetsOwnWindow() else { return false }

        moveVerticalToHorizontal(event)
        event.flags.remove(modifier.flag)
        event.setIntegerValueField(.eventSourceUserData, value: horizontalRedirectTag)
        return true
    }

    /// Movement on the vertical axis only, as a plain mouse wheel sends it.
    static func isVerticalOnly(_ event: CGEvent) -> Bool {
        (event.getIntegerValueField(.scrollWheelEventDeltaAxis1) != 0
            || event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) != 0
            || event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) != 0)
            && event.getIntegerValueField(.scrollWheelEventDeltaAxis2) == 0
            && event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == 0
            && event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) == 0
    }

    /// The signed zoom distance on one axis while `modifier` is held alone.
    static func zoomDelta(_ event: CGEvent, modifier: ScrollHorizontalModifier,
                          axis: ScrollWheelAxis) -> Double? {
        guard modifier.isHeldAlone(in: event.flags) else { return nil }
        let fields: (CGEventField, CGEventField, CGEventField) = axis == .vertical
            ? (.scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1)
            : (.scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2)
        let line = event.getIntegerValueField(fields.0)
        let point = event.getDoubleValueField(fields.1)
        let fixed = event.getDoubleValueField(fields.2)
        return zoomDelta(point: point, fixed: fixed, line: line)
    }

    static func zoomDelta(point: Double, fixed: Double, line: Int64) -> Double? {
        if point != 0 { return point }
        if fixed != 0 { return fixed }
        return line == 0 ? nil : Double(line)
    }

    static func zoomDelta(_ delta: Double, axis: ScrollWheelAxis,
                          invertVertical: Bool, invertHorizontal: Bool) -> Double {
        switch axis {
        case .vertical: return invertVertical ? -delta : delta
        case .horizontal: return invertHorizontal ? -delta : delta
        }
    }

    /// Moves a vertical-only event to the horizontal axis, keeping its sign.
    static func moveVerticalToHorizontal(_ event: CGEvent) {
        let line = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let point = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        // Line writes rederive pixel fields, so lines go first.
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: line)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: fixed)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: point)
    }

    /// A wheel moves a sideways-only strip unless something around it
    /// scrolls down.
    static func wheelMovesStripSideways(stripScrollsHorizontally: Bool, stripScrollsVertically: Bool,
                                        enclosingScrollsVertically: Bool) -> Bool {
        stripScrollsHorizontally && !stripScrollsVertically && !enclosingScrollsVertically
    }

    /// The raw wheel path: redirect, then invert and scale the axes the
    /// user will actually scroll.
    static func applyDirection(to event: CGEvent, isContinuous: Bool,
                               invertVertical: Bool, invertHorizontal: Bool,
                               horizontalModifier: ScrollHorizontalModifier?,
                               speedMultiplier: Int = 1,
                               targetsOwnWindow: @autoclosure () -> Bool = false) {
        let redirected = event.getIntegerValueField(.eventSourceUserData) == horizontalRedirectTag
            || (horizontalModifier.map {
                redirectVerticalScroll(event, modifier: $0, targetsOwnWindow: targetsOwnWindow())
            } ?? false)
        // Capture both axes first: a line write rederives the other fields.
        let vertical = ScrollWheelAxisDelta(event, axis: .vertical)
        let horizontal = ScrollWheelAxisDelta(event, axis: .horizontal)
        let plan = ScrollWheelSupport.inversionPlan(
            hasVerticalMovement: vertical.hasMovement,
            hasHorizontalMovement: horizontal.hasMovement,
            shiftRedirectsVertical: !isContinuous && event.flags.contains(.maskShift),
            invertVertical: invertVertical,
            invertHorizontal: invertHorizontal
        )
        let factor = Int64(speedMultiplier)
        let verticalFactor = plan.vertical ? -factor : factor
        let horizontalFactor = plan.horizontal ? -factor : factor
        let changeVertical = vertical.hasMovement && verticalFactor != 1
        let changeHorizontal = horizontal.hasMovement && horizontalFactor != 1
        if changeVertical {
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1,
                                       value: Int64(Int16(clamping: vertical.line * verticalFactor)))
        }
        if changeHorizontal {
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2,
                                       value: Int64(Int16(clamping: horizontal.line * horizontalFactor)))
        }
        // A slow notch can be one line but one point; keep its precise fields.
        let preservePrecision = speedMultiplier != 1 || isContinuous || redirected
        if changeVertical && (preservePrecision || vertical.line == 0) {
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1,
                                       value: Int64(Int32(clamping: vertical.point * verticalFactor)))
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1,
                                      value: vertical.fixedPoint * Double(verticalFactor))
        }
        if changeHorizontal && (preservePrecision || horizontal.line == 0) {
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2,
                                       value: Int64(Int32(clamping: horizontal.point * horizontalFactor)))
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2,
                                      value: horizontal.fixedPoint * Double(horizontalFactor))
        }
    }

    static func isMouseWheel(_ traits: ScrollWheelEventTraits,
                             secondsSinceLastGesturePhase: TimeInterval?) -> Bool {
        if !traits.isContinuous {
            return true
        }
        guard traits.momentumPhase == 0, traits.scrollPhase == 0 else {
            return false
        }
        // Touch devices send a phaseless event with a scroll count between
        // gesture and momentum; wheels never send phases.
        if traits.scrollCount != 0,
           let elapsed = secondsSinceLastGesturePhase,
           elapsed <= touchGestureGraceSeconds {
            return false
        }
        return true
    }

    /// Shift turns a discrete vertical tick sideways after the tap, so the
    /// horizontal setting applies to it.
    static func inversionPlan(hasVerticalMovement: Bool,
                              hasHorizontalMovement: Bool,
                              shiftRedirectsVertical: Bool,
                              invertVertical: Bool,
                              invertHorizontal: Bool) -> ScrollWheelInversionPlan {
        let shiftRedirectsVertically = shiftRedirectsVertical
            && hasVerticalMovement
            && !hasHorizontalMovement
        return ScrollWheelInversionPlan(
            vertical: hasVerticalMovement
                && (shiftRedirectsVertically ? invertHorizontal : invertVertical),
            horizontal: hasHorizontalMovement && invertHorizontal
        )
    }
}

// MARK: - Linear scrolling

/// Every notch worth the same distance however fast the wheel spins: macOS
/// puts acceleration into the delta, so each event is capped at one notch.
extension ScrollWheelSupport {
    /// Lines one notch scrolls.
    static let linesPerNotchRange = 1...10
    static let defaultLinesPerNotch = 3

    /// Lines per notch for this event, or nil when linear scrolling is off,
    /// uninstalled or the app is excepted.
    static func linearLinesPerNotch(defaults: UserDefaults, isAvailable: Bool,
                                    isExcepted: () -> Bool) -> Int? {
        guard isAvailable, defaults.bool(forKey: DefaultsKey.linearScrollEnabled), !isExcepted() else {
            return nil
        }
        return sanitizedLinesPerNotch(defaults.integer(forKey: DefaultsKey.linearScrollLines))
    }

    /// Clamps the persisted value; 0 means the default.
    static func sanitizedLinesPerNotch(_ value: Int) -> Int {
        guard value != 0 else { return defaultLinesPerNotch }
        return min(max(value, linesPerNotchRange.lowerBound), linesPerNotchRange.upperBound)
    }

    /// The notch count of a discrete event: any line movement is one notch;
    /// a high-resolution fraction stays a fraction; points-only drivers use points.
    static func discreteTicks(line: Int64, fixedPoint: Double, point: Int64) -> Double {
        if line != 0 { return line > 0 ? 1 : -1 }
        if fixedPoint.isFinite, fixedPoint != 0 { return fixedPoint }
        return Double(point) / pointsPerLine
    }

    /// The notch count of a continuous event, in lines; points win.
    static func continuousTicks(fixedPointDelta: Double, pointDelta: Double) -> Double {
        guard fixedPointDelta.isFinite, pointDelta.isFinite else { return 0 }
        return pointDelta != 0 ? pointDelta / pointsPerLine : fixedPointDelta
    }

    /// At most one notch, multiplied out, keeping the sign.
    static func linearLines(ticks: Double, linesPerNotch: Int) -> Double {
        guard ticks.isFinite, ticks != 0 else { return 0 }
        let lines = min(abs(ticks), 1) * Double(sanitizedLinesPerNotch(linesPerNotch))
        return ticks < 0 ? -lines : lines
    }

    /// The capped fields to write back, plus the fraction to carry. A
    /// discrete event gets only its line count (the system rederives the
    /// rest); a continuous one gets all three.
    static func linearDelta(_ delta: ScrollWheelAxisDelta,
                            isContinuous: Bool,
                            linesPerNotch: Int,
                            speedMultiplier: Int = 1,
                            carry: Double) -> (delta: ScrollWheelAxisDelta, carry: Double) {
        let ticks = isContinuous
            ? continuousTicks(fixedPointDelta: delta.fixedPoint, pointDelta: Double(delta.point))
            : discreteTicks(line: delta.line, fixedPoint: delta.fixedPoint, point: delta.point)
        // Scale before rounding: the next tick may have another modifier.
        let lines = linearLines(ticks: ticks, linesPerNotch: linesPerNotch) * Double(speedMultiplier)
        let kept = SmoothScrollSupport.carry(carry, continuing: lines)
        if isContinuous {
            let points = SmoothScrollSupport.wholePixels(lines * pointsPerLine,
                                                         carry: kept * pointsPerLine)
            let wholeLines = points.pixels / pointsPerLine
            return (ScrollWheelAxisDelta(line: Int64(wholeLines.rounded(.towardZero)),
                                         point: Int64(points.pixels),
                                         fixedPoint: wholeLines),
                    points.carry / pointsPerLine)
        }
        let wholeLines = SmoothScrollSupport.wholePixels(lines, carry: kept)
        return (ScrollWheelAxisDelta(line: Int64(wholeLines.pixels), point: 0, fixedPoint: 0),
                wholeLines.carry)
    }

    /// Writes linear scrolling's fields; a nil axis is left alone. Lines go
    /// first, since a line write rederives the other fields.
    static func writeLinear(vertical: ScrollWheelAxisDelta?, horizontal: ScrollWheelAxisDelta?,
                            to event: CGEvent, isContinuous: Bool) {
        if let vertical { event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: vertical.line) }
        if let horizontal { event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: horizontal.line) }
        guard isContinuous else { return }
        if let vertical {
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: vertical.point)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: vertical.fixedPoint)
        }
        if let horizontal {
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: horizontal.point)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: horizontal.fixedPoint)
        }
    }
}

// MARK: - Modifier-held scroll speed

/// Hold a key while rolling the wheel to multiply each tick's distance.
extension ScrollWheelSupport {
    /// How many times farther a modifier-held notch scrolls.
    static let speedMultiplierRange = 2...15
    static let defaultSpeedMultiplier = 3

    static func sanitizedSpeedMultiplier(_ value: Int) -> Int {
        guard value != 0 else { return defaultSpeedMultiplier }
        return min(max(value, speedMultiplierRange.lowerBound), speedMultiplierRange.upperBound)
    }
}

/// Modifier-held scroll speed, shared by both wheel taps.
struct ScrollSpeedPreferences {
    let modifier: ScrollHorizontalModifier?
    let multiplier: Int

    init(isAvailable: Bool, boolFor: (String) -> Bool, stringFor: (String) -> String?,
         intFor: (String) -> Int) {
        if isAvailable, boolFor(DefaultsKey.scrollSpeedEnabled) {
            modifier = stringFor(DefaultsKey.scrollSpeedModifier)
                .flatMap(ScrollHorizontalModifier.init(rawValue:)) ?? .option
            multiplier = ScrollWheelSupport.sanitizedSpeedMultiplier(
                intFor(DefaultsKey.scrollSpeedMultiplier))
        } else {
            modifier = nil
            multiplier = ScrollWheelSupport.defaultSpeedMultiplier
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.init(isAvailable: AppFeature.scrollSpeed.isAvailable(in: defaults),
                  boolFor: { defaults.bool(forKey: $0) },
                  stringFor: { defaults.string(forKey: $0) },
                  intFor: { defaults.integer(forKey: $0) })
    }

    /// The speed key held for this tick, if any. Horizontal redirection wins
    /// on vertical-only ticks; targets are resolved only for a real match.
    func matchingModifier(for event: CGEvent, horizontalModifier: ScrollHorizontalModifier?,
                          isExcepted: @autoclosure () -> Bool,
                          targetsOwnWindow: @autoclosure () -> Bool) -> ScrollHorizontalModifier? {
        guard let modifier, modifier.isHeldAlone(in: event.flags) else { return nil }
        if !ScrollWheelAxisDelta(event, axis: .horizontal).hasMovement {
            guard horizontalModifier != modifier,
                  ScrollWheelAxisDelta(event, axis: .vertical).hasMovement else { return nil }
        }
        guard !isExcepted(), !targetsOwnWindow() else { return nil }
        return modifier
    }
}

// MARK: - HID stage

/// Tells wheel events that came in at the HID stage from those posted
/// lower down, where Screen Sharing and VNC post the controlling Mac's
/// already-shaped scroll. Hardware events (source pid 0) always count; a
/// posted one counts when the HID tap noted its timestamp. Both are compared
/// in nanoseconds (the HID stage reads hardware events in mach ticks), and
/// the last few hundred are kept since events overtake one another.
struct ScrollWheelHIDStageLedger {
    static let capacity = 256
    /// Rounding slack, far below the time between two wheel events.
    static let tolerance: UInt64 = 1_000

    /// While no HID tap notes anything, every event counts as local.
    var isWatching = false
    private var timestamps = [UInt64](repeating: 0, count: capacity)
    private var next = 0

    /// `raw` is the timestamp as the tap reads it, in either unit.
    mutating func note(_ raw: UInt64, nowTicks: UInt64 = mach_absolute_time(),
                       timebase: EventTimestamp.Timebase = EventTimestamp.machTimebase) {
        timestamps[next] = EventTimestamp.nanoseconds(raw: raw, nowTicks: nowTicks, timebase: timebase)
        next = (next + 1) % Self.capacity
    }

    func passed(_ raw: UInt64, sourceProcessID: Int64, nowTicks: UInt64 = mach_absolute_time(),
                timebase: EventTimestamp.Timebase = EventTimestamp.machTimebase) -> Bool {
        guard isWatching else { return true }
        guard sourceProcessID != 0 else { return true }
        guard raw != 0 else { return false }
        let nanoseconds = EventTimestamp.nanoseconds(raw: raw, nowTicks: nowTicks, timebase: timebase)
        return timestamps.contains { noted in
            noted != 0 && (noted >= nanoseconds ? noted - nanoseconds : nanoseconds - noted) <= Self.tolerance
        }
    }

    mutating func reset() {
        isWatching = false
        timestamps = [UInt64](repeating: 0, count: Self.capacity)
        next = 0
    }
}

/// Whether the wheel targets one of our windows, from a WindowServer
/// snapshot that lives half a second and is re-hit-tested per tick.
final class ScrollWheelTargetCache {
    private static let resolveLifetime: TimeInterval = 0.5

    struct OwnWindow: Equatable {
        let id: CGWindowID
        var frame: CGRect
        var visible: Bool
        var alpha: Double
        var ignoresMouseEvents: Bool
        var level: Int
    }

    struct Window {
        let frame: CGRect
        let isOwn: Bool
    }

    private struct Snapshot {
        let windows: [Window]
        let target: Int?
        let point: CGPoint
        let resolvedAt: TimeInterval

        func holds(_ point: CGPoint, now: TimeInterval) -> Bool {
            guard now >= resolvedAt, now - resolvedAt < ScrollWheelTargetCache.resolveLifetime else { return false }
            if point == self.point { return true }
            guard target != nil else { return false }
            return windows.firstIndex { $0.frame.contains(point) } == target
        }

        var isOwn: Bool { target.map { windows[$0].isOwn } ?? false }
    }

    private let lock = NSLock()
    private let ownProcessID: Int32
    private let now: () -> TimeInterval
    private let lookup: () -> [[String: Any]]
    private var enabled = false
    private var generation: UInt64 = 0
    private var ownWindows: [OwnWindow] = []
    private var orderedWindowIDs: [CGWindowID] = []
    private var snapshot: Snapshot?

    init(ownProcessID: Int32, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         lookup: @escaping () -> [[String: Any]] = WindowServerSupport.onScreenWindowInfo) {
        self.ownProcessID = ownProcessID
        self.now = now
        self.lookup = lookup
    }

    func setEnabled(_ enabled: Bool) {
        lock.withLock {
            guard self.enabled != enabled else { return }
            self.enabled = enabled
            generation &+= 1
            snapshot = nil
            if !enabled {
                ownWindows = []
                orderedWindowIDs = []
            }
        }
    }

    /// Unchanged AppKit state keeps the cache.
    func update(ownWindows: [OwnWindow], orderedWindowIDs: [CGWindowID]) {
        lock.withLock {
            guard enabled, self.ownWindows != ownWindows || self.orderedWindowIDs != orderedWindowIDs else { return }
            self.ownWindows = ownWindows
            self.orderedWindowIDs = orderedWindowIDs
            generation &+= 1
            snapshot = nil
        }
    }

    func contains(_ point: CGPoint) -> Bool {
        // WindowServer is read outside the lock, so the tap never waits on
        // main. A read that our windows changed under still answers its own
        // tick but is not kept.
        let time = now()
        let state = lock.withLock { () -> (answer: Bool?, generation: UInt64, clickThrough: Set<CGWindowID>) in
            guard enabled else { return (false, generation, []) }
            if let snapshot, snapshot.holds(point, now: time) { return (snapshot.isOwn, generation, []) }
            return (nil, generation, Set(ownWindows.filter(\.ignoresMouseEvents).map(\.id)))
        }
        if let answer = state.answer { return answer }
        let windows = Self.windows(in: lookup(), ownProcessID: ownProcessID,
                                   clickThroughWindowIDs: state.clickThrough)
        let resolved = Snapshot(windows: windows, target: windows.firstIndex { $0.frame.contains(point) },
                                point: point, resolvedAt: time)
        return lock.withLock { () -> Bool in
            guard enabled else { return false }
            if generation == state.generation { snapshot = resolved }
            return resolved.isOwn
        }
    }

    /// Front to back, any layer; our click-through windows are left out.
    static func windows(in windows: [[String: Any]], ownProcessID: Int32,
                        clickThroughWindowIDs: Set<CGWindowID>) -> [Window] {
        windows.compactMap { window in
            guard let frame = WindowServerSupport.bounds(from: window),
                  (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0 else { return nil }
            let isOwn = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == ownProcessID
            if isOwn, let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
               clickThroughWindowIDs.contains(number) { return nil }
            return Window(frame: frame, isOwn: isOwn)
        }
    }
}
