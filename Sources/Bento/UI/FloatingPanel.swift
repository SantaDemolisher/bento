// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The window of a small tool: it draws its own shape, floats over every space
/// and takes the keyboard while the app in front stays active. Borderless
/// panels refuse the keyboard by default.
final class FloatingPanel: OverlayPanel {
    override var canBecomeKey: Bool { true }

    init(width: CGFloat, height: CGFloat, resizable: Bool = false) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                   styleMask: resizable ? [.borderless, .nonactivatingPanel, .resizable]
                                        : [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Bento"
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    /// Shows a view and follows the size it asks for.
    func host(_ view: some View) {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        contentViewController = host
    }

    /// The size the content asks for, once it is laid out.
    var fittingSize: NSSize {
        guard let view = contentViewController?.view else { return frame.size }
        view.layoutSubtreeIfNeeded()
        return view.fittingSize
    }

    /// Centers the panel on the screen with the pointer, `bottom` up from it.
    func center(size: NSSize, bottom: (_ screen: NSRect) -> CGFloat) {
        let screen = NSScreen.pointerVisibleFrame
        setFrame(Self.centeredFrame(size: size, bottom: bottom(screen), in: screen), display: true, animate: false)
    }

    /// Kept 16 points inside the sides and the bottom of the screen.
    static func centeredFrame(size: NSSize, bottom: CGFloat, in screen: NSRect) -> NSRect {
        let x = min(screen.midX - size.width / 2, screen.maxX - size.width - 16)
        return NSRect(x: max(screen.minX + 16, x), y: max(screen.minY + 16, bottom),
                      width: size.width, height: size.height)
    }
}
