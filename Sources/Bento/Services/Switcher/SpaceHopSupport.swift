// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics

/// Pure decisions behind showing and reaching windows that live on a Space the
/// user is not currently looking at (issue #339).
enum SpaceHopSupport {
    /// The largest number of "move a space" steps a hop will replay.
    static let maximumArrowSteps = 16

    /// What a hop does right after activating the app.
    enum FirstStage: Equatable {
        /// Activating the app travels on its own, so wait for it to land.
        case waitForActivationTravel
        /// Activation cannot travel; the move has to be asked for right away.
        case moveASpace
    }

    /// macOS follows an activation to another Space only when the app has no
    /// window where the user is already looking.
    static func firstStage(appHasWindowOnVisibleSpace: Bool,
                           directRaiseSucceeded: Bool = false) -> FirstStage {
        if directRaiseSucceeded { return .waitForActivationTravel }
        return appHasWindowOnVisibleSpace ? .moveASpace : .waitForActivationTravel
    }

    /// Whether an arrival pulse should run the focus pass again (issue #1733).
    static func arrivalPulseShouldFocus(isFirstPulse: Bool,
                                        targetSpaceIsVisible: @autoclosure () -> Bool,
                                        targetWindowID: CGWindowID,
                                        windowOwnerPID: pid_t,
                                        frontmostPID: pid_t?,
                                        focusedWindowID: @autoclosure () -> CGWindowID?) -> Bool {
        guard !isFirstPulse, targetSpaceIsVisible() else { return true }
        guard frontmostPID == windowOwnerPID else { return true }
        return focusedWindowID() != targetWindowID
    }

    /// A window the window server places on at least one Space, none of which
    /// is visible right now, is a real window parked elsewhere.
    static func isParkedOnHiddenSpace(windowSpaces: [UInt64], visibleSpaces: Set<UInt64>) -> Bool {
        guard !windowSpaces.isEmpty, !visibleSpaces.isEmpty else { return false }
        return !windowSpaces.contains { visibleSpaces.contains($0) }
    }

    /// Whether at least one Space assigned to a window is a native fullscreen
    /// Space.
    static func isOnFullscreenSpace(windowSpaces: [UInt64],
                                    fullscreenSpaces: Set<UInt64>) -> Bool {
        windowSpaces.contains { fullscreenSpaces.contains($0) }
    }

    /// The window server marks surfaces that must stay out of app window
    /// cycling.
    static func isExcludedFromWindowCycle(windowTags: UInt64) -> Bool {
        let ignoresCycleTag: UInt64 = 1 << 18
        return windowTags & ignoresCycleTag != 0
    }

    /// Hiding an app tags each window it takes off screen.
    static func isHiddenWithApp(windowTags: UInt64) -> Bool {
        let hiddenWithAppTag: UInt64 = 1 << 39
        return windowTags & hiddenWithAppTag != 0
    }

    /// Minimizing a window into the Dock tags it from the start of the
    /// animation until it is restored.
    static func isMinimized(windowTags: UInt64) -> Bool {
        let minimizedTag: UInt64 = 1 << 60
        return windowTags & minimizedTag != 0
    }

    /// The windows a window query's answer tags as hidden with their app.
    static func windowsHiddenWithApp(windowTags: [CGWindowID: UInt64]) -> Set<CGWindowID>? {
        guard windowTags.values.contains(where: { $0 != 0 }) else { return nil }
        return Set(windowTags.filter { isHiddenWithApp(windowTags: $0.value) }.keys)
    }

    /// How many "move a space" presses take the user from the visible Space to
    /// `target`.
    static func arrowSteps(orderedSpacesPerDisplay: [[UInt64]],
                           visibleSpaces: Set<UInt64>,
                           target: UInt64) -> Int? {
        guard let row = orderedSpacesPerDisplay.first(where: { $0.contains(target) }) else { return nil }
        guard !visibleSpaces.contains(target) else { return nil }
        guard let targetIndex = row.firstIndex(of: target),
              let currentIndex = row.firstIndex(where: { visibleSpaces.contains($0) })
        else { return nil }
        let steps = targetIndex - currentIndex
        guard steps != 0, abs(steps) <= maximumArrowSteps else { return nil }
        return steps
    }

    /// Translates the modifier mask reported for a system Spaces shortcut into
    /// event flags for replaying it.
    static func eventFlags(fromCarbonModifiers modifiers: UInt32) -> CGEventFlags {
        var flags = CGEventFlags()
        if modifiers & 0x20000 != 0 { flags.insert(.maskShift) }
        if modifiers & 0x40000 != 0 { flags.insert(.maskControl) }
        if modifiers & 0x80000 != 0 { flags.insert(.maskAlternate) }
        if modifiers & 0x100000 != 0 { flags.insert(.maskCommand) }
        if modifiers & 0x800000 != 0 { flags.insert(.maskSecondaryFn) }
        return flags
    }
}
