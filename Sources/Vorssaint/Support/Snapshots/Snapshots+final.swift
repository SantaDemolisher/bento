// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

/// ws/final views for `--render-snapshots`: every panel tab in the real panel
/// chrome, plus the states the final pass changed. Fixed data only; tabs that
/// would start Wi-Fi, Bluetooth or audio services have their own entries.
extension SnapshotCatalog {
    @MainActor static var final: [Entry] {
        let tabs: [PanelSectionID] = [.home, .keepAwake, .focus, .power, .system, .network, .disk,
                                      .utilities, .controls, .toggles, .today, .overview]
        return [
            panel("final-wifi-nearby-folded", height: 900) {
                WiFiSection(collapsible: false, wifi: .snapshot(authorized: true, extraNetworks: 22),
                            interactive: false)
            },
            panel("final-home-rooms", height: 560) {
                let _ = UserDefaults.standard.register(defaults: [
                    AppFeature.homeRoutines.availabilityKey: true,
                    AppFeature.autoClicker.availabilityKey: true,
                ])
                HomeSection(collapsible: false, fixture: FinalSnapshotFixtures.hue)
            },
            Entry("final-setup", width: 700, height: 1900) {
                AnyView(SetupChecklistSettings())
            },
        ] + [HuePairingFlow.Phase.waiting, .paired, .timedOut].map { phase in
            Entry("final-hue-pairing-\(phase)", width: 560, height: 380) {
                AnyView(SettingsCard {
                    HuePairingFlow(host: "192.168.1.20", finish: {}, preview: (phase, 24))
                }
                .padding(22)
                .frame(maxHeight: .infinity, alignment: .top))
            }
        } + tabs.map { tab in
            Entry("final-tab-\(tab.rawValue)", width: PanelMetrics.panelWidth + 16, height: 860) {
                // The panel opens on the tab asked for, like a click on it.
                MenuPanelFocus.shared.focus(tab)
                return AnyView(MenuPanelView(overviewFixture: RefineSnapshotFixtures.rows)
                    .padding(8)
                    .frame(maxHeight: .infinity, alignment: .top))
            }
        }
    }

    @MainActor private static func panel<Content: View>(
        _ name: String, height: CGFloat, @ViewBuilder content: @escaping @MainActor () -> Content
    ) -> Entry {
        Entry(name, width: PanelMetrics.contentWidth + 24, height: height) {
            AnyView(content()
                .frame(width: PanelMetrics.contentWidth)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        }
    }
}

@MainActor
enum FinalSnapshotFixtures {
    /// Three rooms: one lit in colour, one off, one white-only.
    static var hue: HueSnapshot {
        let fixture = Data(#"""
        [
          {"type":"room","id":"living","metadata":{"name":"Living Room"},"services":[{"rid":"g1","rtype":"grouped_light"}],
           "children":[{"rid":"d1","rtype":"device"}]},
          {"type":"grouped_light","id":"g1","on":{"on":true},"dimming":{"brightness":72},"color":{"xy":{"x":0.45,"y":0.41}}},
          {"type":"room","id":"bed","metadata":{"name":"Bedroom"},"children":[]},
          {"type":"grouped_light","id":"g2","owner":{"rid":"bed","rtype":"room"},"on":{"on":false},"dimming":{"brightness":30}},
          {"type":"room","id":"office","metadata":{"name":"Office"},"services":[{"rid":"g3","rtype":"grouped_light"}]},
          {"type":"grouped_light","id":"g3","on":{"on":true},"dimming":{"brightness":100}},
          {"type":"scene","id":"s1","metadata":{"name":"Evening"},"group":{"rid":"living","rtype":"room"}},
          {"type":"scene","id":"s2","metadata":{"name":"Fireplace"},"group":{"rid":"living","rtype":"room"}},
          {"type":"scene","id":"s3","metadata":{"name":"Nightlight"},"group":{"rid":"bed","rtype":"room"}}
        ]
        """#.utf8)
        let resources = (try? JSONDecoder().decode([HueResource].self, from: fixture)) ?? []
        return HueSnapshot(resources: resources)
    }
}
#endif
