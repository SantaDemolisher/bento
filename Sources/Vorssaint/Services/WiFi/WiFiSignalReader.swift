// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreWLAN
import Foundation

/// Bento: refine — the Wi-Fi link as the menu bar metric needs it: radio on,
/// joined, and signal bars. RSSI needs no Location access (only network
/// names do), so the menu bar glyph works without any permission.
enum WiFiSignalReader {
    /// Whether this Mac has a Wi-Fi interface at all; a desktop on Ethernet
    /// without one never offers the metric.
    static let hasInterface: Bool = CWWiFiClient.shared().interface() != nil

    static func read() -> WiFiSignalSupport.State? {
        guard let interface = CWWiFiClient.shared().interface() else { return nil }
        let powered = interface.powerOn()
        return WiFiSignalSupport.state(powered: powered, rssi: powered ? interface.rssiValue() : nil)
    }
}
