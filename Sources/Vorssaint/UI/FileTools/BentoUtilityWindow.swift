// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

final class BentoUtilityWindow {
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    func show<Content: View>(_ title: String, size: CGSize, onClose: (() -> Void)? = nil,
                             @ViewBuilder content: () -> Content) {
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
        window.contentMinSize = CGSize(width: min(540, size.width), height: min(360, size.height))
        window.contentViewController = NSHostingController(rootView: content())
        window.setContentSize(size)
        window.center()
        self.window = window
        if let onClose {
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                    object: window, queue: .main) { _ in
                onClose()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        let closing = window
        window = nil
        let observer = closeObserver
        closeObserver = nil
        closing?.close()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
