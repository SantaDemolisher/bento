// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The System Settings pages behind Bento's panels. Each one has controls that
/// only macOS can offer, such as Instant Hotspot and AirPods listening modes.
enum MacSettingsPage: String {
    case wifi = "com.apple.wifi-settings-extension"
    case bluetooth = "com.apple.BluetoothSettings"
    case sound = "com.apple.Sound-Settings.extension"
    case battery = "com.apple.Battery-Settings.extension"
    case displays = "com.apple.Displays-Settings.extension"
    case focus = "com.apple.Focus-Settings.extension"

    func open() {
        if let url = URL(string: "x-apple.systempreferences:" + rawValue) { NSWorkspace.shared.open(url) }
    }
}

/// A link at the foot of a panel card, with what the page adds as its tooltip.
struct MacSettingsLink: View {
    let title: String
    let page: MacSettingsPage
    var help = ""

    var body: some View {
        Button(title, action: page.open)
            .buttonStyle(.link)
            .controlSize(.small)
            .font(.system(size: 11))
            .help(help)
    }
}
