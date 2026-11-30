// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var connect: [Entry] {
        let titles = FeatureStrings.connectionPanels(L10n.shared.language)
        let headphones = BluetoothPanelDevice(id: "02:00:00:00:00:40", name: "AirPods Pro",
                                              symbol: "airpodspro", connected: true)
        let mouse = BluetoothPanelDevice(id: "02:00:00:00:00:41", name: "Magic Mouse",
                                         symbol: "computermouse", connected: false)
        let keyboard = BluetoothPanelDevice(id: "02:00:00:00:00:42", name: "Magic Keyboard",
                                            symbol: "keyboard", connected: true)
        let battery = PeripheralBatteryDevice(id: "Bluetooth:" + headphones.id, name: headphones.name,
            percent: 82, kind: .audio, components: .init(left: 84, right: 82, chargingCase: 65))
        let keyboardBattery = PeripheralBatteryDevice(id: "Bluetooth:" + keyboard.id, name: keyboard.name,
                                                      percent: 47, kind: .keyboard)
        return [
            connectPanel("connect-wifi-permission", height: 550) {
                WiFiSection(collapsible: false, wifi: .snapshot(authorized: false), interactive: false)
            },
            connectPanel("connect-wifi-connected", height: 580) {
                WiFiSection(collapsible: false, wifi: .snapshot(authorized: true), interactive: false)
            },
            connectPanel("connect-wifi-diagnostics", height: 740) {
                WiFiSection(collapsible: false, wifi: .snapshot(authorized: true), interactive: false,
                            diagnostics: .snapshot(), showDiagnostics: true)
            },
            Entry("connect-wifi-password", width: 270, height: 125) {
                let wifi = WiFiPanelService.snapshot(authorized: true)
                let section = WiFiSection(wifi: wifi, interactive: false)
                return AnyView(section.passwordForm(wifi.networks[0]))
            },
            connectPanel("connect-bluetooth-permission", height: 230) {
                BluetoothSection(collapsible: false, bluetooth: .snapshot(authorized: false, devices: []),
                                 interactive: false, batteries: [])
            },
            connectPanel("connect-bluetooth-devices", height: 385) {
                BluetoothSection(collapsible: false,
                                 bluetooth: .snapshot(authorized: true, devices: [headphones, keyboard, mouse]),
                                 interactive: false, batteries: [battery, keyboardBattery])
            },
            Entry("connect-bluetooth-shortcut", width: 244, height: 110) {
                let service = BluetoothPanelService.snapshot(authorized: true, devices: [headphones])
                let section = BluetoothSection(bluetooth: service, interactive: false, batteries: [battery])
                return AnyView(section.shortcutEditor(headphones))
            },
            Entry("connect-bluetooth-popup", width: 278, height: 90) {
                let notice = BluetoothConnectionNotice(name: headphones.name, symbol: headphones.symbol, battery: battery)
                return AnyView(BluetoothConnectionNoticeView(notice: notice))
            },
            connectPanel("connect-sound", height: 550) {
                MixerSection(collapsible: false, mixer: .soundSnapshot(needsPermission: false),
                             inputManager: .soundSnapshot(), interactive: false)
            },
            connectPanel("connect-sound-permission", height: 450) {
                MixerSection(collapsible: false, mixer: .soundSnapshot(needsPermission: true),
                             inputManager: .soundSnapshot(), interactive: false)
            },
            Entry("connect-wifi-settings", width: 540, height: 650) {
                AnyView(SettingsCard(title: titles.wifi) {
                    WiFiSection(settingsMode: true, wifi: .snapshot(authorized: true), interactive: false)
                }.padding(20))
            },
            Entry("connect-bluetooth-settings", width: 540, height: 420) {
                AnyView(SettingsCard(title: titles.bluetooth) {
                    BluetoothSection(settingsMode: true,
                                     bluetooth: .snapshot(authorized: true, devices: [headphones, keyboard, mouse]),
                                     interactive: false, batteries: [battery, keyboardBattery])
                }.padding(20))
            },
        ]
    }

    @MainActor private static func connectPanel<Content: View>(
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
