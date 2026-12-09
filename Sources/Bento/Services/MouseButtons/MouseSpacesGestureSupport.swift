// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// The pure half of the Spaces and Mission Control drag: how far a held
/// button travels before it fires, in which direction, and how often a
/// continued drag repeats.
enum MouseSpacesGestureSupport {
    /// Pixels of horizontal travel per Space change.
    static let spaceStep: CGFloat = 220

    /// Pixels of vertical travel that open an overview.
    static let overviewStep: CGFloat = 150

    /// The system drops a Space change posted during its ~1/3 s slide.
    static let spaceRepeatCooldown: TimeInterval = 0.35

    /// Travel banked during the cooldown, so a flick queues at most one more change.
    static let bankedTravelLimit: CGFloat = spaceStep

    enum Action: Equatable {
        case spaceLeft
        case spaceRight
        case missionControl
        case appExpose
    }

    /// Reads the drag like a trackpad swipe: only the Space directions swap.
    static func resolved(_ action: Action, followsDrag: Bool) -> Action {
        guard followsDrag else { return action }
        switch action {
        case .spaceLeft: return .spaceRight
        case .spaceRight: return .spaceLeft
        case .missionControl, .appExpose: return action
        }
    }

    /// The axis a press settled on at its first firing; it keeps it.
    enum Axis: Equatable {
        case horizontal
        case vertical
    }

    /// One held press, fed pointer positions in top-left coordinates
    /// (a smaller y means upward).
    struct Tracker {
        private(set) var axis: Axis?
        /// A press that never fired is still a click.
        private(set) var didFire = false

        private var lastPoint: CGPoint
        private var accumulatedX: CGFloat = 0
        private var accumulatedY: CGFloat = 0
        private var lastFiredAt: TimeInterval?

        init(origin: CGPoint) {
            lastPoint = origin
        }

        mutating func advance(to point: CGPoint, now: TimeInterval) -> Action? {
            guard point.x.isFinite, point.y.isFinite else { return nil }
            let deltaX = point.x - lastPoint.x
            let deltaY = point.y - lastPoint.y
            lastPoint = point
            accumulatedX += deltaX
            accumulatedY += deltaY

            guard let resolved = axis ?? committedAxis() else { return nil }
            switch resolved {
            case .vertical:
                axis = .vertical
                // An overview is a toggle, so it fires once per press.
                guard !didFire else { return nil }
                didFire = true
                return accumulatedY < 0 ? .missionControl : .appExpose
            case .horizontal:
                axis = .horizontal
                if let lastFiredAt, now - lastFiredAt < MouseSpacesGestureSupport.spaceRepeatCooldown {
                    accumulatedX = min(max(accumulatedX, -MouseSpacesGestureSupport.bankedTravelLimit),
                                       MouseSpacesGestureSupport.bankedTravelLimit)
                    return nil
                }
                guard abs(accumulatedX) >= MouseSpacesGestureSupport.spaceStep else { return nil }
                let goesLeft = accumulatedX < 0
                accumulatedX += goesLeft ? MouseSpacesGestureSupport.spaceStep
                                         : -MouseSpacesGestureSupport.spaceStep
                lastFiredAt = now
                didFire = true
                return goesLeft ? .spaceLeft : .spaceRight
            }
        }

        /// The first axis past its threshold; if both, the one further past.
        private func committedAxis() -> Axis? {
            let horizontal = abs(accumulatedX) / MouseSpacesGestureSupport.spaceStep
            let vertical = abs(accumulatedY) / MouseSpacesGestureSupport.overviewStep
            if horizontal >= 1, horizontal >= vertical { return .horizontal }
            if vertical >= 1 { return .vertical }
            return nil
        }
    }

    static func canBind(_ input: Int64) -> Bool {
        input == 2 || MouseButtonShortcutSupport.buttonRange.contains(input)
    }

    /// The bound button, or nil when the gesture is off or a shortcut or the
    /// radial menu already owns it.
    static func boundButton(isAvailable: Bool,
                            isEnabled: Bool,
                            button: Int64,
                            hasShortcut: (Int64) -> Bool,
                            claimedByWheel: (Int64) -> Bool) -> Int64? {
        guard isAvailable, isEnabled, canBind(button),
              !hasShortcut(button), !claimedByWheel(button) else { return nil }
        return button
    }
}
