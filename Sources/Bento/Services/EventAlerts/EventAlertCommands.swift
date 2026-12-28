// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

enum EventAlertCommands {
    static func entries(area: String, service: EventAlertService = .shared) -> [CommandBarEntry] {
        let text = EventAlertStrings.current
        func entry(_ id: String, _ title: String, _ icon: String, _ work: @escaping () -> Void) -> CommandBarEntry {
            CommandBarEntry(id: "menubar.alerts.\(id)", title: title, subtitle: area,
                            keywords: "event meeting class calendar full screen alert presenting do not disturb",
                            icon: .symbol(icon),
                            run: { _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work) })
        }
        let preview = entry("preview", text.previewCommand, "rectangle.inset.filled") { service.showPreview() }
        guard service.isOn else { return [preview] }
        let muted = service.mutedUntil.map { $0 > Date() } ?? false
        return [preview, entry("mute", muted ? text.unmuteCommand : text.muteCommand, muted ? "bell" : "bell.slash") {
            service.setMuted(!muted)
            QuickToolHUD.show(icon: muted ? "bell" : "bell.slash", message: muted ? text.unmutedNotice : text.mutedNotice)
        }]
    }
}
