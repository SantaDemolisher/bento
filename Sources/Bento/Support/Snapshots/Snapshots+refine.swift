// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/refine views for `--render-snapshots`. Only ws/refine edits this file.
/// Every entry uses fixed data: nothing here starts a live service.
extension SnapshotCatalog {
    @MainActor static var refine: [Entry] {
        [
            Entry("refine-panel-overview", width: PanelMetrics.panelWidth + 16, height: 640) {
                AnyView(MenuPanelView(overviewFixture: RefineSnapshotFixtures.rows).padding(8))
            },
            Entry("refine-overview-rows", width: PanelMetrics.contentWidth + 24, height: 330) {
                AnyView(PanelOverviewSection(collapsible: false,
                                             model: PanelOverviewModel(fixedRows: RefineSnapshotFixtures.rows))
                    .frame(width: PanelMetrics.contentWidth).padding(12))
            },
            Entry("refine-overview-quiet", width: PanelMetrics.contentWidth + 24, height: 260) {
                AnyView(PanelOverviewSection(collapsible: false,
                                             model: PanelOverviewModel(fixedRows: RefineSnapshotFixtures.quietRows))
                    .frame(width: PanelMetrics.contentWidth).padding(12))
            },
            Entry("refine-menubar-wifi", width: 300, height: 150) {
                AnyView(RefineMenuBarStrip())
            },
        ]
    }
}

@MainActor
enum RefineSnapshotFixtures {
    static let meeting = URL(string: "https://meet.google.com/abc-defg-hij")!

    static var rows: [PanelOverviewRow] {
        [
            PanelOverviewRow(id: "today", section: .today, symbol: "calendar", tint: .orange, label: "Thu 26",
                             value: "in 12 min · Design review",
                             accessory: .join(meeting, service: "Google Meet")),
            PanelOverviewRow(id: "weather", section: .weather, symbol: "cloud.sun.fill", tint: PanelSectionID.weather.accent,
                             label: "Weather", value: "54° · Partly cloudy · 58° / 41°"),
            PanelOverviewRow(id: "battery", section: .power, symbol: "battery.75percent", tint: .green,
                             label: "Battery", value: "82% · 3:05 left"),
            PanelOverviewRow(id: "wifi", section: .wifi, symbol: "wifi", tint: .blue, label: "Wi-Fi",
                             value: "Home-5G · Strong", symbolValue: 1),
            PanelOverviewRow(id: "bluetooth", section: .bluetooth, symbol: "wave.3.right", tint: .indigo,
                             label: "Bluetooth", value: "AirPods Pro 80% · MX Master 3S 55%"),
            PanelOverviewRow(id: "sound", section: .mixer, symbol: "headphones", tint: .pink, label: "Sound",
                             value: "AirPods Pro · 45%"),
            PanelOverviewRow(id: "nowPlaying", section: .mixer, symbol: "play.fill", tint: .pink, label: "Playing",
                             value: "Weightless — Marconi Union"),
            PanelOverviewRow(id: "focus", section: .focus, symbol: AppFeature.focus.symbolName, tint: .purple,
                             label: "Focus", value: "Focusing · 18:32 · Finish the essay draft"),
            PanelOverviewRow(id: "keepAwake", section: .keepAwake, symbol: "cup.and.saucer.fill", tint: .orange,
                             label: "Keep Awake", value: "On until 5:30 PM"),
        ]
    }

    static var quietRows: [PanelOverviewRow] {
        [
            PanelOverviewRow(id: "today", section: .today, symbol: "calendar", tint: .orange, label: "Thu 26",
                             value: "No more events today", secondary: true,
                             accessory: .weather(code: 61, isDay: false, temperature: "41°")),
            PanelOverviewRow(id: "battery", section: .power, symbol: "battery.100percent.bolt", tint: .green,
                             label: "Battery", value: "80% · Held at 80% limit"),
            PanelOverviewRow(id: "wifi", section: .wifi, symbol: "wifi.exclamationmark", tint: .blue,
                             label: "Wi-Fi", value: "Not connected", secondary: true),
            PanelOverviewRow(id: "bluetooth", section: .bluetooth, symbol: "wave.3.right", tint: .indigo,
                             label: "Bluetooth", value: "No devices connected", secondary: true),
            PanelOverviewRow(id: "focus", section: .focus, symbol: AppFeature.focus.symbolName, tint: .purple,
                             label: "Focus", value: "Not focusing", secondary: true),
            PanelOverviewRow(id: "keepAwake", section: .keepAwake, symbol: "moon.zzz.fill", tint: .gray,
                             label: "Keep Awake", value: "Off", secondary: true),
        ]
    }
}

/// The status item's text with battery + Wi-Fi in each link state, drawn by
/// the real renderer on a menu-bar-coloured strip.
private struct RefineMenuBarStrip: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                RefineAttributedLabel(text: MenuBarRenderer.attributed(for: snapshot(state), metrics: [.battery, .wifi]))
                    .frame(height: 22)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .padding(10)
    }

    private var states: [WiFiSignalSupport.State] {
        [.connected(bars: 3), .connected(bars: 2), .connected(bars: 1), .disconnected, .off]
    }

    private func snapshot(_ wifi: WiFiSignalSupport.State) -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        var power = PowerReading()
        power.chargePercent = 82
        power.hasBattery = true
        snapshot.power = power
        snapshot.wifi = wifi
        return snapshot
    }
}

private struct RefineAttributedLabel: NSViewRepresentable {
    let text: NSAttributedString

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithAttributedString: text)
        field.font = MenuBarRenderer.statusFont(stacked: false)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.attributedStringValue = text
    }
}
#endif
