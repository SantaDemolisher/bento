// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics

/// Pure decisions behind showing and reaching windows that live on a Space the
/// user is not currently looking at (issue #339).
enum SpaceHopSupport {
    /// The largest number of "move a space" steps a hop will replay.
    static let maximumArrowSteps = 16

    /// A window the window server places on at least one Space, none of which
    /// is visible right now, is a real window parked elsewhere.
    static func isParkedOnHiddenSpace(windowSpaces: [UInt64], visibleSpaces: Set<UInt64>) -> Bool {
        guard !windowSpaces.isEmpty, !visibleSpaces.isEmpty else { return false }
        return !windowSpaces.contains { visibleSpaces.contains($0) }
    }

    /// Whether at least one Space assigned to a window is a native fullscreen
    /// Space.
    static func isOnFullscreenSpace(windowSpaces: [UInt64], fullscreenSpaces: Set<UInt64>) -> Bool {
        windowSpaces.contains { fullscreenSpaces.contains($0) }
    }

    /// The window server marks surfaces that must stay out of app window
    /// cycling.
    static func isExcludedFromWindowCycle(windowTags: UInt64) -> Bool { windowTags & 1 << 18 != 0 }

    /// Hiding an app tags each window it takes off screen.
    static func isHiddenWithApp(windowTags: UInt64) -> Bool { windowTags & 1 << 39 != 0 }

    /// Minimizing a window into the Dock tags it from the start of the
    /// animation until it is restored.
    static func isMinimized(windowTags: UInt64) -> Bool { windowTags & 1 << 60 != 0 }

    /// The windows a window query's answer tags as hidden with their app.
    static func windowsHiddenWithApp(windowTags: [CGWindowID: UInt64]) -> Set<CGWindowID>? {
        guard windowTags.values.contains(where: { $0 != 0 }) else { return nil }
        return Set(windowTags.filter { isHiddenWithApp(windowTags: $0.value) }.keys)
    }

    /// How many "move a space" presses take the user from the visible Space to
    /// `target`.
    static func arrowSteps(orderedSpacesPerDisplay: [[UInt64]], visibleSpaces: Set<UInt64>, target: UInt64) -> Int? {
        guard let row = orderedSpacesPerDisplay.first(where: { $0.contains(target) }),
              let targetIndex = row.firstIndex(of: target),
              let currentIndex = row.firstIndex(where: visibleSpaces.contains), !visibleSpaces.contains(target)
        else { return nil }
        let steps = targetIndex - currentIndex
        return abs(steps) <= maximumArrowSteps ? steps : nil
    }

    /// Translates the modifier mask reported for a system Spaces shortcut into
    /// event flags for replaying it.
    static func eventFlags(fromCarbonModifiers modifiers: UInt32) -> CGEventFlags {
        let masks: [(UInt32, CGEventFlags)] = [(0x20000, .maskShift), (0x40000, .maskControl),
                                               (0x80000, .maskAlternate),
                                               (0x100000, .maskCommand), (0x800000, .maskSecondaryFn)]
        return CGEventFlags(masks.filter { modifiers & $0.0 != 0 }.map(\.1))
    }
}
