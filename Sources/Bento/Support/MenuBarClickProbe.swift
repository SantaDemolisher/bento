// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit

/// Dev-only: what each real click on Bento's menu bar items carried and what
/// it chose, so a script can click every part and check the answer. Read with
/// `swift Tools/LauncherDev.swift <suffix> "panelstate:<path>"`.
enum MenuBarClickProbe {
    private(set) static var clicks: [[String: Any]] = []

    static func record(event: NSEvent?, button: NSStatusBarButton, target: MenuBarClickTarget) {
        let frame = button.accessibilityFrame()
        clicks.append([
            "target": "\(target)",
            "eventType": event.map { "\($0.type.rawValue)" } ?? "none",
            "eventInWindow": event.map { [$0.locationInWindow.x, $0.locationInWindow.y] } ?? [],
            "eventWindowIsButtons": event?.window === button.window,
            "pointer": [NSEvent.mouseLocation.x, NSEvent.mouseLocation.y],
            "itemFrame": [frame.minX, frame.minY, frame.width, frame.height],
            "buttonWindowFrame": button.window.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] } ?? [],
            "bounds": [button.bounds.width, button.bounds.height],
        ])
        if clicks.count > 200 { clicks.removeFirst() }
    }

    /// One clickable part, in screen points with a top-left origin, as events
    /// are posted, and the item it belongs to.
    static func part(_ mark: String, _ rect: CGRect, item: CGRect) -> [String: Any] {
        let top = (NSScreen.screens.first?.frame.maxY ?? 0)
        func flip(_ r: CGRect) -> [CGFloat] { [r.minX, top - r.maxY, r.width, r.height] }
        return ["mark": mark, "frame": flip(rect), "item": flip(item)]
    }

    static func report() -> [String: Any] {
        var state = appDelegate()?.panelStateForProbe() ?? [:]
        state["clicks"] = clicks
        state["screens"] = NSScreen.screens.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] }
        return state
    }

    static func reset() { clicks = [] }
}
#endif
