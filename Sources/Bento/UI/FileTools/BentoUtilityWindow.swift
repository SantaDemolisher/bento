// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

final class BentoUtilityWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var onClose: (() -> Void)?

    func show<Content: View>(_ title: String, size: CGSize, minimumSize: CGSize? = nil,
                             onClose: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentMinSize = minimumSize ?? CGSize(width: min(540, size.width), height: min(360, size.height))
        window.contentViewController = NSHostingController(rootView: content())
        window.delegate = self
        window.setContentSize(size)
        window.center()
        self.window = window
        self.onClose = onClose
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        let didClose = onClose
        window = nil
        onClose = nil
        closing.delegate = nil
        closing.contentViewController = nil
        didClose?()
    }
}
