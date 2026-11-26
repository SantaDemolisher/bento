// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var power: [Entry] {
        [
            Entry("power-battery-insights-live", width: 350, height: 326) {
                AnyView(BatteryLiveSnapshot().padding(16))
            },
            Entry("power-history", width: 350, height: 200) {
                let now = Date()
                let points = (0..<45).map { index in
                    let charge = index < 25 ? 92 - index : min(80, 66 + (index - 25) * 2)
                    return BatteryHistoryPoint(time: now.addingTimeInterval(Double(index - 45) * 1200),
                                               charge: charge, temperature: 34, systemWatts: 19,
                                               adapterConnected: index >= 25)
                }
                return AnyView(BatteryHistoryChart(points: points).padding(16))
            },
            Entry("power-charge-control", width: 350, height: 208) {
                AnyView(card(status: chargingStatus).panelCard().padding(16))
            },
            Entry("power-charge-control-setup", width: 350, height: 168) {
                AnyView(card(status: ChargeControlStatus()).panelCard().padding(16))
            },
            Entry("power-charge-control-conflict", width: 350, height: 170) {
                var status = ChargeControlStatus()
                status.conflict = .alDente
                return AnyView(card(status: status).panelCard().padding(16))
            },
            Entry("power-helper-setup", width: 390, height: 247) {
                AnyView(ChargeHelperSetup(access: .setup, authorize: {}))
            },
            Entry("power-settings", width: 680, height: 526) {
                var preferences = ChargingPreferences()
                preferences.sailing = true
                return AnyView(ChargingPolicySettings(status: chargingStatus, preferences: .constant(preferences),
                                                           toggleEnabled: { _ in }, authorize: {}).padding(16))
            },
            Entry("power-schedule", width: 680, height: 214) {
                AnyView(ChargeScheduleSettings(tasks: Array(ScheduledTask.templates.prefix(2)),
                                                     log: [.init(date: Date(), taskName: "Morning Charge", outcome: "Started")],
                                                     catchUp: true, toggleCatchUp: { _ in }, edit: { _ in },
                                                     update: { _ in }, remove: { _ in }).padding(16))
            },
            Entry("power-schedule-editor", width: 430, height: 303) {
                AnyView(ChargeScheduleEditor(task: .init(name: "Morning Charge", action: .setChargeLimit,
                                                        limitValue: 85, fireDate: Date(), repeatRule: .weekdays),
                                              save: { _ in }))
            }
        ]
    }

    @MainActor private static var chargingStatus: ChargeControlStatus {
        var status = ChargeControlStatus()
        status.access = .ready
        status.enabled = true
        status.adapter = true
        status.backend = .native
        status.state = .charging
        status.canDischarge = true
        status.percent = 76
        return status
    }

    @MainActor private static func card(status: ChargeControlStatus) -> ChargeControlCard {
        ChargeControlCard(status: status, limit: .constant(80), openSetup: {}, setLowPower: { _ in },
                          run: { _ in }, resume: {}, openSettings: {})
    }
}

private struct BatteryLiveSnapshot: View {
    private let reading = PowerSampler(smc: SMCClient()).sample()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Battery").font(.headline)
            if let battery = reading.battery, let charge = reading.chargePercent {
                BatteryChargeHeadline(charge: charge, isCharging: reading.isCharging,
                                      external: reading.externalConnected, tint: .teal)
                Divider()
                HStack {
                    metric("System", reading.systemWatts.map(MetricFormat.watts))
                    metric("Adapter", reading.adapterMaxWatts.map(MetricFormat.watts))
                    metric("Battery temp.", battery.temperature.map { MetricFormat.temperature($0, unit: .celsius) })
                }
                Divider()
                if let health = reading.healthPercent {
                    LabeledContent("Maximum capacity", value: "\(Int(health.rounded()))%")
                }
                BatteryPackDetails(telemetry: battery, cycles: reading.cycleCount, expanded: true)
            } else {
                Text("Internal battery unavailable.")
            }
        }
        .panelCard()
    }

    private func metric(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value ?? "—").font(.system(size: 14, weight: .semibold, design: .rounded))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
