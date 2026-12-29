// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import CoreGraphics

/// What a closed island on a display without a camera sits against. On the
/// desktop it floats over the wallpaper; once windows fill the display it is
/// one more item in a plain menu bar, or lies over an app's own toolbar in
/// full screen, where there is no bar at all.
enum NotchSurroundings: Equatable {
    /// Some of the desktop shows below the menu bar.
    case desktop
    /// Windows fill the display right up to a menu bar that is showing.
    case filledBar
    /// An app fills the display and the menu bar is away.
    case noBar

    /// Tiled windows leave a margin around themselves and between each other.
    static let tilingMargin: CGFloat = 12

    /// Reads one display, in the window list's top-left coordinates. Any
    /// window on screen counts, whichever app is in front, so switching apps
    /// over a filled desktop changes nothing.
    static func read(windows: [NotchAppFullscreen.WindowInfo], display: CGRect,
                     barHeight: CGFloat, frontmostPID: pid_t?, ownPID: pid_t) -> NotchSurroundings {
        guard !display.isEmpty else { return .desktop }
        // The bar is a window of its own, on screen only while it shows.
        let bar = windows.contains {
            $0.layer == menuBarLayer && $0.alpha > 0 && abs($0.bounds.minY - display.minY) <= 1
                && $0.bounds.minX <= display.minX + 1 && $0.bounds.maxX >= display.maxX - 1
                && $0.bounds.height <= 64
        }
        // A game can raise its one window above the normal level.
        let raised = windows.contains {
            $0.layer > 0 && $0.layer != menuBarLayer && $0.alpha > 0 && $0.ownerPID != ownPID
                && $0.ownerPID == frontmostPID && NotchAppFullscreen.covers($0.bounds, display)
        }
        guard raised || fills(windows: windows, display: display, barHeight: barHeight) else { return .desktop }
        return bar ? .filledBar : .noBar
    }

    private static let menuBarLayer = Int(CGWindowLevelForKey(.mainMenuWindow))

    /// Whether normal windows reach the bar across the whole display, one
    /// zoomed window or several tiled side by side, each at least half as
    /// tall as the display.
    private static func fills(windows: [NotchAppFullscreen.WindowInfo], display: CGRect, barHeight: CGFloat) -> Bool {
        let spans = windows.compactMap { window -> CGRect? in
            guard window.layer == 0, window.alpha > 0 else { return nil }
            let part = window.bounds.intersection(display)
            guard !part.isNull, part.minY <= display.minY + barHeight + tilingMargin,
                  part.maxY >= display.midY else { return nil }
            return part
        }.sorted { $0.minX < $1.minX }
        var reached = display.minX
        for span in spans {
            guard span.minX <= reached + tilingMargin else { return false }
            reached = max(reached, span.maxX)
        }
        return reached >= display.maxX - tilingMargin
    }
}

/// How the closed island is drawn against its surroundings.
enum NotchRestingLook: Equatable {
    /// The island's own black.
    case solid
    /// A shade of the menu bar, as the system draws its own pills there.
    case blended
    /// Nothing to show, under the pointer: the bar's highlight for an item.
    case highlighted(dark: Bool)
    /// Nothing to show: out of sight, and still there to click or drop on.
    case tucked

    static func resolve(surroundings: NotchSurroundings, isEmpty: Bool, hovered: Bool, floats: Bool,
                        darkBar: Bool, increasedContrast: Bool) -> NotchRestingLook {
        switch surroundings {
        case .desktop: return .solid
        // Its place belongs to the app there, whose toolbar the pointer is on.
        case .noBar: return isEmpty ? .tucked : .solid
        case .filledBar:
            if isEmpty { return hovered ? .highlighted(dark: darkBar) : .tucked }
            // What it shows is drawn in white, and a cutout stands for a
            // camera, which is black.
            return floats && darkBar && !increasedContrast ? .blended : .solid
        }
    }

    /// The closed island's fill, laid over whatever is behind it.
    var fill: (white: CGFloat, alpha: CGFloat) {
        switch self {
        case .solid: return (0, 1)
        case .blended: return (0, 0.45)
        case .highlighted(let dark): return dark ? (1, 0.14) : (0, 0.1)
        case .tucked: return (0, 0)
        }
    }

    static func opened(grownBy growth: CGFloat) -> CGFloat { min(1, max(0, growth / 24)) }

    /// The fill of an island grown `growth` points past its closed height.
    /// It is black again well before a page shows in it.
    func fill(grownBy growth: CGFloat) -> (white: CGFloat, alpha: CGFloat) {
        let opened = Self.opened(grownBy: growth)
        let rest = fill
        return (rest.white * (1 - opened), rest.alpha + (1 - rest.alpha) * opened)
    }
}
