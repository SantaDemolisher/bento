// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

final class BentoUtilityWindow {
    private var window: NSWindow?

    func show<Content: View>(_ title: String, size: CGSize, @ViewBuilder content: () -> Content) {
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
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
        window = nil
    }
}
