// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/pin views for `--render-snapshots`. Only ws/pin edits this file.
/// Every entry uses fixed data: nothing here starts a live service.
extension SnapshotCatalog {
    @MainActor static var pin: [Entry] {
        [
            Entry("pin-overview", width: PanelMetrics.contentWidth + 24, height: 440) {
                AnyView(PanelOverviewSection(collapsible: false,
                                             model: PanelOverviewModel(fixedRows: RefineSnapshotFixtures.rows,
                                                                       fixedPins: PinSnapshotFixtures.pins))
                    .frame(width: PanelMetrics.contentWidth).padding(12))
            },
            Entry("pin-drag-preview", width: 420, height: 150) {
                AnyView(
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            MenuBarPinDragCard(preview: PinSnapshotFixtures.battery, armed: false)
                            MenuBarPinDragCard(preview: PinSnapshotFixtures.wifi, armed: false)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            MenuBarPinDragCard(preview: PinSnapshotFixtures.battery, armed: true)
                            MenuBarPinDragCard(preview: PinSnapshotFixtures.temperature, armed: true)
                        }
                    }
                    .padding(12)
                )
            },
            Entry("pin-vibrance", width: PanelMetrics.contentWidth + 24, height: 400) {
                AnyView(PinVibranceSampler().frame(width: PanelMetrics.contentWidth).padding(12))
            },
        ]
    }
}

/// The colour pass in one place: tinted headers, battery states, levels.
private struct PinVibranceSampler: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                PanelSectionHeaderTitle(id: .power, title: "Battery")
                PanelSectionHeaderTitle(id: .wifi, title: "Wi-Fi")
                PanelSectionHeaderTitle(id: .mixer, title: "Sound")
                PanelSectionHeaderTitle(id: .focus, title: "Focus")
            }
            HStack(spacing: 14) {
                PanelSectionHeaderTitle(id: .brightness, title: "Displays")
                PanelSectionHeaderTitle(id: .system, title: "System")
                PanelSectionHeaderTitle(id: .fanControl, title: "Fans")
                PanelSectionHeaderTitle(id: .today, title: "Today")
            }
            VStack(spacing: 10) {
                BatteryChargeHeadline(charge: 82, isCharging: false, external: false, tint: .green)
                BatteryChargeHeadline(charge: 64, isCharging: true, external: true, tint: .green)
                BatteryChargeHeadline(charge: 14, isCharging: false, external: false, tint: .red)
            }
            .padding(10)
            .panelCard(interactive: false)
            VStack(alignment: .leading, spacing: 8) {
                PanelLevelBar(fraction: 0.62, colors: PanelVibrance.focusColors)
                PanelLevelBar(fraction: 0.71, colors: PanelVibrance.batteryColors(percent: 71, charging: false),
                              height: 4, marker: 0.8)
                UsageBar(fraction: 0.35)
                UsageBar(fraction: 0.91)
            }
            .padding(10)
            .panelCard(interactive: false)
        }
    }
}

@MainActor
enum PinSnapshotFixtures {
    static let pins: [MenuBarPin] = [.metric("cpuTemperature"), .metric("battery"), .metric("wifi"), .clock,
                                     .aiUsage(.claude)]
    static let battery = MenuBarPinPreview(symbol: "battery.75percent", tint: .green, title: "Battery", value: "82%")
    static let wifi = MenuBarPinPreview(symbol: "wifi", tint: .blue, title: "Wi-Fi", value: "Mitra-5G · Strong")
    static let temperature = MenuBarPinPreview(symbol: "thermometer.medium", tint: .cyan, title: "CPU Temperature",
                                               value: "118 °F")
}
#endif
