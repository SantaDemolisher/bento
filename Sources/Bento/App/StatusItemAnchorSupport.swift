// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics
import Foundation

/// Pure geometry for anchoring the panel to a status item whose frame may be lying. macOS 27 can
/// strand a status window at the slot it was born in while the icon draws elsewhere, and an
/// auto-hiding bar parks it off screen; the opening click and a pinned anchor win over that frame.
enum StatusItemAnchorSupport {
    /// Slack past the button's half-width before a click counts as drift.
    static let clickDriftSlack: Double = 24

    /// How far to shift the positioning rect so the panel anchors at the click, or nil when they agree.
    static func anchorDriftX(clickX: Double,
                             reportedMidX: Double,
                             buttonWidth: Double) -> Double? {
        let drift = clickX - reportedMidX
        guard abs(drift) > buttonWidth / 2 + clickDriftSlack else { return nil }
        return drift
    }

    /// How far below a screen's top edge a status window still counts as in the menu bar, measured
    /// from the screen's top so a fullscreen bar revealed on hover still counts.
    static let menuBarBand: CGFloat = 48

    /// Breathing room kept between the panel and the edges of the usable area.
    static let panelEdgeMargin: CGFloat = 8

    /// Whether a status item's frame is worth anchoring to: real size, middle in an attached bar band.
    static func isTrustworthyStatusFrame(_ frame: CGRect,
                                         screenFrames: [CGRect] = NSScreen.screens.map(\.frame),
                                         band: CGFloat = menuBarBand) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        return screenFrames.contains { screen in
            guard screen.intersects(frame) else { return false }
            return frame.midY <= screen.maxY && frame.midY >= screen.maxY - band
        }
    }

    /// A newborn status item has a zero-height window for a moment (#1394).
    static func isSettlingStatusFrame(_ frame: CGRect?) -> Bool {
        guard let frame else { return true }
        if frame.width <= 0, frame.height <= 0 { return true }
        return frame.width > 0 && frame.height <= 0
    }

    /// Bound recovery even if the system immediately closes the panel again.
    static let panelReopenCooldown: TimeInterval = 1

    /// currentEvent can outlive its dispatch. Only a fresh click delivered to
    /// this panel permits recovery; keys, other windows and old events do not.
    static func shouldReopenPanel(closedByApp: Bool,
                                  lastFrame: CGRect?,
                                  panelWindowNumber: Int?,
                                  event: NSEvent?,
                                  secondsSinceLastReopen: TimeInterval,
                                  uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard !closedByApp,
              secondsSinceLastReopen > panelReopenCooldown,
              let lastFrame, let panelWindowNumber, panelWindowNumber > 0,
              let event, event.windowNumber == panelWindowNumber,
              event.type == .leftMouseDown || event.type == .leftMouseUp
                || event.type == .rightMouseDown || event.type == .rightMouseUp,
              (0...0.25).contains(uptime - event.timestamp) else { return false }
        return CGRect(origin: .zero, size: lastFrame.size).contains(event.locationInWindow)
    }

    static func isPanelSelfClick(eventWindowNumber: Int, panelWindowNumber: Int?) -> Bool {
        eventWindowNumber > 0 && eventWindowNumber == panelWindowNumber
    }

    /// Whether closing the panel hands activation back to the app that was in front: only after a
    /// plain dismissal, and not if another app or a Bento window has taken focus.
    static func shouldReturnActivation(to sourcePID: pid_t?,
                                       ownPID: pid_t,
                                       frontmostPID: pid_t?,
                                       ownWindowIsKey: Bool,
                                       closeReason: PanelCloseReason?) -> Bool {
        guard closeReason?.dismissesWithoutTakeover == true,
              let sourcePID, sourcePID > 0, sourcePID != ownPID,
              frontmostPID == ownPID else { return false }
        return !ownWindowIsKey
    }

    /// Whether handing activation back would switch desktops: true only when every window of the app is
    /// on a Space that isn't showing (no-Space windows and unknown Spaces don't count).
    static func handbackWouldSwitchDesktop(windowSpaces: [[UInt64]],
                                           visibleSpaces: Set<UInt64>?) -> Bool {
        guard let visibleSpaces else { return false }
        let windows = windowSpaces.filter { !$0.isEmpty }
        return !windows.isEmpty && windows.allSatisfy {
            SpaceHopSupport.isParkedOnHiddenSpace(windowSpaces: $0, visibleSpaces: visibleSpaces)
        }
    }

    /// The app to hand back to after a change while the panel is open: another app replaces it,
    /// Bento itself keeps it, a desktop switch drops it.
    static func panelActivationSource<App>(after change: PanelActivationChange<App>,
                                           current: App?,
                                           isOwnApp: (App) -> Bool) -> App? {
        switch change {
        case .activeSpaceChanged:
            return nil
        case .appActivated(let app):
            return isOwnApp(app) ? current : app
        }
    }

    /// Where an open panel belongs: centered on the anchor with its top held, inside the usable area.
    static func pinnedPanelFrame(size: CGSize,
                                 anchorMidX: CGFloat,
                                 anchorTop: CGFloat,
                                 visibleFrame: CGRect,
                                 margin: CGFloat = panelEdgeMargin) -> CGRect {
        let lowestMidX = visibleFrame.minX + size.width / 2 + margin
        let highestMidX = visibleFrame.maxX - size.width / 2 - margin
        let midX = lowestMidX <= highestMidX
            ? min(max(anchorMidX, lowestMidX), highestMidX)
            : visibleFrame.midX
        // A screen too short to hold the panel keeps it at the top; the panel
        // caps its own height, so the overflow only shows on odd layouts.
        let lowestTop = visibleFrame.minY + size.height + margin
        let top = lowestTop <= visibleFrame.maxY
            ? min(max(anchorTop, lowestTop), visibleFrame.maxY)
            : visibleFrame.maxY
        return CGRect(x: (midX - size.width / 2).rounded(),
                      y: (top - size.height).rounded(),
                      width: size.width,
                      height: size.height)
    }
}

/// Why the menu bar panel closed. Only a plain dismissal hands activation back.
enum PanelCloseReason {
    /// Esc while the panel has focus.
    case escape
    /// A click on the status item (or its metric item) that owns the panel.
    case statusItem
    /// A click the dismissal monitors saw outside the panel.
    case outsideClick
    /// A panel row or button that closes the panel on its way to other work.
    case action

    var dismissesWithoutTakeover: Bool {
        switch self {
        case .escape, .statusItem: return true
        case .outsideClick, .action: return false
        }
    }
}

/// What can happen to the remembered app while the panel stays open.
enum PanelActivationChange<App> {
    case activeSpaceChanged
    case appActivated(App)
}
