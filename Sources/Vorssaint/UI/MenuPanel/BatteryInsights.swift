// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Charts
import SwiftUI

struct BatteryChargeHeadline: View {
    let charge: Int
    let isCharging: Bool
    let external: Bool
    let tint: Color

    private var state: LocalizedStringKey {
        if isCharging { return "Charging" }
        return external ? "Power adapter" : "On battery"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(charge, format: .number)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: charge) // Bento: pin
                Text("%")
                    .font(.system(size: 17, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.leading, -7)
                Spacer(minLength: 0)
                Label(state, systemImage: isCharging ? "bolt.fill" : (external ? "powerplug" : "battery.75"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            // Bento: pin — the charge fills with its state's gradient.
            PanelLevelBar(fraction: Double(charge) / 100,
                          colors: PanelVibrance.batteryColors(percent: charge, charging: isCharging), height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Battery charge \(charge)%. \(isCharging ? "Charging" : (external ? "Power adapter" : "On battery"))"))
    }
}

struct BatteryPackDetails: View {
    let telemetry: BatteryTelemetry
    let cycles: Int?
    @State private var expanded: Bool

    init(telemetry: BatteryTelemetry, cycles: Int?, expanded: Bool = false) {
        self.telemetry = telemetry
        self.cycles = cycles
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        DisclosureGroup("Battery specifications", isExpanded: $expanded) {
            Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 6) {
                if let full = telemetry.fullCapacity {
                    detail("Full charge capacity", "\(full.formatted()) mAh")
                }
                if let design = telemetry.designCapacity {
                    detail("Design capacity", "\(design.formatted()) mAh")
                }
                if let raw = telemetry.rawCharge {
                    detail("Hardware charge", "\(raw)%")
                }
                if let cycles {
                    let count = telemetry.designCycles.map { "\(cycles) / \($0)" } ?? cycles.formatted()
                    detail("Charge cycles", count)
                }
                if let date = telemetry.manufactureDate {
                    detail("Manufactured", date.formatted(Date.FormatStyle(timeZone: .gmt).month(.wide).day().year()))
                }
            }
            .padding(.top, 6)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
    }

    private func detail(_ name: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(name)
            Text(value)
                .foregroundStyle(.primary)
                .monospacedDigit()
                .gridColumnAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

struct BatteryHistoryDisclosure: View {
    @State private var expanded = false
    @State private var points: [BatteryHistoryPoint] = []

    var body: some View {
        DisclosureGroup("Battery history", isExpanded: $expanded) {
            if expanded { BatteryHistoryChart(points: points).padding(.top, 8) }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .onChange(of: expanded) { _, open in
            if open { BatteryHistoryStore.shared.recent { points = $0 } }
        }
    }
}

struct BatteryHistoryChart: View {
    enum Trace: String, CaseIterable, Identifiable {
        case charge = "Charge", temperature = "Temperature", power = "System power"
        var id: Self { self }
        var color: Color {
            switch self {
            case .charge: return .teal
            case .temperature: return .orange
            case .power: return .blue
            }
        }
    }

    let points: [BatteryHistoryPoint]
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.localeDefault().rawValue
    @State private var trace: Trace = .charge
    @State private var range = 24
    @State private var selected: Date?

    private var end: Date { max(points.last?.time ?? .distantPast, Date()) }
    private var start: Date { end.addingTimeInterval(Double(-range) * 3600) }
    private var unit: TemperatureUnit { TemperatureUnit(rawValue: temperatureUnit) ?? .localeDefault() }

    private var series: [Datum] {
        var series: [Datum] = []
        var group = 0
        for point in points where point.time >= start && point.time <= end {
            let value: Double?
            switch trace {
            case .charge: value = Double(point.charge)
            case .temperature:
                value = point.temperature.map(unit.display)
            case .power: value = point.systemWatts
            }
            guard let value else { continue }
            if let last = series.last, point.time.timeIntervalSince(last.time) > 900 { group += 1 }
            series.append(Datum(time: point.time, value: value, group: group, connected: point.adapterConnected))
        }
        return series
    }

    var body: some View {
        let data = series
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Reading", selection: $trace) {
                    ForEach(Trace.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .accessibilityLabel("Historical reading")
                Spacer(minLength: 6)
                Picker("Range", selection: $range) {
                    Text("24h").tag(24)
                    Text("7d").tag(24 * 7)
                    Text("30d").tag(24 * 30)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            if data.isEmpty {
                Text("History appears as Bento samples your battery.")
                    .frame(maxWidth: .infinity, minHeight: 78)
            } else {
                chart(data)
                if let selected, let nearest = data.min(by: {
                    abs($0.time.timeIntervalSince(selected)) < abs($1.time.timeIntervalSince(selected))
                }) {
                    HStack {
                        Text(nearest.time.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                        Spacer()
                        Text(formatted(nearest.value)).monospacedDigit()
                    }
                } else {
                    Text("Samples every five minutes while Bento is running")
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .controlSize(.small)
        .font(.system(size: 10.5))
        .onChange(of: range) { _, _ in selected = nil }
        .onChange(of: trace) { _, _ in selected = nil }
    }

    private func chart(_ data: [Datum]) -> some View {
        let maximum = data.map(\.value).max() ?? 1
        let cap = trace == .charge ? 100.0 : max(1.0, (maximum * 1.1).rounded(.up))
        // Bento: pin — temperatures sit far from zero (°F especially), so
        // the axis starts a little under the coolest reading.
        let minimum = data.map(\.value).min() ?? 0
        let floor = trace == .temperature ? max(0, ((minimum - 5) / 5).rounded(.down) * 5) : 0
        return Chart(data) { point in
            LineMark(x: .value("Time", point.time), y: .value("Reading", point.value),
                     series: .value("Session", point.group))
                .foregroundStyle(trace.color)
                .interpolationMethod(.linear)
            if data.count < 60 {
                PointMark(x: .value("Time", point.time), y: .value("Reading", point.value))
                    .foregroundStyle(trace.color.opacity(point.connected ? 1 : 0.5))
                    .symbolSize(9)
            }
            if let selected, point.id == data.first?.id {
                RuleMark(x: .value("Selected", selected))
                    .foregroundStyle(Color.secondary.opacity(0.35))
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: floor...cap)
        .chartXSelection(value: $selected)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
        .frame(height: 100)
        .accessibilityLabel(Text("Battery history, \(trace.rawValue)"))
    }

    private func formatted(_ value: Double) -> String {
        switch trace {
        case .charge: return "\(Int(value.rounded()))%"
        case .temperature: return "\(Int(value.rounded())) " + MetricFormat.temperatureUnitSuffix(unit)
        case .power: return MetricFormat.watts(value)
        }
    }

    private struct Datum: Identifiable {
        let time: Date
        let value: Double
        let group: Int
        let connected: Bool
        var id: Date { time }
    }
}
