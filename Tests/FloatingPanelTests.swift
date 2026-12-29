// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

enum FloatingPanelTests {
    static func run(_ suite: TestSuite) {
        let screen = NSRect(x: 1000, y: 200, width: 1200, height: 800)
        let size = NSSize(width: 400, height: 300)
        func frame(_ size: NSSize, _ bottom: CGFloat) -> NSRect {
            FloatingPanel.centeredFrame(size: size, bottom: bottom, in: screen)
        }
        suite.expect(frame(size, 500) == NSRect(x: 1400, y: 500, width: 400, height: 300),
                     "a tool opens in the middle of its screen, at the height it asks for")
        suite.expect(frame(size, 0).minY == 216, "never closer than 16 points to the bottom of the screen")
        suite.expect(frame(NSSize(width: 1190, height: 300), 500).minX == 1016,
                     "one too wide for the margins keeps its left side on the screen")

        let panel = FloatingPanel(width: 320, height: 240)
        suite.expect(panel.canBecomeKey && panel.styleMask == [.borderless, .nonactivatingPanel],
                     "it takes the keyboard without bringing Bento forward")
        suite.expect(!panel.hidesOnDeactivate && !panel.isReleasedWhenClosed && panel.level == .floating
                     && panel.collectionBehavior == [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle],
                     "it stays over other apps, full-screen ones too, and out of the window cycle")
        suite.expect(!panel.isOpaque && panel.backgroundColor == .clear && !panel.isMovableByWindowBackground,
                     "it leaves its shape to the view, and stays put unless a tool says otherwise")
        suite.expect(panel.accessibilitySubrole() == .unknown, "tiling window managers leave it alone")
        suite.expect(FloatingPanel(width: 1, height: 1, resizable: true).styleMask.contains(.resizable),
                     "the notes pad can be resized")
        panel.host(Color.clear.frame(width: 210, height: 90))
        suite.expect(panel.fittingSize == NSSize(width: 210, height: 90), "it follows the size of what it shows")
    }
}
