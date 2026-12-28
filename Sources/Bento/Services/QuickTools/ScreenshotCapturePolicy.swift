// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics

/// Decides which of this process's windows ScreenCaptureKit must exclude.
enum ScreenshotCapturePolicy {
    /// The app's own windows one capture has to keep out before the "Hide
    /// Bento windows" preference narrows what is left.
    static func protectedWindowIDs(workflowWindowIDs: Set<CGWindowID>,
                                   contentWindowIDs: Set<CGWindowID>,
                                   honoursVisibilityPreference: Bool) -> Set<CGWindowID> {
        honoursVisibilityPreference
            ? workflowWindowIDs
            : workflowWindowIDs.union(contentWindowIDs)
    }

    /// `islandWindowIDs` are the Dynamic Island windows that show in captures.
    static func excludedWindowIDs(hideBentoWindows: Bool,
                                  ownWindowIDs: Set<CGWindowID>,
                                  protectedWindowIDs: Set<CGWindowID>,
                                  islandWindowIDs: Set<CGWindowID> = []) -> Set<CGWindowID> {
        let excluded = hideBentoWindows ? ownWindowIDs : ownWindowIDs.intersection(protectedWindowIDs)
        return excluded.subtracting(islandWindowIDs.subtracting(protectedWindowIDs))
    }

    /// The island windows that show in captures, as the island normally looks.
    static func islandCaptureWindowIDs(islandWindowIDs: Set<CGWindowID>,
                                       mainWindowID: CGWindowID?,
                                       showsInCaptures: Bool,
                                       showsCaptureTool: Bool) -> Set<CGWindowID> {
        guard showsInCaptures else { return [] }
        guard showsCaptureTool, let mainWindowID else { return islandWindowIDs }
        return islandWindowIDs.subtracting([mainWindowID])
    }

    static func canPickWindow(_ windowID: CGWindowID,
                              isOwnWindow: Bool,
                              hideBentoWindows: Bool,
                              protectedWindowIDs: Set<CGWindowID>) -> Bool {
        !isOwnWindow
            || (!hideBentoWindows && !protectedWindowIDs.contains(windowID))
    }

    /// One on-screen window as the capture decision needs it.
    struct CaptureWindow: Equatable {
        let id: CGWindowID
        let ownerPID: pid_t
        let frame: CGRect
        /// The window list gives it no title.
        var isUntitled = false
    }

    /// How far past the window it frames a decoration may reach on each side.
    static let decorationMargin: ClosedRange<CGFloat> = 1...32

    /// Windows another process draws around a window, such as a focus border.
    static func decorationWindowIDs(frontToBack windows: [CaptureWindow]) -> Set<CGWindowID> {
        var decorations: Set<CGWindowID> = []
        for (index, window) in windows.enumerated() where window.isUntitled {
            let neighbours = [index - 1, index + 1].filter(windows.indices.contains)
            if neighbours.contains(where: { frames(window, around: windows[$0]) }) {
                decorations.insert(window.id)
            }
        }
        return decorations
    }

    private static func frames(_ decoration: CaptureWindow, around window: CaptureWindow) -> Bool {
        guard decoration.ownerPID != window.ownerPID else { return false }
        let margins = [window.frame.minX - decoration.frame.minX,
                       window.frame.minY - decoration.frame.minY,
                       decoration.frame.maxX - window.frame.maxX,
                       decoration.frame.maxY - window.frame.maxY]
        guard let smallest = margins.min(), let largest = margins.max() else { return false }
        // A point of slack absorbs rounding.
        return decorationMargin.contains(smallest) && decorationMargin.contains(largest)
            && largest - smallest <= 1
    }

    /// The windows a capture of one clicked window has to draw.
    struct AttachedCapturePlan: Equatable {
        /// The clicked window first, then what sits on it, back to front.
        let windowIDs: [CGWindowID]
        let bounds: CGRect
    }

    /// A display crop is safe only when that display contains the whole window
    /// and no other display draws part of it. A shared edge contains no pixels.
    static func displayCoveringWindow<Display>(_ bounds: CGRect, in displays: [Display],
                                               frame: KeyPath<Display, CGRect>) -> Display? {
        guard !bounds.isEmpty else { return nil }
        let hits = displays.filter { !bounds.intersection($0[keyPath: frame]).isEmpty }
        guard hits.count == 1, let display = hits.first,
              display[keyPath: frame].contains(bounds) else { return nil }
        return display
    }

    /// What a sheet, alert or modal dialog stacked on the clicked window adds
    /// to its capture (issue #1098).
    static func attachedCapturePlan(target: CaptureWindow,
                                    frontToBack: [CaptureWindow]) -> AttachedCapturePlan? {
        guard target.frame.width > 0, target.frame.height > 0,
              let position = frontToBack.firstIndex(where: { $0.id == target.id })
        else { return nil }
        let attached = frontToBack[..<position].filter { candidate in
            candidate.ownerPID == target.ownerPID
                && target.frame.contains(candidate.frame)
        }
        guard !attached.isEmpty else { return nil }
        // Back to front, so the clicked window is drawn first and what the app
        // stacked on it lands on top in the order it is shown.
        let ordered = Array(attached.reversed())
        return AttachedCapturePlan(windowIDs: [target.id] + ordered.map(\.id),
                                   bounds: target.frame)
    }

    /// Where one window of an attached plan lands on a canvas drawn at
    /// `scale` pixels per point over the clicked window's `bounds`, in the
    /// canvas's bottom-left coordinates.
    static func compositeRect(for frame: CGRect, in bounds: CGRect, scale: CGFloat) -> CGRect {
        CGRect(x: (frame.minX - bounds.minX) * scale,
               y: (bounds.maxY - frame.maxY) * scale,
               width: frame.width * scale,
               height: frame.height * scale)
    }

    /// Whether a window buffer covers `frame` whole at `scale` pixels per
    /// point in both axes, within a pixel of rounding.
    static func layerCoversFrame(imageWidth: Int, imageHeight: Int, frame: CGRect, scale: CGFloat) -> Bool {
        guard scale > 0, frame.width > 0, frame.height > 0 else { return false }
        return abs(CGFloat(imageWidth) - frame.width * scale) <= 1
            && abs(CGFloat(imageHeight) - frame.height * scale) <= 1
    }

    /// The display scale at which a buffer covers `frame` whole, if any.
    static func layerScale(imageWidth: Int, imageHeight: Int, frame: CGRect,
                           candidates: [CGFloat]) -> CGFloat? {
        candidates.sorted(by: >).first {
            layerCoversFrame(imageWidth: imageWidth, imageHeight: imageHeight, frame: frame, scale: $0)
        }
    }

    /// How the clicked window's layer of a composite is taken, which fixes
    /// the scale every layer, the canvas and the reported capture share.
    enum CompositeTargetCapture: Equatable {
        /// Its window-server buffer already covers its frame at this scale.
        case buffer(scale: CGFloat)
        /// Recapture it through its own filter at this scale.
        case recapture(scale: CGFloat)

        var scale: CGFloat {
            switch self {
            case .buffer(let scale), .recapture(let scale): return scale
            }
        }
    }

    /// The window-server buffer sets the scale when it covers the frame at
    /// some display's scale.
    static func compositeTargetCapture(buffer: (width: Int, height: Int)?, frame: CGRect,
                                       candidates: [CGFloat]) -> CompositeTargetCapture? {
        if let buffer, let scale = layerScale(imageWidth: buffer.width, imageHeight: buffer.height,
                                              frame: frame, candidates: candidates) {
            return .buffer(scale: scale)
        }
        return candidates.max().map { .recapture(scale: $0) }
    }

    /// Narrows a geometric plan to the attached windows Accessibility named.
    static func confirmedAttachment(_ plan: AttachedCapturePlan,
                                    confirmedIDs: Set<CGWindowID>?) -> AttachedCapturePlan? {
        guard let confirmedIDs else { return plan }
        guard let targetID = plan.windowIDs.first else { return nil }
        let attachedIDs = plan.windowIDs.dropFirst().filter(confirmedIDs.contains)
        guard !attachedIDs.isEmpty else { return nil }
        return AttachedCapturePlan(windowIDs: [targetID] + attachedIDs,
                                   bounds: plan.bounds)
    }
}
