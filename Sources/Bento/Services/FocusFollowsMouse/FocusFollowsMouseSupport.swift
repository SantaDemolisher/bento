// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

enum FocusFollowsMouseSupport {
    static let defaultDelayMilliseconds = 250
    static let delayRange = 100...3_000

    static func sanitizedDelay(_ milliseconds: Int) -> Int {
        min(max(milliseconds, delayRange.lowerBound), delayRange.upperBound)
    }

    /// Asks only the app owning the native mouse target. This app's own
    /// interactive panels stop the scan: entering our Accessibility tree from
    /// a worker can deadlock against main.
    static func queryWindow<Result>(in windows: [[String: Any]],
                                    at point: CGPoint,
                                    pointerWindowID: CGWindowID,
                                    ownProcessID: pid_t,
                                    clickThroughWindowIDs: Set<CGWindowID>,
                                    query: (pid_t) -> Result?) -> Result? {
        guard pointerWindowID != kCGNullWindowID else { return nil }
        for window in windows {
            guard let bounds = WindowServerSupport.bounds(from: window),
                  bounds.contains(point),
                  (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0
            else { continue }

            guard let processID = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  processID > 0 else { return nil }
            if processID == ownProcessID {
                guard let windowID = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      clickThroughWindowIDs.contains(windowID) else { return nil }
                continue
            }
            guard (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value == pointerWindowID
            else { continue }
            // Hover never follows the Dock, menu bar, banners or desktop.
            guard let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  MouseAppExceptionSupport.appWindowLayers.contains(layer)
            else { return nil }
            return query(processID)
        }
        return nil
    }

    static func shouldActivate(targetWindowID: CGWindowID,
                               focusedWindowID: CGWindowID?,
                               focusedWindowBlocksTarget: Bool,
                               focusedWindowSharesRoot: Bool,
                               targetAppIsFrontmost: Bool) -> Bool {
        guard targetAppIsFrontmost else { return true }
        // Games may not expose focus through Accessibility. Reasserting it can
        // release their captured pointer, so require a known different window.
        guard let focusedWindowID else { return false }
        // A blocking sheet hands focus straight back, and moving focus between
        // a window and its own suggestion list or popover closes it.
        return focusedWindowID != targetWindowID && !focusedWindowBlocksTarget
            && !focusedWindowSharesRoot
    }

    /// The top of a chain of child windows, or the window itself.
    static func rootWindowID(of windowID: CGWindowID,
                             parentWindowID: (CGWindowID) -> CGWindowID?) -> CGWindowID {
        var root = windowID
        var visited: Set<CGWindowID> = [windowID]
        while let parent = parentWindowID(root), parent != kCGNullWindowID,
              visited.insert(parent).inserted {
            root = parent
        }
        return root
    }

    /// Only while that app is in front and still reports that window.
    static func shouldRestoreFocus(to previousWindowID: CGWindowID,
                                   reportedFocusedWindowID: CGWindowID?,
                                   appIsFrontmost: Bool) -> Bool {
        appIsFrontmost && reportedFocusedWindowID == previousWindowID
    }
}

struct FocusFollowsMouseEvaluation: Equatable {
    let point: CGPoint
    let generation: UInt64
}

struct FocusFollowsMouseState: Equatable {
    private enum EvaluationPhase: Equatable {
        case pending, evaluating, completed, cancelled
    }

    private(set) var point: CGPoint?
    private(set) var movedAt: TimeInterval = 0
    private(set) var generation: UInt64 = 0
    private var phase = EvaluationPhase.pending
    private var windowID: CGWindowID?
    private var lastMovementAt: TimeInterval = 0
    private var movedDuringEvaluation = false

    var hasPendingEvaluation: Bool {
        point != nil && phase == .pending
    }

    /// With a window ID, moving within that window keeps the delay running;
    /// without one, movement restarts it.
    mutating func recordMovement(to point: CGPoint, at time: TimeInterval, windowID: CGWindowID? = nil) {
        defer {
            self.point = point
            lastMovementAt = time
        }
        if let windowID, windowID == self.windowID, self.point != nil {
            if phase == .evaluating { movedDuringEvaluation = true }
            if phase != .cancelled { return }
        }
        self.windowID = windowID
        movedAt = time
        generation &+= 1
        phase = .pending
        movedDuringEvaluation = false
    }

    mutating func reset() {
        point = nil
        generation &+= 1
        phase = .pending
        movedDuringEvaluation = false
    }

    mutating func nextEvaluation(at time: TimeInterval,
                                 delayMilliseconds: Int) -> FocusFollowsMouseEvaluation? {
        guard let point,
              hasPendingEvaluation,
              time - movedAt >= Double(FocusFollowsMouseSupport.sanitizedDelay(delayMilliseconds)) / 1_000
        else { return nil }
        phase = .evaluating
        movedDuringEvaluation = false
        return FocusFollowsMouseEvaluation(point: point, generation: generation)
    }

    /// A failed attempt retries only after movement, including movement during it.
    mutating func finishEvaluation(_ evaluation: FocusFollowsMouseEvaluation, succeeded: Bool) {
        guard isCurrent(evaluation) else { return }
        phase = succeeded ? .completed : .cancelled
        if !succeeded, movedDuringEvaluation {
            movedAt = lastMovementAt
            generation &+= 1
            phase = .pending
        }
        movedDuringEvaluation = false
    }

    func isCurrent(_ evaluation: FocusFollowsMouseEvaluation) -> Bool {
        evaluation.generation == generation && phase == .evaluating
    }
}
