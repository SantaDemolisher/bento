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
            Entry("pin-overview", width: PanelMetrics.contentWidth + 24, height: 400) {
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
        ]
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
