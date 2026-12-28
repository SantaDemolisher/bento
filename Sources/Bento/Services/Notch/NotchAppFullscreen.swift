// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// Full screen an app draws on its own, without a macOS full-screen Space.
enum NotchAppFullscreen {
    struct WindowInfo: Equatable {
        let number: CGWindowID
        let ownerPID: pid_t
        let layer: Int
        let alpha: Double
        let bounds: CGRect
    }

    /// Displays an app covers with its own full screen, judged per display.
    static func coveredDisplays(windows: [WindowInfo], frontmostPID: pid_t?, ownPID: pid_t,
                                displays: [CGDirectDisplayID: CGRect], menuBarHidden: Bool,
                                confirmed: Set<CGWindowID>)
        -> (displays: Set<CGDirectDisplayID>, confirmed: Set<CGWindowID>) {
        var covered = Set<CGDirectDisplayID>(), kept = Set<CGWindowID>()
        let frontmostWindow = windows.first(where: {
            $0.layer == 0 && $0.alpha > 0 && $0.ownerPID == frontmostPID
        })?.number
        for (id, frame) in displays {
            let front = windows.first(where: {
                $0.layer == 0 && $0.alpha > 0 && $0.ownerPID != ownPID && !$0.bounds.intersection(frame).isEmpty
            })?.ownerPID
            for window in windows where window.alpha > 0 && window.ownerPID != ownPID
                && covers(window.bounds, frame) {
                if window.layer > 0 {
                    if window.ownerPID == front || window.ownerPID == frontmostPID { covered.insert(id) }
                } else if window.layer == 0,
                          (window.ownerPID == frontmostPID && menuBarHidden)
                            || (confirmed.contains(window.number) && window.number != frontmostWindow) {
                    kept.insert(window.number)
                    if window.ownerPID == front { covered.insert(id) }
                }
            }
        }
        return (covered, kept)
    }

    /// Allows a point of rounding on each edge.
    static func covers(_ window: CGRect, _ display: CGRect) -> Bool {
        guard !display.isEmpty else { return false }
        return window.insetBy(dx: -1, dy: -1).contains(display)
    }

    /// Level 0 windows confirmed as full screen by an earlier read.
    private static var confirmed = Set<CGWindowID>()

    /// Reads the windows on screen, front to back.
    static func coveredDisplays() -> Set<CGDirectDisplayID> {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let windows = onScreenWindows() else { return [] }
        let menuBarHidden = !NSApp.currentSystemPresentationOptions
            .intersection([.autoHideMenuBar, .hideMenuBar]).isEmpty
        let result = coveredDisplays(windows: windows,
                                     frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                     ownPID: ownPID, displays: activeDisplays(), menuBarHidden: menuBarHidden,
                                     confirmed: confirmed)
        confirmed = result.confirmed
        return result.displays
    }

    /// The windows on screen, front to back, or nil when the window server
    /// did not answer.
    static func onScreenWindows(ownerPID: pid_t? = nil) -> [WindowInfo]? {
        guard let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        return entries.compactMap { entry in
            guard let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == nil || ownerPID == pid,
                  let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return nil }
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            return WindowInfo(number: number, ownerPID: pid, layer: layer, alpha: alpha, bounds: rect)
        }
    }

    static func activeDisplays() -> [CGDirectDisplayID: CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [:] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [:] }
        var frames: [CGDirectDisplayID: CGRect] = [:]
        for id in ids.prefix(Int(count)) { frames[id] = CGDisplayBounds(id) }
        return frames
    }
}
