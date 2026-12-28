// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import UserNotifications

/// Every warning Bento can give about the Mac's readings. The panel keeps its
/// compact checkbox list; Settings draws one label per alert, with its limit
/// on the label's options half.
struct MonitorAlertsControls: View {
    let compact: Bool
    @ObservedObject private var features = FeatureRuntime.shared
    @State private var notificationsDenied = false
    @AppStorage(DefaultsKey.monitorAlertCooldownMinutes) private var cooldown = 15
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.localeDefault().rawValue
    /// Bumped when an alert is switched, since each switch keeps its own key.
    @State private var changes = 0
    private let text = FeatureStrings.monitorAlerts(L10n.shared.language)

    var body: some View {
        let alerts = MonitorAlert.all(text).filter {
            $0.feature.isAvailable && ($0.feature != .monitorPower || PowerSampler.hasInternalBattery)
        }
        let unit = TemperatureUnit(rawValue: temperatureUnit) ?? .localeDefault()
        let rows = ForEach(alerts) { alert in
            MonitorAlertRow(alert: alert, compact: compact, unit: unit) {
                MonitorAlertService.shared.syncWithPreferences()
                changes += 1
                refreshNotificationStatus()
            }
        }
        let repeats = MonitorAlertService.anyEnabled(in: .standard, includingDisk: false)
        // Alerts silently cannot fire when macOS notifications are denied for
        // the app; without this line that state is invisible (the user just
        // never hears anything).
        let warnsOfDenial = notificationsDenied && MonitorAlertService.anyEnabled(in: .standard)
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 7) {
                    smallPrint(text.caption, .secondary)
                    rows
                    if repeats { cooldownPicker }
                    if warnsOfDenial { smallPrint(text.notificationsDenied, .orange) }
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.system(size: 10.5))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: monitorTokenColumns, spacing: 8) { rows }.monitorTokenGroup()
                    SettingsRow(symbol: "bell.badge", title: text.cooldown) {
                        cooldownPicker.labelsHidden().fixedSize()
                    }
                    .disabled(!repeats)
                    if warnsOfDenial { Caption(text.notificationsDenied, .orange) }
                    Caption(text.caption)
                }
            }
        }
        .sanitizing($cooldown, Defaults.sanitizedMonitorAlertCooldown)
        .onAppear(perform: refreshNotificationStatus)
    }

    private func smallPrint(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 9.5)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    private var cooldownPicker: some View {
        ChoicePicker(text.cooldown, $cooldown, [
            (text.cooldown2, 2), (text.cooldown5, 5), (text.cooldown15, 15), (text.cooldown30, 30),
            (text.cooldown60, 60),
        ])
        .pickerStyle(.menu)
    }

    /// Checked slightly delayed so a just-fired authorization prompt has a
    /// chance to be answered before the warning appears.
    private func refreshNotificationStatus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                DispatchQueue.main.async { notificationsDenied = settings.authorizationStatus == .denied }
            }
        }
    }
}

/// One warning, and the limit it fires at when it has one.
struct MonitorAlert: Identifiable {
    struct Limit {
        let label: String
        let key: String
        let range: ClosedRange<Int>
        var isTemperature = false
    }

    let title: String
    let symbol: String
    let key: String
    let feature: AppFeature
    var limit: Limit?
    var id: String { key }

    static func all(_ text: MonitorAlertFeatureStrings) -> [MonitorAlert] {
        [
            .init(title: text.cpu, symbol: "cpu", key: DefaultsKey.monitorAlertCPU, feature: .monitorCPU,
                  limit: Limit(label: text.cpuThreshold, key: DefaultsKey.monitorAlertCPUThreshold,
                               range: 50...100)),
            .init(title: text.cpuTemperature, symbol: "thermometer.medium",
                  key: DefaultsKey.monitorAlertCPUTemperature, feature: .monitorCPU,
                  limit: Limit(label: text.cpuTemperatureThreshold,
                               key: DefaultsKey.monitorAlertCPUTemperatureThreshold,
                               range: 70...105, isTemperature: true)),
            .init(title: text.memory, symbol: "memorychip", key: DefaultsKey.monitorAlertMemory,
                  feature: .monitorMemory),
            .init(title: text.disk, symbol: "internaldrive", key: DefaultsKey.monitorAlertDisk, feature: .monitorDisk,
                  limit: Limit(label: text.diskThreshold, key: DefaultsKey.monitorAlertDiskFreePercent, range: 5...30)),
            .init(title: text.batteryTemperature, symbol: "thermometer.high",
                  key: DefaultsKey.monitorAlertBatteryTemperature, feature: .monitorPower,
                  limit: Limit(label: text.batteryTemperatureThreshold,
                               key: DefaultsKey.monitorAlertBatteryTemperatureThreshold,
                               range: 30...50, isTemperature: true)),
            .init(title: text.battery, symbol: "battery.25percent", key: DefaultsKey.monitorAlertBattery,
                  feature: .monitorPower,
                  limit: Limit(label: text.batteryThreshold, key: DefaultsKey.monitorAlertBatteryPercent,
                               range: 5...50)),
        ]
    }
}

struct MonitorAlertRow: View {
    let alert: MonitorAlert
    let compact: Bool
    let unit: TemperatureUnit
    let changed: () -> Void
    @AppStorage private var isOn: Bool
    @AppStorage private var threshold: Int
    private let fallback: Int

    init(alert: MonitorAlert, compact: Bool, unit: TemperatureUnit, changed: @escaping () -> Void) {
        self.alert = alert
        self.compact = compact
        self.unit = unit
        self.changed = changed
        fallback = alert.limit.flatMap { Defaults.registeredDefaults[$0.key] as? Int } ?? 0
        _isOn = AppStorage(wrappedValue: false, alert.key)
        _threshold = AppStorage(wrappedValue: fallback, alert.limit?.key ?? alert.key)
    }

    var body: some View {
        let shown = alert.limit?.isTemperature == true ? MetricFormat.temperature(Double(threshold), unit: unit)
            : "\(threshold)%"
        let stepper = alert.limit.map { limit in
            Stepper(value: $threshold, in: limit.range, step: 5) { Text("\(limit.label) \(shown)").monospacedDigit() }
        }
        Group {
            if compact {
                Toggle(alert.title, isOn: $isOn)
                if isOn { stepper }
            } else {
                MonitorToken(symbol: alert.symbol, title: alert.title, included: $isOn,
                             options: stepper.map { AnyView($0) },
                             optionsSummary: alert.limit == nil ? "" : shown)
            }
        }
        // On the row, not the stepper: Settings builds that only once its options open.
        .sanitizing($threshold) { value in
            alert.limit.map { Defaults.sanitizedPercent(value, fallback: fallback, range: $0.range) } ?? value
        }
        .onChange(of: isOn) { _, _ in changed() }
    }
}
