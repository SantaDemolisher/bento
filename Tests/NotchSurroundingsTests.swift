// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics

/// Where the closed island sits on a display without a camera, and how it is drawn there.
enum NotchSurroundingsTests {
    private typealias Window = NotchAppFullscreen.WindowInfo
    private static let display = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    private static let bar = window(1, layer: 24, CGRect(x: 0, y: 0, width: 2560, height: 30))

    private static func window(_ pid: pid_t, layer: Int = 0, alpha: Double = 1, _ bounds: CGRect) -> Window {
        Window(number: CGWindowID(pid), ownerPID: pid, layer: layer, alpha: alpha, bounds: bounds)
    }

    private static func read(_ windows: [Window], on display: CGRect = display, front: pid_t = 10) -> NotchSurroundings {
        .read(windows: windows, display: display, barHeight: 30, frontmostPID: front, ownPID: 99)
    }

    static func run(_ suite: TestSuite) {
        surroundings(suite)
        looks(suite)
    }

    private static func surroundings(_ suite: TestSuite) {
        let zoomed = window(10, CGRect(x: 0, y: 31, width: 2560, height: 1409))
        suite.expect(read([bar]) == .desktop, "an empty desktop is a desktop")
        suite.expect(read([bar, window(10, CGRect(x: 943, y: 31, width: 757, height: 858))]) == .desktop,
                     "a window under the island that leaves the desktop in view changes nothing")
        suite.expect(read([bar, window(10, CGRect(x: 0, y: 31, width: 2560, height: 400))]) == .desktop,
                     "a short strip across the top does not fill the display")
        suite.expect(read([bar, window(10, CGRect(x: 0, y: 120, width: 2560, height: 1320))]) == .desktop,
                     "a wide window clear of the menu bar does not fill the display")
        suite.expect(read([bar, zoomed]) == .filledBar, "a zoomed window fills the display below its bar")
        suite.expect(read([bar, window(11, CGRect(x: 900, y: 300, width: 600, height: 400)), zoomed], front: 11) == .filledBar,
                     "a small window in front of a zoomed one keeps the display filled")
        suite.expect(read([bar, window(10, alpha: 0, zoomed.bounds)]) == .desktop, "an invisible window fills nothing")
        suite.expect(read([bar, window(10, CGRect(x: 8, y: 38, width: 1268, height: 1394)),
                           window(11, CGRect(x: 1284, y: 38, width: 1268, height: 1394))]) == .filledBar,
                     "windows tiled side by side fill the display through their margins")
        suite.expect(read([bar, window(10, CGRect(x: 0, y: 31, width: 1200, height: 1409)),
                           window(11, CGRect(x: 1360, y: 31, width: 1200, height: 1409))]) == .desktop,
                     "a gap between two windows shows the desktop")
        let full = window(10, display)
        suite.expect(read([full]) == .noBar, "a full-screen Space has no menu bar")
        suite.expect(read([bar, full]) == .filledBar, "the menu bar sliding in brings the island's place back")
        suite.expect(read([window(1, layer: 24, CGRect(x: 0, y: -30, width: 2560, height: 30)), full]) == .noBar,
                     "a menu bar parked above the display is not showing")
        suite.expect(read([window(10, layer: 25, display)]) == .noBar && read([window(10, layer: 25, display)], front: 11) == .desktop,
                     "a game's raised window counts while its app is in front, another app's overlay does not")
        suite.expect(read([window(99, layer: 26, display)], front: 99) == .desktop, "Bento's own overlays fill nothing")
        // The second display sits to the right and lower, as arranged in Settings.
        let second = CGRect(x: 2560, y: 166, width: 1920, height: 1080)
        let secondBar = window(1, layer: 24, CGRect(x: 2560, y: 166, width: 1920, height: 30))
        suite.expect(read([bar, zoomed, secondBar], on: second) == .desktop
                     && read([secondBar, window(10, CGRect(x: 2560, y: 197, width: 1920, height: 1049))], on: second) == .filledBar,
                     "each display is read on its own")
    }

    private static func looks(_ suite: TestSuite) {
        func look(_ surroundings: NotchSurroundings, empty: Bool = true, hovered: Bool = false, floats: Bool = true,
                  dark: Bool = true, contrast: Bool = false) -> NotchRestingLook {
            .resolve(surroundings: surroundings, isEmpty: empty, hovered: hovered, floats: floats,
                     darkBar: dark, increasedContrast: contrast)
        }
        suite.expect([true, false].allSatisfy { empty in [true, false].allSatisfy { hovered in
            look(.desktop, empty: empty, hovered: hovered) == .solid } },
                     "over the desktop the island keeps its black, empty or not")
        suite.expect(look(.filledBar) == .tucked && look(.filledBar, hovered: true) == .highlighted(dark: true),
                     "with nothing to show it tucks into the bar and answers the pointer")
        suite.expect(look(.filledBar, empty: false) == .blended, "an activity takes a shade of a dark bar")
        suite.expect(look(.filledBar, empty: false, dark: false) == .solid
                     && look(.filledBar, empty: false, contrast: true) == .solid
                     && look(.filledBar, empty: false, floats: false) == .solid,
                     "white content keeps black beneath it on a light bar, in a cutout and with Increase Contrast")
        suite.expect(look(.noBar) == .tucked && look(.noBar, hovered: true) == .tucked && look(.noBar, empty: false) == .solid,
                     "over an app's own content only what it shows is drawn")
        for look in [NotchRestingLook.blended, .tucked, .highlighted(dark: true), .solid] {
            let rest = look.fill(grownBy: -5), open = look.fill(grownBy: 40)
            suite.expect(rest == look.fill && open == (0, 1), "an island grown open is black whatever it rested in")
        }
    }
}
