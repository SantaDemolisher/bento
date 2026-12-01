// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var power: [Entry] {
        [
            Entry("power-panel-live", width: 340, height: 560) {
                let snapshot = SystemSnapshot(power: PowerSampler(smc: SMCClient()).sample())
                return AnyView(VStack(alignment: .leading, spacing: 9) {
                    PowerSection(collapsible: false, batteryDetail: true, showChargeControls: false,
                                 snapshotOverride: snapshot)
                    card(status: ChargeControlStatus()).panelCard()
                }.padding(16))
            },
            Entry("power-energy-apps", width: 350, height: 167) {
                let rows = ProcessUsageService.shared.top(.energy, limit: 5, sampleInterval: 5)
                return AnyView(VStack(alignment: .leading, spacing: 8) {
                    Text("Apps Using Significant Energy").font(.headline)
                    if rows.isEmpty { Text("No apps crossed the threshold in this sample.") }
                    else { SignificantEnergyRows(rows: rows) }
                }
                .panelCard()
                .padding(16))
            },
            Entry("power-battery-insights-live", width: 350, height: 326) {
                AnyView(BatteryLiveSnapshot().padding(16))
            },
            Entry("power-history", width: 350, height: 200) {
                let now = Date()
                let points = (0..<228).compactMap { index -> BatteryHistoryPoint? in
                    guard !(90...107).contains(index) else { return nil }
                    let charge = index < 140 ? 94 - index / 4 : min(80, 59 + (index - 140) / 2)
                    return BatteryHistoryPoint(time: now.addingTimeInterval(Double(index - 228) * 300),
                                               charge: charge, temperature: 34, systemWatts: 19,
                                               adapterConnected: index >= 140)
                }
                return AnyView(BatteryHistoryChart(points: points).padding(16))
            },
            Entry("power-charge-control", width: 350, height: 232) {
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
            Entry("power-helper-setup", width: 390, height: 270) {
                AnyView(ChargeHelperSetup(access: .setup, authorize: {}))
            },
            Entry("power-helper-approval", width: 390, height: 400) {
                AnyView(ChargeHelperSetup(access: .approval, authorize: {}))
            },
            Entry("power-helper-update", width: 390, height: 270) {
                AnyView(ChargeHelperSetup(access: .update, authorize: {}))
            },
            Entry("power-settings", width: 680, height: 660) {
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
            },
            Entry("power-fan-control-live-conflict", width: 340, height: 285) {
                let hardware = FanControlHardware()
                let snapshot = (try? hardware?.readOnlySnapshot()) ?? (try? hardware?.telemetrySnapshot()) ?? .empty
                let conflict = ExternalSMCController.active(in: .fans)
                return AnyView(fanCard(curves: [FanControlConfiguration.defaultCurve], snapshot: snapshot,
                                       access: .notRegistered, conflict: conflict).panelCard().padding(16))
            },
            Entry("power-fan-individual-curves", width: 340, height: 740) {
                let first = FanControlConfiguration.defaultCurve
                let second = FanControlCurve(sensor: .hottestSoC, points: [
                    .init(temperature: 31, coolingLevel: 0),
                    .init(temperature: 50, coolingLevel: 75),
                ], fanIndex: 1, sensorKey: "TB0T")
                return AnyView(fanCard(curves: [first, second]).panelCard().padding(16))
            },
            Entry("power-fan-sensors", width: 340, height: 165) {
                AnyView(FanSensorList(sensors: fanSnapshot.sensors ?? [], unit: .localeDefault(), expanded: true)
                    .panelCard().padding(16))
            }
        ]
    }

    private static var fanSnapshot: FanControlSnapshot {
        var snapshot = FanControlSnapshot.empty
        snapshot.fans = [
            .init(index: 0, actualRPM: 2200, minimumRPM: 1100, maximumRPM: 6000,
                  targetRPM: 2200, isManuallyControlled: false),
            .init(index: 1, actualRPM: 2050, minimumRPM: 1100, maximumRPM: 6000,
                  targetRPM: 2050, isManuallyControlled: false)
        ]
        snapshot.temperatures = [
            .init(source: .hottestSoC, celsius: 60),
            .init(source: .hottestCPU, celsius: 55),
            .init(source: .hottestGPU, celsius: 46)
        ]
        snapshot.sensors = [
            .init(key: "TB0T", celsius: 33), .init(key: "TG0P", celsius: 46),
            .init(key: "Tp01", celsius: 60), .init(key: "Ts0P", celsius: 41)
        ]
        snapshot.supportsIndividualCurves = true
        return snapshot
    }

    @MainActor private static func fanCard(curves: [FanControlCurve], snapshot: FanControlSnapshot? = nil,
                                           access: FanControlService.AccessState = .enabled,
                                           conflict: ExternalSMCController? = nil) -> FanControlCardContent {
        FanControlCardContent(strings: FeatureStrings.fanControl(L10n.shared.language), betaLabel: L10n.shared.s.betaBadge,
                              snapshot: snapshot ?? fanSnapshot, fallbackFanSpeeds: [], accessState: access,
                              error: nil, isWorking: false, systemControlUnconfirmed: false, interruption: nil,
                              mode: .constant(.curve), coolingLevel: .constant(100), curves: .constant(curves),
                              resume: .constant(false), temperatureUnit: .localeDefault(),
                              authorize: {}, applyConfiguration: { _ in }, stopCooling: {}, externalController: conflict)
    }

    @MainActor private static var chargingStatus: ChargeControlStatus {
        var status = ChargeControlStatus()
        status.access = .ready
        status.verifiedHelper = true
        status.enabled = true
        status.adapter = true
        status.backend = .native
        status.state = .charging
        status.batteryPower = .charging
        status.canDischarge = true
        status.hasMagSafeLED = true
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
                    metric("Battery temp.", battery.temperature.map { MetricFormat.temperature($0, unit: .localeDefault()) })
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
