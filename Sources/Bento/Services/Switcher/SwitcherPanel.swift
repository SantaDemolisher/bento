// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The switcher's window and the screen it opens on.
/// What a session needs from the panel it draws in, so that a test can stand in for it.
protocol SwitcherSurface: AnyObject {
    var isVisible: Bool { get }
    var isUnderPointer: Bool { get }
    func show(_ size: CGSize, on screen: CGRect, hasShadow: Bool)
    func resize(_ size: CGSize, on screen: CGRect, hasShadow: Bool, animated: Bool)
    func hide()
}

final class SwitcherPanel: SwitcherSurface {
    private let panel: NSPanel

    /// Building the SwiftUI tree here keeps the first render, which costs
    /// hundreds of milliseconds, off the first ⌘Tab.
    init(_ switcher: AppSwitcher) {
        panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentViewController = NSHostingController(rootView: SwitcherView().environmentObject(switcher))
        panel.contentViewController?.view.layoutSubtreeIfNeeded()
    }

    /// Whether the panel is up, and whether the pointer is on it.
    var isVisible: Bool { panel.isVisible }
    var isUnderPointer: Bool { panel.frame.contains(DesktopPort.current.pointer()) }

    func show(_ size: CGSize, on screen: CGRect, hasShadow: Bool) {
        panel.hasShadow = hasShadow
        panel.setFrame(Self.frame(size, on: screen), display: true)
        panel.invalidateShadow()
        let animationBehavior = panel.animationBehavior
        panel.animationBehavior = .none
        panel.orderFrontRegardless()
        panel.animationBehavior = animationBehavior
    }

    func resize(_ size: CGSize, on screen: CGRect, hasShadow: Bool, animated: Bool) {
        let frame = Self.frame(size, on: screen)
        panel.hasShadow = hasShadow
        guard panel.frame != frame else { return }
        panel.setFrame(frame, display: true, animate: panel.isVisible && animated)
        panel.invalidateShadow()
    }

    func hide() { panel.orderOut(nil) }

    private static func frame(_ size: CGSize, on screen: CGRect) -> NSRect {
        NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width,
               height: size.height)
    }

    /// The screen a session opens on. `source` is the window that was in front.
    static func screen(for placement: SwitcherScreenPlacement, source: SwitcherItem?) -> NSScreen? {
        switch placement {
        case .pointer: break
        case .menuBar: if let screen = NSScreen.withMenuBar { return screen }
        case .activeWindow:
            let screens = NSScreen.screens
            if let source, let index = SwitcherSupport.displayIndex(
                showingMostOf: source.frame, displayBounds: screens.map { CGDisplayBounds($0.displayID) }) {
                return screens[index]
            }
        }
        return NSScreen.withMouse
    }

    /// Freeze the pointer's display before the asynchronous window walk.
    static var displayScope: SwitcherWindowSelection.DisplayScope? {
        guard SwitcherPreferences.current.currentDisplayOnly else { return nil }
        let displays = DesktopPort.current.displays(), target = NSScreen.withMouse?.displayID
        return .init(bounds: displays.map(\.bounds), targetIndex: displays.firstIndex { $0.id == target } ?? -1)
    }
}
