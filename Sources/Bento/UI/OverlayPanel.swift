// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// A panel that floats over other apps' windows, such as the Shelf. Its
/// accessibility subrole is cleared so tiling window managers leave it alone.
class OverlayPanel: NSPanel {
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .unknown }
}

extension NSPanel {
    /// A borderless panel that draws its own shape over other apps, on every
    /// space, and stays until it is told to go.
    convenience init(floating frame: CGRect, level: NSWindow.Level = .statusBar, shadow: Bool = true, clickable: Bool = true,
                     spaces: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]) {
        self.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = shadow
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        if !clickable { ignoresMouseEvents = true }
        self.level = level
        collectionBehavior = spaces
    }

    /// Comes up over the windows in use, `asKey` with the keyboard.
    func fadeIn(_ duration: TimeInterval, asKey: Bool = false, _ curve: CAMediaTimingFunctionName? = nil) {
        alphaValue = 0
        orderFrontRegardless()
        if asKey { makeKey() }
        fade(to: 1, duration, curve)
    }

    func fade(to alpha: CGFloat, _ duration: TimeInterval, _ curve: CAMediaTimingFunctionName? = nil,
              then done: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            if let curve { context.timingFunction = CAMediaTimingFunction(name: curve) }
            animator().alphaValue = alpha
        }, completionHandler: done)
    }
}
