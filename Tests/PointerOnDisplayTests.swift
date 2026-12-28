// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// The production checks of whether the pointer is on a display run against
/// stand-in screens, so the edges between displays are covered without a
/// second monitor.
enum PointerOnDisplayContract {
    final class Screen {
        static var screens: [Screen] = []
        static var main: Screen?
        let displayID: CGDirectDisplayID
        let frame: NSRect
        var deviceDescription: [NSDeviceDescriptionKey: Any] {
            [NSDeviceDescriptionKey("NSScreenNumber"): NSNumber(value: displayID)]
        }
        init(_ displayID: CGDirectDisplayID, _ frame: NSRect) {
            self.displayID = displayID
            self.frame = frame
        }
    }
    enum Event { static var mouseLocation = NSPoint.zero }

    /// One display's capture overlay deciding whether its guide shows.
    final class Overlay {
        typealias NSEvent = Event
        struct Options { let controlsInNotch: Bool }
        final class Controller {
            var currentPointerLocation: CGPoint?
            var selectionInProgress = false
        }
        final class Panel {
            let screenFrame: CGRect
            init(_ screenFrame: CGRect) { self.screenFrame = screenFrame }
        }
        final class Guide { var isHidden = false }
        let screenCaptureOptions: Options? = nil
        let controller: Controller? = Controller()
        let panel: Panel?
        let guideHost = Guide()
        let isCapturePending = false
        let displayID: CGDirectDisplayID
        init(_ screen: Screen) {
            panel = Panel(screen.frame)
            displayID = screen.displayID
        }
    }

    /// `DockPreviewService` deciding whether the pointer is close enough to
    /// the Dock to be worth an Accessibility hit test.
    final class Dock {
        typealias NSScreen = Screen
        let cachedPreferences: DockPreviewPreferences?
        init(_ orientation: DockPreviewOrientation) {
            cachedPreferences = DockPreviewPreferences(orientation: orientation, autohide: false, tileSize: 64,
                                                       magnification: false, magnifiedTileSize: 128)
        }
    }

    static func run(_ suite: TestSuite) {
        // A display on the right of the primary and one stacked above it.
        // AppKit reports a display's top row at frame.maxY and its bottom row
        // just above frame.minY. The key window, and so `main`, stays on the
        // primary.
        let primary = Screen(1, NSRect(x: 0, y: 0, width: 1440, height: 900))
        let right = Screen(2, NSRect(x: 1440, y: 0, width: 1920, height: 1080))
        let above = Screen(3, NSRect(x: 0, y: 900, width: 1440, height: 900))
        Screen.screens = [primary, right, above]
        Screen.main = primary
        let edges: [(NSPoint, Screen, String)] = [
            (NSPoint(x: 2000, y: 1080), right, "a pointer on the top row of a secondary display"),
            (NSPoint(x: 700, y: 900), primary, "a pointer on the top row of a display with another above it"),
            (NSPoint(x: 700, y: 1800), above, "a pointer on the top row of the upper display"),
            (NSPoint(x: 700, y: 901), above, "a pointer on the bottom row of the upper display"),
            (NSPoint(x: 700, y: 1), primary, "a pointer on the bottom row of a display"),
            (NSPoint(x: 1440, y: 500), right, "a pointer on the first column of a display on the right"),
            (NSPoint(x: 2000, y: 500), right, "a pointer inside a display"),
        ]
        for (pointer, under, place) in edges {
            Event.mouseLocation = pointer
            // The capture guide follows the pointer to its display and no other.
            let overlays = Screen.screens.map(Overlay.init)
            overlays.forEach { $0.refreshGuideVisibility() }
            let shown = overlays.filter { !$0.guideHost.isHidden }.map(\.displayID)
            suite.expect(shown == [under.displayID],
                         "the capture guide shows only on display \(under.displayID) for \(place), found \(shown)")
        }
        // With 64-point icons the Dock's strip is 160 points deep, measured
        // from the edge of the display the pointer is on.
        let dock: [(NSPoint, DockPreviewOrientation, Bool, String)] = [
            (NSPoint(x: 700, y: 900), .bottom, false, "a pointer on the top row of a display with another above it"),
            (NSPoint(x: 2000, y: 1080), .right, false, "a pointer on the top row of a display on the right"),
            (NSPoint(x: 3300, y: 1080), .right, true, "a pointer on the top row of a display on the right, by its right edge"),
            (NSPoint(x: 700, y: 901), .bottom, true, "a pointer on the bottom row of the upper display"),
            (NSPoint(x: 700, y: 1), .bottom, true, "a pointer on the bottom row of a display"),
            (NSPoint(x: 1440, y: 500), .left, true, "a pointer on the first column of a display on the right"),
        ]
        for (pointer, orientation, near, place) in dock {
            let found = Dock(orientation).isNearDock(pointer)
            suite.expect(found == near,
                         "\(place) is \(near ? "inside" : "outside") the strip of a Dock on the \(orientation) edge of that display, found \(found)")
        }
        Screen.screens = []
        Screen.main = nil
        Event.mouseLocation = .zero
    }
}
