// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Carbon.HIToolbox
import CoreGraphics
import Foundation

enum WindowLayoutTargetCapability: Equatable {
    case position
    case frame
    case fullScreen
}

enum WindowLayoutShortcutConflict: Equatable {
    case directional
    case action(WindowLayoutAction)

    static func find(_ shortcut: GlobalShortcut, directional: GlobalShortcut?,
                     excluding excluded: WindowLayoutAction? = nil,
                     actionShortcut: (WindowLayoutAction) -> GlobalShortcut?) -> Self? {
        if directional == shortcut { return .directional }
        guard let action = WindowLayoutAction.allCases.first(where: {
            $0 != excluded && actionShortcut($0) == shortcut
        }) else { return nil }
        return .action(action)
    }
}

enum WindowLayoutAction: String, CaseIterable, Identifiable {
    case leftHalf, rightHalf, topHalf, bottomHalf, centerHalf
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds, centerTwoThirds
    case topThird, middleThird, bottomThird, topTwoThirds, bottomTwoThirds
    case topQuarter, upperMiddleQuarter, lowerMiddleQuarter, bottomQuarter
    case leftQuarter, leftMiddleQuarter, rightMiddleQuarter, rightQuarter
    case topLeftSixth, topCenterSixth, topRightSixth
    case bottomLeftSixth, bottomCenterSixth, bottomRightSixth
    case topLeft, topRight, bottomLeft, bottomRight
    case maximize, marginMaximize, fullScreen, center
    case previousDisplay, nextDisplay, restore

    var id: String { rawValue }

    var targetCapability: WindowLayoutTargetCapability {
        switch self {
        case .center, .restore:
            return .position
        case .fullScreen:
            return .fullScreen
        default:
            return .frame
        }
    }

    private static let entries = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.written) })
    private var entry: Entry { Self.entries[self]! }

    var title: String { entry.title }
    /// Shared by every place that presents an individual placement action.
    var symbolName: String { entry.symbolName }
    /// Existing actions keep their established shortcuts. New ones must never
    /// claim a system-wide combination unasked.
    var defaultShortcut: GlobalShortcut? { entry.shortcut }

    /// The name its shortcut is saved under; the four halves came first and kept a shorter one.
    var shortcutKey: String {
        let halves: [WindowLayoutAction] = [.leftHalf, .rightHalf, .topHalf, .bottomHalf]
        let name = halves.contains(self) ? String(rawValue.dropLast(4)) : rawValue
        return "windowLayoutShortcut" + name.prefix(1).uppercased() + name.dropFirst()
    }
    /// What each shortcut is on a new Mac, by the name it is saved under.
    static var startingShortcuts: [String: String] {
        Dictionary(uniqueKeysWithValues: allCases.map {
            ($0.shortcutKey, $0.defaultShortcut?.storageValue ?? clearedShortcutStorageValue)
        })
    }

    private struct Entry {
        let title, symbolName: String
        let shortcut: GlobalShortcut?

        init(_ title: String, _ symbolName: String, _ shortcut: GlobalShortcut? = nil) {
            (self.title, self.symbolName, self.shortcut) = (title, symbolName, shortcut)
        }
    }

    private var written: Entry {
        switch self {
        case .leftHalf: Entry("Left", "rectangle.lefthalf.inset.filled", .arranging(kVK_LeftArrow))
        case .rightHalf: Entry("Right", "rectangle.righthalf.inset.filled", .arranging(kVK_RightArrow))
        case .topHalf: Entry("Top", "rectangle.tophalf.filled", .arranging(kVK_UpArrow))
        case .bottomHalf: Entry("Bottom", "rectangle.bottomhalf.filled", .arranging(kVK_DownArrow))
        case .centerHalf: Entry("Center half", "rectangle.center.inset.filled")
        case .leftThird: Entry("Left 1/3", "rectangle.leftthird.inset.filled", .arranging(kVK_ANSI_D))
        case .centerThird: Entry("Center 1/3", "rectangle.center.inset.filled", .arranging(kVK_ANSI_F))
        case .rightThird: Entry("Right 1/3", "rectangle.rightthird.inset.filled", .arranging(kVK_ANSI_G))
        case .leftTwoThirds: Entry("Left 2/3", "rectangle.leadinghalf.filled", .arranging(kVK_ANSI_E))
        case .rightTwoThirds: Entry("Right 2/3", "rectangle.trailinghalf.filled", .arranging(kVK_ANSI_T))
        case .centerTwoThirds: Entry("Center 2/3", "rectangle.center.inset.filled")
        case .topThird: Entry("Top 1/3", "rectangle.portrait.topthird.inset.filled")
        case .middleThird: Entry("Middle 1/3", "rectangle.portrait.center.inset.filled")
        case .bottomThird: Entry("Bottom 1/3", "rectangle.portrait.bottomthird.inset.filled")
        case .topTwoThirds: Entry("Top 2/3", "rectangle.portrait.tophalf.inset.filled")
        case .bottomTwoThirds: Entry("Bottom 2/3", "rectangle.portrait.bottomhalf.inset.filled")
        case .topQuarter: Entry("Top 1/4", "rectangle.topthird.inset.filled")
        case .upperMiddleQuarter: Entry("Upper middle 1/4", "rectangle.tophalf.inset.filled")
        case .lowerMiddleQuarter: Entry("Lower middle 1/4", "rectangle.bottomhalf.inset.filled")
        case .bottomQuarter: Entry("Bottom 1/4", "rectangle.bottomthird.inset.filled")
        case .leftQuarter: Entry("Left 1/4", "rectangle.portrait.leftthird.inset.filled")
        case .leftMiddleQuarter: Entry("Left middle 1/4", "rectangle.portrait.lefthalf.inset.filled")
        case .rightMiddleQuarter: Entry("Right middle 1/4", "rectangle.portrait.righthalf.inset.filled")
        case .rightQuarter: Entry("Right 1/4", "rectangle.portrait.rightthird.inset.filled")
        case .topLeftSixth: Entry("Top left 1/6", "arrow.up.left")
        case .topCenterSixth: Entry("Top center 1/6", "arrow.up")
        case .topRightSixth: Entry("Top right 1/6", "arrow.up.right")
        case .bottomLeftSixth: Entry("Bottom left 1/6", "arrow.down.left")
        case .bottomCenterSixth: Entry("Bottom center 1/6", "arrow.down")
        case .bottomRightSixth: Entry("Bottom right 1/6", "arrow.down.right")
        case .topLeft: Entry("Top left", "arrow.up.left", .arranging(kVK_ANSI_U))
        case .topRight: Entry("Top right", "arrow.up.right", .arranging(kVK_ANSI_I))
        case .bottomLeft: Entry("Bottom left", "arrow.down.left", .arranging(kVK_ANSI_J))
        case .bottomRight: Entry("Bottom right", "arrow.down.right", .arranging(kVK_ANSI_K))
        case .maximize: Entry("Maximize", "arrow.up.left.and.arrow.down.right", .arranging(kVK_Return))
        case .marginMaximize: Entry("Maximize with Margin", "rectangle.inset.filled")
        case .fullScreen: Entry("Full Screen", "rectangle.fill")
        case .center: Entry("Center", "scope", .arranging(kVK_ANSI_C))
        case .restore: Entry("Restore", "arrow.uturn.backward", .arranging(kVK_ANSI_R))
        case .previousDisplay: Entry("Previous display", "arrow.left.to.line")
        case .nextDisplay: Entry("Next display", "arrow.right.to.line", .preset(kVK_RightArrow))
        }
    }

    /// Stored value meaning the user removed this action's shortcut (issue
    /// #169): most people use a handful of layouts, and every registered
    /// hotkey occupies a system-wide key combo other apps then cannot use.
    static let clearedShortcutStorageValue = "none"

    /// Resolves a stored shortcut value: the saved shortcut, the default when
    /// nothing was saved or the value is corrupt, or nil when the user
    /// explicitly cleared it.
    static func resolvedShortcut(storedValue: String?,
                                 defaultShortcut: GlobalShortcut?) -> GlobalShortcut? {
        guard let storedValue else { return defaultShortcut }
        if storedValue == clearedShortcutStorageValue { return nil }
        return GlobalShortcut(storageValue: storedValue) ?? defaultShortcut
    }

    /// The action's effective shortcut; nil when the user removed it.
    var savedShortcut: GlobalShortcut? {
        Self.resolvedShortcut(storedValue: UserDefaults.standard.string(forKey: shortcutKey),
                              defaultShortcut: defaultShortcut)
    }

    /// Which actions the user hid from the layout grid, parsed from the
    /// stored comma-separated list.
    static func hiddenActions(from storedValue: String) -> Set<WindowLayoutAction> {
        Set(storedValue.split(separator: ",")
            .compactMap { WindowLayoutAction(rawValue: $0.trimmingCharacters(in: .whitespaces)) })
    }

    /// The storage value for a hidden set: sorted so equal sets always
    /// serialize identically.
    static func hiddenActionsStorageValue(_ actions: Set<WindowLayoutAction>) -> String {
        actions.map(\.rawValue).sorted().joined(separator: ",")
    }
}

/// The configurable spacing around snapped windows (issue #1068).
enum WindowLayoutGaps {
    static let presets: [Int] = [0, 8, 16, 32, 64, 128]

    static var windowGap: CGFloat {
        CGFloat(UserDefaults.standard.integer(forKey: DefaultsKey.windowLayoutWindowGap))
    }

    static var screenGap: CGFloat {
        CGFloat(UserDefaults.standard.integer(forKey: DefaultsKey.windowLayoutScreenGap))
    }
}

enum WindowLayoutMargin {
    static let defaultPercent = 5.0
    static let percentRange = 0.0...25.0

    static var percent: Double {
        sanitizedPercent(UserDefaults.standard.object(forKey: DefaultsKey.windowLayoutMarginPercent) as? Double
            ?? defaultPercent)
    }

    static func sanitizedPercent(_ value: Double) -> Double {
        guard value.isFinite else { return defaultPercent }
        return min(max(value, percentRange.lowerBound), percentRange.upperBound)
    }
}

/// Whether a repeated Left or Right cycles the window through half, two thirds
/// and one third of the same display instead of
/// pushing it onto the display beside it.
enum WindowLayoutSideRepeat {
    static var cyclesThirds: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.windowLayoutSideRepeatCyclesThirds)
    }
}

enum WindowLayoutGeometry {
    enum DisplayDirection {
        case left, right, up, down
    }

    /// Points the settle path allows a window to miss its target by.
    static let frameTolerance: CGFloat = 8

    static func effectiveAction(for action: WindowLayoutAction,
                                current _: CGRect,
                                visibleFrame _: CGRect,
                                previousAction: WindowLayoutAction? = nil,
                                sideRepeatCyclesThirds: Bool = false) -> WindowLayoutAction {
        if action == .topHalf, previousAction == .topHalf {
            return .maximize
        }
        if sideRepeatCyclesThirds, let next = sideCycleAction(for: action, previousAction: previousAction) {
            return next
        }
        return action
    }

    /// The window size cycle for a repeated side action: half, then two
    /// thirds, then one third, then back to the half.
    static func sideCycleAction(for action: WindowLayoutAction,
                                previousAction: WindowLayoutAction?) -> WindowLayoutAction? {
        let cycle: [WindowLayoutAction]
        switch action {
        case .leftHalf: cycle = [.leftHalf, .leftTwoThirds, .leftThird]
        case .rightHalf: cycle = [.rightHalf, .rightTwoThirds, .rightThird]
        default: return nil
        }
        guard let previousAction, let index = cycle.firstIndex(of: previousAction) else { return nil }
        return cycle[(index + 1) % cycle.count]
    }

    /// The key a placement records for the size cycle: only a left or right
    /// half pressed while the cycle is on.
    static func sideCyclePress(for action: WindowLayoutAction,
                               cyclesThirds: Bool) -> WindowLayoutAction? {
        guard cyclesThirds, action == .leftHalf || action == .rightHalf else { return nil }
        return action
    }

    /// Whether the previous placement was asked for with the same side key,
    /// the only case in which repeating that key carries on the cycle.
    static func sideCycleResumes(pressing action: WindowLayoutAction,
                                 settled: WindowLayoutSettledFrame?) -> Bool {
        guard let pressed = settled?.pressedAction else { return false }
        return pressed == action
    }

    /// Whether the size cycle may advance: only from a window still sitting
    /// where the previous step left it, either the frame it was read back at
    /// (an app's minimum size included, so a clamped half still cycles) or the
    /// frame it asked for (an app that commits its resize late is read back at
    /// the old frame). A window widened or dragged by hand matches neither.
    static func sideCycleContinues(current: WindowLayoutFrame,
                                   settled: WindowLayoutSettledFrame?,
                                   tolerance: CGFloat) -> Bool {
        guard let settled else { return false }
        return current.isClose(to: settled.actual, tolerance: tolerance)
            || current.isClose(to: settled.requested, tolerance: tolerance)
    }

    /// Whether a frame read back after the placement was accepted is the app
    /// committing that placement late rather than a change by hand: every
    /// edge sits at least as close to the requested frame as the earlier read
    /// did, within tolerance.
    static func settledFrameRefreshAccepts(actual: WindowLayoutFrame,
                                           settled: WindowLayoutSettledFrame,
                                           tolerance: CGFloat) -> Bool {
        if actual.isClose(to: settled.requested, tolerance: tolerance) { return true }
        func approaches(_ read: CGFloat, _ earlier: CGFloat, _ requested: CGFloat) -> Bool {
            abs(read - requested) <= abs(earlier - requested) + tolerance
        }
        let requested = settled.requested
        let earlier = settled.actual
        return approaches(actual.origin.x, earlier.origin.x, requested.origin.x)
            && approaches(actual.origin.y, earlier.origin.y, requested.origin.y)
            && approaches(actual.size.width, earlier.size.width, requested.size.width)
            && approaches(actual.size.height, earlier.size.height, requested.size.height)
    }

    /// Where a repeated half action goes: asking for the same half again keeps
    /// pushing that way, so the window leaves through that edge and lands
    /// against the opposite one on the neighbouring display.
    static func displayCrossing(
        for action: WindowLayoutAction,
        previousAction: WindowLayoutAction?,
        sideRepeatCyclesThirds: Bool = false
    ) -> (action: WindowLayoutAction, direction: DisplayDirection)? {
        guard action == previousAction else { return nil }
        if sideRepeatCyclesThirds, action == .leftHalf || action == .rightHalf { return nil }
        switch action {
        case .leftHalf: return (.rightHalf, .left)
        case .rightHalf: return (.leftHalf, .right)
        case .topHalf: return (.bottomHalf, .up)
        case .bottomHalf: return (.topHalf, .down)
        default: return nil
        }
    }

    /// The display in one physical direction must lie beyond the current
    /// display edge.
    static func neighbourIndex(currentIndex: Int,
                               frames: [CGRect],
                               direction: DisplayDirection) -> Int? {
        guard frames.indices.contains(currentIndex) else { return nil }
        let current = frames[currentIndex]
        return frames.indices
            .filter {
                switch direction {
                case .left: frames[$0].maxX <= current.minX
                case .right: frames[$0].minX >= current.maxX
                case .up: frames[$0].minY >= current.maxY
                case .down: frames[$0].maxY <= current.minY
                }
            }
            .min { lhs, rhs in
                let lhsFrame = frames[lhs]
                let rhsFrame = frames[rhs]
                let lhsPosition: CGFloat
                let rhsPosition: CGFloat
                let lhsCenterDistance: CGFloat
                let rhsCenterDistance: CGFloat
                switch direction {
                case .left:
                    lhsPosition = lhsFrame.maxX
                    rhsPosition = rhsFrame.maxX
                    lhsCenterDistance = abs(lhsFrame.midY - current.midY)
                    rhsCenterDistance = abs(rhsFrame.midY - current.midY)
                case .right:
                    lhsPosition = lhsFrame.minX
                    rhsPosition = rhsFrame.minX
                    lhsCenterDistance = abs(lhsFrame.midY - current.midY)
                    rhsCenterDistance = abs(rhsFrame.midY - current.midY)
                case .up:
                    lhsPosition = lhsFrame.minY
                    rhsPosition = rhsFrame.minY
                    lhsCenterDistance = abs(lhsFrame.midX - current.midX)
                    rhsCenterDistance = abs(rhsFrame.midX - current.midX)
                case .down:
                    // minY is the far edge when moving down.
                    lhsPosition = lhsFrame.maxY
                    rhsPosition = rhsFrame.maxY
                    lhsCenterDistance = abs(lhsFrame.midX - current.midX)
                    rhsCenterDistance = abs(rhsFrame.midX - current.midX)
                }
                if lhsPosition != rhsPosition {
                    return switch direction {
                    case .right, .up: lhsPosition < rhsPosition
                    case .left, .down: lhsPosition > rhsPosition
                    }
                }
                if lhsCenterDistance != rhsCenterDistance {
                    return lhsCenterDistance < rhsCenterDistance
                }
                return lhs < rhs
            }
    }

    static func rect(for action: WindowLayoutAction,
                     current: CGRect,
                     visibleFrame: CGRect,
                     windowGap: CGFloat = 0,
                     screenGap: CGFloat = 0,
                     marginPercent: Double = WindowLayoutMargin.defaultPercent) -> CGRect {
        // Only placements that tile against the screen edge take the screen
        // gap.
        let frame: CGRect
        switch action {
        case .marginMaximize, .center, .restore, .previousDisplay, .nextDisplay, .fullScreen:
            frame = visibleFrame
        default:
            frame = screenGapFrame(visibleFrame, screenGap: screenGap)
        }
        let rect = ungappedRect(for: action, current: current, visibleFrame: frame,
                               marginPercent: marginPercent)
        return windowGapped(rect, for: action, in: frame, windowGap: windowGap)
    }

    /// The visible frame pulled in by the screen gap on every side.
    static func screenGapFrame(_ visibleFrame: CGRect, screenGap: CGFloat) -> CGRect {
        guard screenGap > 0 else { return visibleFrame }
        let dx = min(screenGap, max(0, (visibleFrame.width - 80) / 2))
        let dy = min(screenGap, max(0, (visibleFrame.height - 80) / 2))
        return visibleFrame.insetBy(dx: dx, dy: dy)
    }

    /// Shaves half the window gap off every edge a placement shares with a
    /// neighbouring one, so two adjacent windows end up exactly `windowGap`
    /// apart — the gap is the total distance, not applied by both sides.
    private static func windowGapped(_ rect: CGRect,
                                     for action: WindowLayoutAction,
                                     in frame: CGRect,
                                     windowGap: CGFloat) -> CGRect {
        guard windowGap > 0 else { return rect }
        switch action {
        case .maximize, .marginMaximize, .fullScreen, .center, .restore,
                .previousDisplay, .nextDisplay:
            return rect
        default:
            break
        }
        let half = windowGap / 2
        var result = rect
        if result.minX - frame.minX > 1 {
            result.origin.x += half
            result.size.width -= half
        }
        if frame.maxX - result.maxX > 1 {
            result.size.width -= half
        }
        if result.minY - frame.minY > 1 {
            result.origin.y += half
            result.size.height -= half
        }
        if frame.maxY - result.maxY > 1 {
            result.size.height -= half
        }
        result.size.width = max(1, result.size.width)
        result.size.height = max(1, result.size.height)
        return result.integral
    }

    private static func ungappedRect(for action: WindowLayoutAction,
                                     current: CGRect,
                                     visibleFrame: CGRect,
                                     marginPercent: Double) -> CGRect {
        let halfWidth = visibleFrame.width / 2
        let halfHeight = visibleFrame.height / 2
        let thirdWidth = visibleFrame.width / 3
        let twoThirdsWidth = thirdWidth * 2
        let thirdHeight = visibleFrame.height / 3
        let twoThirdsHeight = thirdHeight * 2
        let quarterHeight = visibleFrame.height / 4
        let quarterWidth = visibleFrame.width / 4
        switch action {
        case .leftHalf:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: halfWidth, height: visibleFrame.height).integral
        case .rightHalf:
            return CGRect(x: visibleFrame.midX, y: visibleFrame.minY,
                          width: halfWidth, height: visibleFrame.height).integral
        case .topHalf:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.midY,
                          width: visibleFrame.width, height: halfHeight).integral
        case .bottomHalf:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: visibleFrame.width, height: halfHeight).integral
        case .centerHalf:
            return CGRect(x: visibleFrame.midX - halfWidth / 2, y: visibleFrame.minY,
                          width: halfWidth, height: visibleFrame.height).integral
        case .leftThird:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: thirdWidth, height: visibleFrame.height).integral
        case .centerThird:
            return CGRect(x: visibleFrame.minX + thirdWidth, y: visibleFrame.minY,
                          width: thirdWidth, height: visibleFrame.height).integral
        case .rightThird:
            return CGRect(x: visibleFrame.maxX - thirdWidth, y: visibleFrame.minY,
                          width: thirdWidth, height: visibleFrame.height).integral
        case .leftTwoThirds:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: twoThirdsWidth, height: visibleFrame.height).integral
        case .rightTwoThirds:
            return CGRect(x: visibleFrame.maxX - twoThirdsWidth, y: visibleFrame.minY,
                          width: twoThirdsWidth, height: visibleFrame.height).integral
        case .centerTwoThirds:
            return CGRect(x: visibleFrame.midX - twoThirdsWidth / 2, y: visibleFrame.minY,
                          width: twoThirdsWidth, height: visibleFrame.height).integral
        case .topThird:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.maxY - thirdHeight,
                          width: visibleFrame.width, height: thirdHeight).integral
        case .middleThird:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY + thirdHeight,
                          width: visibleFrame.width, height: thirdHeight).integral
        case .bottomThird:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: visibleFrame.width, height: thirdHeight).integral
        case .topTwoThirds:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.maxY - twoThirdsHeight,
                          width: visibleFrame.width, height: twoThirdsHeight).integral
        case .bottomTwoThirds:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: visibleFrame.width, height: twoThirdsHeight).integral
        case .topQuarter:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.maxY - quarterHeight,
                          width: visibleFrame.width, height: quarterHeight).integral
        case .upperMiddleQuarter:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY + quarterHeight * 2,
                          width: visibleFrame.width, height: quarterHeight).integral
        case .lowerMiddleQuarter:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY + quarterHeight,
                          width: visibleFrame.width, height: quarterHeight).integral
        case .bottomQuarter:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: visibleFrame.width, height: quarterHeight).integral
        case .leftQuarter:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: quarterWidth, height: visibleFrame.height).integral
        case .leftMiddleQuarter:
            return CGRect(x: visibleFrame.minX + quarterWidth, y: visibleFrame.minY,
                          width: quarterWidth, height: visibleFrame.height).integral
        case .rightMiddleQuarter:
            return CGRect(x: visibleFrame.minX + quarterWidth * 2, y: visibleFrame.minY,
                          width: quarterWidth, height: visibleFrame.height).integral
        case .rightQuarter:
            return CGRect(x: visibleFrame.maxX - quarterWidth, y: visibleFrame.minY,
                          width: quarterWidth, height: visibleFrame.height).integral
        case .topLeftSixth:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.midY,
                          width: thirdWidth, height: halfHeight).integral
        case .topCenterSixth:
            return CGRect(x: visibleFrame.minX + thirdWidth, y: visibleFrame.midY,
                          width: thirdWidth, height: halfHeight).integral
        case .topRightSixth:
            return CGRect(x: visibleFrame.maxX - thirdWidth, y: visibleFrame.midY,
                          width: thirdWidth, height: halfHeight).integral
        case .bottomLeftSixth:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: thirdWidth, height: halfHeight).integral
        case .bottomCenterSixth:
            return CGRect(x: visibleFrame.minX + thirdWidth, y: visibleFrame.minY,
                          width: thirdWidth, height: halfHeight).integral
        case .bottomRightSixth:
            return CGRect(x: visibleFrame.maxX - thirdWidth, y: visibleFrame.minY,
                          width: thirdWidth, height: halfHeight).integral
        case .topLeft:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.midY,
                          width: halfWidth, height: halfHeight).integral
        case .topRight:
            return CGRect(x: visibleFrame.midX, y: visibleFrame.midY,
                          width: halfWidth, height: halfHeight).integral
        case .bottomLeft:
            return CGRect(x: visibleFrame.minX, y: visibleFrame.minY,
                          width: halfWidth, height: halfHeight).integral
        case .bottomRight:
            return CGRect(x: visibleFrame.midX, y: visibleFrame.minY,
                          width: halfWidth, height: halfHeight).integral
        case .maximize:
            return visibleFrame.integral
        case .marginMaximize:
            let fraction = CGFloat(WindowLayoutMargin.sanitizedPercent(marginPercent) / 100)
            return visibleFrame.insetBy(dx: visibleFrame.width * fraction,
                                        dy: visibleFrame.height * fraction).integral
        case .center:
            let width = min(current.width, visibleFrame.width)
            let height = min(current.height, visibleFrame.height)
            return CGRect(x: visibleFrame.midX - width / 2,
                          y: visibleFrame.midY - height / 2,
                          width: width,
                          height: height).integral
        case .previousDisplay, .nextDisplay:
            return current.integral
        case .restore:
            return current.integral
        case .fullScreen:
            // Handled by the system, not by a frame.
            return current.integral
        }
    }

    static func anchoredRect(for action: WindowLayoutAction,
                             targetRect: CGRect,
                             actualSize: CGSize,
                             visibleFrame: CGRect) -> CGRect {
        guard action != .maximize, action != .restore,
              action != .previousDisplay, action != .nextDisplay,
              action != .fullScreen else { return targetRect.integral }

        let size = CGSize(width: max(1, actualSize.width),
                          height: max(1, actualSize.height))
        var origin = targetRect.origin

        switch action {
        case .leftHalf:
            origin.x = targetRect.minX
            origin.y = targetRect.minY
        case .rightHalf:
            origin.x = targetRect.maxX - size.width
            origin.y = targetRect.minY
        case .topHalf, .topThird, .topTwoThirds, .topQuarter, .upperMiddleQuarter:
            origin.x = targetRect.minX
            origin.y = targetRect.maxY - size.height
        case .bottomHalf, .bottomThird, .bottomTwoThirds, .bottomQuarter, .lowerMiddleQuarter:
            origin.x = targetRect.minX
            origin.y = targetRect.minY
        case .leftThird, .leftTwoThirds, .leftQuarter, .leftMiddleQuarter:
            origin.x = targetRect.minX
            origin.y = targetRect.minY
        case .centerThird, .centerHalf, .centerTwoThirds:
            origin.x = targetRect.midX - size.width / 2
            origin.y = targetRect.minY
        case .middleThird:
            origin.x = targetRect.minX
            origin.y = targetRect.midY - size.height / 2
        case .rightThird, .rightTwoThirds, .rightMiddleQuarter, .rightQuarter:
            origin.x = targetRect.maxX - size.width
            origin.y = targetRect.minY
        case .topLeftSixth:
            origin.x = targetRect.minX
            origin.y = targetRect.maxY - size.height
        case .topCenterSixth:
            origin.x = targetRect.midX - size.width / 2
            origin.y = targetRect.maxY - size.height
        case .topRightSixth:
            origin.x = targetRect.maxX - size.width
            origin.y = targetRect.maxY - size.height
        case .bottomLeftSixth:
            origin.x = targetRect.minX
            origin.y = targetRect.minY
        case .bottomCenterSixth:
            origin.x = targetRect.midX - size.width / 2
            origin.y = targetRect.minY
        case .bottomRightSixth:
            origin.x = targetRect.maxX - size.width
            origin.y = targetRect.minY
        case .topLeft:
            origin.x = targetRect.minX
            origin.y = targetRect.maxY - size.height
        case .topRight:
            origin.x = targetRect.maxX - size.width
            origin.y = targetRect.maxY - size.height
        case .bottomLeft:
            origin.x = targetRect.minX
            origin.y = targetRect.minY
        case .bottomRight:
            origin.x = targetRect.maxX - size.width
            origin.y = targetRect.minY
        case .marginMaximize, .center:
            origin.x = targetRect.midX - size.width / 2
            origin.y = targetRect.midY - size.height / 2
        case .maximize, .previousDisplay, .nextDisplay, .restore, .fullScreen:
            break
        }

        if size.width <= visibleFrame.width {
            origin.x = min(max(origin.x, visibleFrame.minX), visibleFrame.maxX - size.width)
        } else {
            origin.x = visibleFrame.minX
        }
        if size.height <= visibleFrame.height {
            origin.y = min(max(origin.y, visibleFrame.minY), visibleFrame.maxY - size.height)
        } else {
            origin.y = visibleFrame.minY
        }
        return CGRect(origin: origin, size: size).integral
    }

    static func accepts(actualRect: CGRect,
                        targetRect: CGRect,
                        action: WindowLayoutAction,
                        anchorTolerance: CGFloat) -> Bool {
        guard actualRect.width > 80, actualRect.height > 80 else { return false }
        let intersection = actualRect.intersection(targetRect)
        let overlap = area(intersection) / max(1, area(targetRect))
        let fullWidth = actualRect.width >= targetRect.width * 0.82
            || (abs(actualRect.minX - targetRect.minX) <= anchorTolerance
                && abs(actualRect.maxX - targetRect.maxX) <= anchorTolerance)
        let fullHeight = actualRect.height >= targetRect.height * 0.82
            || (abs(actualRect.minY - targetRect.minY) <= anchorTolerance
                && abs(actualRect.maxY - targetRect.maxY) <= anchorTolerance)

        switch action {
        case .leftHalf:
            return abs(actualRect.minX - targetRect.minX) <= anchorTolerance
                && fullHeight
                && overlap > 0.45
        case .rightHalf:
            return abs(actualRect.maxX - targetRect.maxX) <= anchorTolerance
                && fullHeight
                && overlap > 0.45
        case .topHalf, .topThird, .topTwoThirds, .topQuarter, .upperMiddleQuarter:
            return abs(actualRect.maxY - targetRect.maxY) <= anchorTolerance
                && fullWidth
                && overlap > 0.45
        case .bottomHalf, .bottomThird, .bottomTwoThirds, .bottomQuarter, .lowerMiddleQuarter:
            return abs(actualRect.minY - targetRect.minY) <= anchorTolerance
                && fullWidth
                && overlap > 0.45
        case .leftThird, .leftTwoThirds, .leftQuarter, .leftMiddleQuarter:
            return abs(actualRect.minX - targetRect.minX) <= anchorTolerance
                && fullHeight
                && overlap > 0.45
        case .centerThird, .centerHalf, .centerTwoThirds:
            return abs(actualRect.midX - targetRect.midX) <= anchorTolerance
                && fullHeight
                && overlap > 0.45
        case .middleThird:
            return abs(actualRect.midY - targetRect.midY) <= anchorTolerance
                && fullWidth
                && overlap > 0.45
        case .rightThird, .rightTwoThirds, .rightMiddleQuarter, .rightQuarter:
            return abs(actualRect.maxX - targetRect.maxX) <= anchorTolerance
                && fullHeight
                && overlap > 0.45
        case .topLeftSixth:
            return abs(actualRect.minX - targetRect.minX) <= anchorTolerance
                && abs(actualRect.maxY - targetRect.maxY) <= anchorTolerance
                && overlap > 0.35
        case .topCenterSixth:
            return abs(actualRect.midX - targetRect.midX) <= anchorTolerance
                && abs(actualRect.maxY - targetRect.maxY) <= anchorTolerance
                && overlap > 0.35
        case .topRightSixth:
            return abs(actualRect.maxX - targetRect.maxX) <= anchorTolerance
                && abs(actualRect.maxY - targetRect.maxY) <= anchorTolerance
                && overlap > 0.35
        case .bottomLeftSixth:
            return abs(actualRect.minX - targetRect.minX) <= anchorTolerance
                && abs(actualRect.minY - targetRect.minY) <= anchorTolerance
                && overlap > 0.35
        case .bottomCenterSixth:
            return abs(actualRect.midX - targetRect.midX) <= anchorTolerance
                && abs(actualRect.minY - targetRect.minY) <= anchorTolerance
                && overlap > 0.35
        case .bottomRightSixth:
            return abs(actualRect.maxX - targetRect.maxX) <= anchorTolerance
                && abs(actualRect.minY - targetRect.minY) <= anchorTolerance
                && overlap > 0.35
        case .topLeft:
            return abs(actualRect.minX - targetRect.minX) <= anchorTolerance
                && abs(actualRect.maxY - targetRect.maxY) <= anchorTolerance
                && overlap > 0.35
        case .topRight:
            return abs(actualRect.maxX - targetRect.maxX) <= anchorTolerance
                && abs(actualRect.maxY - targetRect.maxY) <= anchorTolerance
                && overlap > 0.35
        case .bottomLeft:
            return abs(actualRect.minX - targetRect.minX) <= anchorTolerance
                && abs(actualRect.minY - targetRect.minY) <= anchorTolerance
                && overlap > 0.35
        case .bottomRight:
            return abs(actualRect.maxX - targetRect.maxX) <= anchorTolerance
                && abs(actualRect.minY - targetRect.minY) <= anchorTolerance
                && overlap > 0.35
        case .maximize:
            return overlap > 0.90
        case .marginMaximize:
            return abs(actualRect.midX - targetRect.midX) <= anchorTolerance
                && abs(actualRect.midY - targetRect.midY) <= anchorTolerance
                && overlap > 0.82
        case .center:
            return abs(actualRect.midX - targetRect.midX) <= anchorTolerance
                && abs(actualRect.midY - targetRect.midY) <= anchorTolerance
        case .previousDisplay, .nextDisplay:
            return overlap > 0.72
        case .restore:
            return false
        case .fullScreen:
            return false
        }
    }

    static func rectForDisplay(current: CGRect,
                               sourceVisibleFrame: CGRect,
                               destinationVisibleFrame: CGRect) -> CGRect {
        guard sourceVisibleFrame.width > 0,
              sourceVisibleFrame.height > 0,
              destinationVisibleFrame.width > 0,
              destinationVisibleFrame.height > 0
        else { return current.integral }

        // Scaling by each screen's size stretches a laptop window across an
        // ultrawide and squashes it onto a portrait panel.
        let covered = current.intersection(sourceVisibleFrame)
        if !covered.isEmpty,
           covered.width >= sourceVisibleFrame.width - frameTolerance,
           covered.height >= sourceVisibleFrame.height - frameTolerance {
            return destinationVisibleFrame.integral
        }

        let width = min(destinationVisibleFrame.width, max(1, current.width))
        let height = min(destinationVisibleFrame.height, max(1, current.height))
        let x = unscaledOrigin(sourceMin: sourceVisibleFrame.minX,
                               sourceMax: sourceVisibleFrame.maxX,
                               currentMin: current.minX,
                               currentMax: current.maxX,
                               destinationMin: destinationVisibleFrame.minX,
                               destinationMax: destinationVisibleFrame.maxX,
                               size: width,
                               preferMax: false)
        let y = unscaledOrigin(sourceMin: sourceVisibleFrame.minY,
                               sourceMax: sourceVisibleFrame.maxY,
                               currentMin: current.minY,
                               currentMax: current.maxY,
                               destinationMin: destinationVisibleFrame.minY,
                               destinationMax: destinationVisibleFrame.maxY,
                               size: height,
                               preferMax: true)
        let clampedX = min(max(x, destinationVisibleFrame.minX),
                           destinationVisibleFrame.maxX - width)
        let clampedY = min(max(y, destinationVisibleFrame.minY),
                           destinationVisibleFrame.maxY - height)
        return CGRect(x: clampedX, y: clampedY, width: width, height: height).integral
    }

    /// Keeps the inset from the leading edge of an axis, unless the window is
    /// already flush with the trailing one.
    private static func unscaledOrigin(sourceMin: CGFloat,
                                       sourceMax: CGFloat,
                                       currentMin: CGFloat,
                                       currentMax: CGFloat,
                                       destinationMin: CGFloat,
                                       destinationMax: CGFloat,
                                       size: CGFloat,
                                       preferMax: Bool) -> CGFloat {
        let minInset = currentMin - sourceMin
        let maxInset = sourceMax - currentMax
        let sourceSlack = (sourceMax - sourceMin) - (currentMax - currentMin)
        // Near-zero leftover space makes flush-edge detection a coin flip:
        // a 1pt jitter picks left vs right and becomes a thousand-point
        // jump on an ultrawide.
        if sourceSlack <= frameTolerance {
            if preferMax {
                return destinationMax - maxInset - size
            }
            return destinationMin + minInset
        }
        if preferMax {
            if minInset <= frameTolerance, minInset < maxInset {
                return destinationMin + minInset
            }
            return destinationMax - maxInset - size
        }
        if maxInset <= frameTolerance, maxInset < minInset {
            return destinationMax - maxInset - size
        }
        return destinationMin + minInset
    }

    static func adjacentDisplayIndex(currentIndex: Int,
                                     frames: [CGRect],
                                     movingForward: Bool) -> Int? {
        guard frames.count > 1, frames.indices.contains(currentIndex) else { return nil }
        let ordered = frames.indices.sorted { lhsIndex, rhsIndex in
            let lhs = frames[lhsIndex]
            let rhs = frames[rhsIndex]
            if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
            if lhs.minY != rhs.minY { return lhs.minY < rhs.minY }
            if lhs.width != rhs.width { return lhs.width < rhs.width }
            if lhs.height != rhs.height { return lhs.height < rhs.height }
            return lhsIndex < rhsIndex
        }
        guard let position = ordered.firstIndex(of: currentIndex) else { return nil }
        let destination = (position + (movingForward ? 1 : ordered.count - 1)) % ordered.count
        return ordered[destination]
    }

    /// Prefer the display that contains the most window area.
    static func bestDisplayIndex(for window: CGRect, frames: [CGRect]) -> Int? {
        func distanceSquared(to frame: CGRect) -> CGFloat {
            let dx = window.midX - min(max(window.midX, frame.minX), frame.maxX)
            let dy = window.midY - min(max(window.midY, frame.minY), frame.maxY)
            return dx * dx + dy * dy
        }
        return frames.indices.min { lhs, rhs in
            let lhsArea = area(window.intersection(frames[lhs]))
            let rhsArea = area(window.intersection(frames[rhs]))
            if lhsArea != rhsArea { return lhsArea > rhsArea }
            return distanceSquared(to: frames[lhs]) < distanceSquared(to: frames[rhs])
        }
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        guard !rect.isNull, !rect.isEmpty else { return 0 }
        return rect.width * rect.height
    }

}

struct WindowLayoutFrame: Equatable {
    var origin: CGPoint
    var size: CGSize

    func isClose(to other: WindowLayoutFrame, tolerance: CGFloat) -> Bool {
        abs(origin.x - other.origin.x) <= tolerance
            && abs(origin.y - other.origin.y) <= tolerance
            && abs(size.width - other.size.width) <= tolerance
            && abs(size.height - other.size.height) <= tolerance
    }
}

/// What a placement left behind: the frame it asked for, the one the
/// window was read back at once the placement was accepted, and the side
/// key that was pressed for it, so the size cycle follows the last key rather
/// than the last placement.
struct WindowLayoutSettledFrame: Equatable {
    var requested: WindowLayoutFrame
    var actual: WindowLayoutFrame
    var pressedAction: WindowLayoutAction? = nil
}

struct WindowLayoutWindowKey: Hashable, Codable {
    let processID: pid_t
    let processLaunchTime: TimeInterval
    let windowID: CGWindowID
}

/// Recent placements for each window.
struct WindowLayoutHistory {
    static let perWindowLimit = 20

    private var framesByWindow: [WindowLayoutWindowKey: [WindowLayoutFrame]] = [:]

    mutating func record(_ frame: WindowLayoutFrame, for window: WindowLayoutWindowKey) {
        var frames = framesByWindow[window] ?? []
        frames.append(frame)
        if frames.count > Self.perWindowLimit {
            frames.removeFirst(frames.count - Self.perWindowLimit)
        }
        framesByWindow[window] = frames
    }

    mutating func popPrevious(for window: WindowLayoutWindowKey,
                              current: WindowLayoutFrame) -> WindowLayoutFrame? {
        guard var frames = framesByWindow[window] else { return nil }
        defer {
            if frames.isEmpty {
                framesByWindow.removeValue(forKey: window)
            } else {
                framesByWindow[window] = frames
            }
        }
        while let previous = frames.popLast() {
            if !previous.isClose(to: current, tolerance: 1) {
                return previous
            }
        }
        return nil
    }

    mutating func discardLatest(for window: WindowLayoutWindowKey) {
        guard var frames = framesByWindow[window] else { return }
        frames.removeLast()
        if frames.isEmpty {
            framesByWindow.removeValue(forKey: window)
        } else {
            framesByWindow[window] = frames
        }
    }

    mutating func removeStaleWindows(keeping activeWindows: Set<WindowLayoutWindowKey>) {
        framesByWindow = framesByWindow.filter { activeWindows.contains($0.key) }
    }
}
