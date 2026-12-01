// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var gaps: [Entry] {
        [
            gapsPanel("gaps-wifi-hotspot", height: 900) {
                WiFiSection(collapsible: false, wifi: .snapshot(authorized: true, extraNetworks: 23),
                            interactive: false)
            },
            gapsPanel("gaps-wifi-no-location", height: 800) {
                WiFiSection(collapsible: false, wifi: .snapshot(authorized: false), interactive: false)
            },
            Entry("gaps-wifi-other", width: 270, height: 165) {
                AnyView(WiFiSection(wifi: .snapshot(authorized: true), interactive: false).otherNetworkForm())
            },
            gapsPanel("gaps-bluetooth-no-access", height: 260) {
                BluetoothSection(collapsible: false, bluetooth: .snapshot(authorized: false, devices: []),
                                 interactive: false, batteries: [])
            },
            gapsPanel("gaps-focus", height: 330) { FocusPanel(collapsible: false) },
            gapsPanel("gaps-displays", height: 360) { BrightnessSection(collapsible: false) },
            Entry("gaps-release-notes", width: 620, height: 520) { AnyView(ReleaseNotesSettings()) },
        ]
    }

    @MainActor private static func gapsPanel<Content: View>(
        _ name: String, height: CGFloat, @ViewBuilder content: @escaping @MainActor () -> Content
    ) -> Entry {
        Entry(name, width: 332, height: height) {
            AnyView(content()
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        }
    }
}
#endif
