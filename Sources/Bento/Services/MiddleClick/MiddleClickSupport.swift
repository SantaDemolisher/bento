// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// What to do with an incoming physical trackpad press.
enum MiddleClickClickAction: Equatable {
    case transform
    case passThrough
    /// A synthesized bounce right after a transformed click is dropped.
    case swallow
}

enum MiddleClickSupport {
    /// Frames stream while fingers touch; an older one means they lifted.
    static let fingerFreshness: TimeInterval = 0.25

    /// A click arriving with the last finger's touchdown is tap-to-click, not a press.
    static let minimumSettle: TimeInterval = 0.04

    static let repeatGuard: TimeInterval = 0.30

    /// Only real presses count. System three-finger drag synthesizes clicks
    /// from unpressed contact, so with it on the press moves to four fingers.
    static func actionForClick(fingerCount: Int,
                               frameAge: TimeInterval,
                               settledFor: TimeInterval,
                               sinceLastTransformEnd: TimeInterval?,
                               systemDragGestureEnabled: Bool) -> MiddleClickClickAction {
        let pressFingers = systemDragGestureEnabled ? 4 : 3
        guard fingerCount == pressFingers, frameAge >= 0, frameAge <= fingerFreshness else {
            return .passThrough
        }
        if let sinceLastTransformEnd, sinceLastTransformEnd >= 0,
           sinceLastTransformEnd < repeatGuard {
            return .swallow
        }
        guard settledFor >= minimumSettle else { return .passThrough }
        return .transform
    }

    // MARK: - Tap to middle click (opt-in)

    static let tapMaxDuration: TimeInterval = 0.35

    /// Centroid travel (normalized 0...1) before the touch is a swipe.
    static let tapMovementLimit: Float = 0.03

    /// Spread change before the touch is a pinch, whose centroid stays still.
    static let tapSpreadChangeLimit: Float = 0.04

    /// Taps are ignored briefly after typing.
    static let tapKeyboardIdle: TimeInterval = 0.5

    /// With system three-finger drag on, only a four-finger tap can fire.
    static func tapShouldFire(duration: TimeInterval,
                              maxMovement: Float,
                              maxSpreadChange: Float,
                              exceededFingerCount: Bool,
                              buttonPressedDuring: Bool,
                              positionUnavailable: Bool,
                              systemDragGestureEnabled: Bool,
                              tapFingers: Int,
                              secondsSinceLastKeyDown: TimeInterval = .infinity) -> Bool {
        guard tapFingers == 3 || tapFingers == 4 else { return false }
        guard !exceededFingerCount, !buttonPressedDuring, !positionUnavailable else { return false }
        guard secondsSinceLastKeyDown >= tapKeyboardIdle else { return false }
        guard duration > 0, duration <= tapMaxDuration else { return false }
        guard maxMovement <= tapMovementLimit else { return false }
        guard maxSpreadChange <= tapSpreadChangeLimit else { return false }
        if tapFingers == 3, systemDragGestureEnabled { return false }
        return true
    }

    /// Four fingers (three belong to macOS), or 0 when middle click already uses four.
    static func radialMenuTapFingers(radialMenuWantsTap: Bool, middleClickTapFingers: Int) -> Int {
        radialMenuWantsTap && middleClickTapFingers != 4 ? 4 : 0
    }
}
