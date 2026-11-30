// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var livefix: [Entry] {
        let now = Date()
        let names = ["AirPods Pro", "Magic Keyboard", "MX Master 3S", "Beats Studio Buds", "Sony WH-1000XM4",
                     "Magic Trackpad", "JBL Flip 5", "Bose QC35 II", "Xbox Wireless Controller",
                     "Old iPhone", "Logitech K380", "Galaxy Buds", "Car Audio", "Apple Pencil",
                     "PS5 DualSense", "Kindle", "Pixel Buds"]
        let symbols = ["airpodspro", "keyboard", "computermouse", "earbuds", "headphones", "rectangle.and.hand.point.up.left",
                       "hifispeaker", "headphones", "gamecontroller", "iphone", "keyboard", "earbuds", "car",
                       "pencil", "gamecontroller", "book", "earbuds"]
        let devices = names.indices.map { index in
            BluetoothPanelDevice(id: String(format: "02:00:00:00:00:%02d", index), name: names[index],
                                 symbol: symbols[index], connected: index < 2,
                                 lastUsed: now.addingTimeInterval(-Double(index) * 86_400 * 40))
        }.shuffled()
        let battery = PeripheralBatteryDevice(id: "Bluetooth:02:00:00:00:00:00", name: "AirPods Pro",
            percent: 82, kind: .audio, components: .init(left: 84, right: 82, chargingCase: 65))
        let addresses = ["192.168.1.169", "fe80::1c2d:3e4f:5a6b:7c8d%en0",
                         "2600:4040:1a2b:3c4d:5e6f:7a8b:9c0d:1e2f"]
        return [
            panel("livefix-bluetooth-folded", height: 430) {
                BluetoothSection(collapsible: false, bluetooth: .snapshot(authorized: true, devices: devices),
                                 interactive: false, batteries: [battery])
            },
            panel("livefix-bluetooth-all", height: 900) {
                BluetoothSection(collapsible: false, bluetooth: .snapshot(authorized: true, devices: devices),
                                 interactive: false, batteries: [battery], showAllDevices: true)
            },
            panel("livefix-wifi-addresses", height: 580) {
                WiFiSection(collapsible: false, wifi: .snapshot(authorized: true, addresses: addresses),
                            interactive: false)
            },
            panel("livefix-wifi-linklocal-only", height: 580) {
                WiFiSection(collapsible: false, wifi: .snapshot(authorized: true, addresses: ["fe80::1c2d:3e4f:5a6b:7c8d%en0"]),
                            interactive: false)
            },
            panel("livefix-fan-local-telemetry", height: 520) { fanCard(error: nil) },
            panel("livefix-fan-helper-timeout", height: 380) { fanCard(error: .helperUnavailable) },
        ]
    }

    /// What the Fan Control card shows from the app's own read-only SMC
    /// reading on this Mac, before (or without) the helper's answer.
    @MainActor private static func fanCard(error: FanControlErrorCode?) -> some View {
        let snapshot = (try? FanControlHardware()?.readOnlySnapshot()) ?? .empty
        return FanControlCardContent(strings: FeatureStrings.fanControl(L10n.shared.language),
                                     betaLabel: L10n.shared.s.betaBadge,
                                     snapshot: snapshot, fallbackFanSpeeds: [], accessState: .enabled,
                                     error: error, isWorking: false, systemControlUnconfirmed: false,
                                     interruption: nil, mode: .constant(.system), coolingLevel: .constant(100),
                                     curves: .constant([FanControlConfiguration.defaultCurve]),
                                     resume: .constant(false), temperatureUnit: .localeDefault(),
                                     authorize: {}, applyConfiguration: { _ in }, stopCooling: {},
                                     externalController: nil)
            .panelCard()
    }

    @MainActor private static func panel<Content: View>(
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
