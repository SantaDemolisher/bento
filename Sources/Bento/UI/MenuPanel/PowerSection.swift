// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The "Power" card: how much the Mac is drawing overall, from the adapter, and
/// to/from the battery. Rows that the hardware cannot report are simply hidden;
/// a Mac that reports nothing shows a short note instead.
struct PowerSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var monitor = SystemMonitor.shared
    @Environment(\.colorScheme) private var colorScheme
    var collapsible = true
    var batteryDetail = false
    var showChargeControls = true
    var snapshotOverride: SystemSnapshot?
    @AppStorage(DefaultsKey.monitorGraphPower) private var showGraph = true
    @AppStorage(DefaultsKey.monitorGraphBattery) private var graphBattery = true
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.localeDefault()

    private var snapshot: SystemSnapshot { snapshotOverride ?? monitor.snapshot }

    var body: some View {
        if batteryDetail {
            VStack(alignment: .leading, spacing: 8) {
                content(editing: false)
            }
        } else {
            PanelSection(.power, title: l10n.s.powerSection, collapsible: collapsible,
                         supportsEditing: true, resetAction: Block.resetPanelDefaults) { editing in
                content(editing: editing)
            }
        }
    }

    @ViewBuilder
    private func content(editing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelBlockList<Block, _>(editing: editing, fixed: batteryDetail ? Block.detailOrder : nil,
                                     emptyText: l10n.s.powerUnavailable, hasContent: isReported) { block in
                blockContent(block, editing: editing)
            }
        }
        .panelCard()
        if showChargeControls && PowerSampler.hasInternalBattery && !editing {
            ChargeControlPanel()
        }
    }

    enum Block: String, PanelBlock {
        case charge, temperature, system, adapter, battery, remaining, health, peripherals

        static let section = PanelSectionID.power
        static let orderKey = DefaultsKey.panelPowerOrder
        static let detailOrder: [Block] = [.charge, .remaining, .adapter, .system, .battery, .temperature,
                                           .health, .peripherals]

        var visibleKey: String {
            switch self {
            case .charge: return DefaultsKey.monitorSysBattery
            case .temperature: return DefaultsKey.monitorPwrTemperature
            case .system: return DefaultsKey.monitorPwrSystem
            case .adapter: return DefaultsKey.monitorPwrAdapter
            case .battery: return DefaultsKey.monitorPwrBattery
            case .remaining: return DefaultsKey.monitorPwrTimeRemaining
            case .health: return DefaultsKey.monitorPwrHealth
            case .peripherals: return DefaultsKey.monitorPwrPeripherals
            }
        }

        var symbol: String {
            switch self {
            case .charge: return "battery.100"
            case .temperature: return "thermometer.medium"
            case .system: return "bolt.fill"
            case .adapter: return "powerplug.fill"
            case .battery: return "battery.100.bolt"
            case .remaining: return "clock"
            case .health: return "heart.fill"
            case .peripherals: return MenuBarMetric.peripheralBattery.symbolName
            }
        }
    }

    /// Whether the hardware reports what a part shows right now.
    func isReported(_ block: Block) -> Bool {
        switch block {
        case .charge: return snapshot.power?.chargePercent != nil
        case .temperature: return batteryTemperature != nil
        case .peripherals: return !snapshot.peripheralBatteries.isEmpty
        default: break
        }
        guard let power = snapshot.power, !power.isEmpty else { return false }
        switch block {
        case .charge, .temperature, .peripherals: return false
        case .system: return power.systemWatts != nil
        case .adapter: return (power.battery?.adapterPresent ?? power.externalConnected)
            && (power.adapterWatts != nil || power.adapterMaxWatts != nil)
        case .battery: return power.hasBattery && power.batteryWatts != nil
        case .remaining:
            return power.hasBattery
                && ((!power.externalConnected && !power.isCharging)
                    || (power.isCharging && power.battery?.timeToFullMinutes != nil))
        case .health: return power.healthPercent != nil || power.battery != nil
        }
    }

    private var batteryTemperature: Double? {
        snapshot.power?.battery?.temperature ?? snapshot.batteryTemperature
    }

    @ViewBuilder
    private func blockContent(_ block: Block, editing: Bool) -> some View {
        let power = snapshot.power
        let green = PanelMetricColor.green(for: colorScheme)
        switch block {
        case .charge: batteryUsageRow(editing: editing)
        case .temperature:
            if let value = batteryTemperature {
                row(block, MetricFormat.temperature(value, unit: temperatureUnit))
            }
        case .peripherals: peripheralBatteryRows
        case .system:
            if let watts = power?.systemWatts {
                let orange = PanelMetricColor.orange(for: colorScheme)
                VStack(alignment: .leading, spacing: 6) {
                    row(block, MetricFormat.watts(watts), color: orange)
                    if showGraph { PanelHistoryGraph.power(snapshot, color: orange) }
                }
            }
        case .adapter:
            if let power, let adapter = power.adapterWatts ?? power.adapterMaxWatts {
                row(block, MetricFormat.watts(adapter), color: .accentColor,
                    caption: power.adapterWatts == nil ? String(localized: "Rated capacity") : adapterCaption(power))
            }
        case .battery:
            if let flow = power?.batteryWatts {
                row(block, MetricFormat.watts(abs(flow)), color: flow >= 0 ? green : .secondary,
                    caption: flow == 0 ? "Idle" : (flow > 0 ? l10n.s.powerCharging : l10n.s.powerOnBattery),
                    icon: flow >= 0 ? block.symbol : "battery.50")
            }
        case .health:
            if let power {
                // Bento: polish — stacked: the block's row is an HStack, and
                // side by side the health row and the disclosure crushed
                // each other into four wrapped lines.
                VStack(alignment: .leading, spacing: 6) {
                    if let health = power.healthPercent {
                        row(block, "\(Int(health.rounded()))%", color: PanelMetricColor.pink(for: colorScheme),
                            caption: power.cycleCount.map { "\($0) \(l10n.s.powerCycles)" })
                    }
                    if !editing, let battery = power.battery {
                        BatteryPackDetails(telemetry: battery, cycles: power.cycleCount)
                    }
                }
            }
        case .remaining:
            let strings = FeatureStrings.batteryTime(l10n.language)
            if let power, power.isCharging {
                if let minutes = power.battery?.timeToFullMinutes,
                   let value = BatteryTimeSupport.formatted(seconds: Double(minutes) * 60) {
                    row(block, value, color: green, caption: strings.systemEstimate, label: "Until full")
                }
            } else if let power, !power.externalConnected {
                let value = power.timeRemainingSeconds.flatMap(BatteryTimeSupport.formatted)
                row(block, value ?? "...", color: green,
                    caption: value == nil ? strings.calculating : strings.systemEstimate)
            }
        }
    }

    @ViewBuilder
    private func batteryUsageRow(editing: Bool) -> some View {
        if let power = snapshot.power, let charge = power.chargePercent {
            VStack(alignment: .leading, spacing: 6) {
                BatteryChargeHeadline(charge: charge, isCharging: power.isCharging,
                                      external: power.externalConnected, tint: chargeTint(charge))
                PanelBlockHideButton()
                if !batteryDetail, graphBattery {
                    PanelHistoryGraph(values: snapshot.batteryHistory, color: PanelMetricColor.green(for: colorScheme))
                }
                if !editing {
                    if batteryDetail || graphBattery { BatteryHistoryDisclosure() }
                    EnergyAppsBreakdown()
                }
            }
        }
    }

    private var peripheralBatteryRows: some View {
        VStack(alignment: .leading, spacing: 5) {
            PanelBlockHeader(title: l10n.s.monitorShowPeripheralBattery)
            let devices = PeripheralBatterySupport.sorted(snapshot.peripheralBatteries)
            ForEach(devices.prefix(batteryDetail ? devices.count : 5)) { device in
                HStack(spacing: 8) {
                    Image(systemName: peripheralIcon(for: device.kind))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    Text(device.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text("\(device.percent)%")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                }
            }
            let extra = max(0, devices.count - 5)
            if !batteryDetail, extra > 0 {
                Text("+\(extra)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func peripheralIcon(for kind: PeripheralBatteryKind) -> String {
        switch kind {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .audio: return "headphones"
        case .device: return "battery.100"
        }
    }

    private func chargeTint(_ charge: Int) -> Color {
        if charge < 20 { return PanelMetricColor.red(for: colorScheme) }
        if charge < 40 { return PanelMetricColor.yellow(for: colorScheme) }
        return PanelMetricColor.green(for: colorScheme)
    }

    private func adapterCaption(_ power: PowerReading) -> String {
        if let rated = power.adapterMaxWatts {
            return String(format: l10n.s.powerAdapterMaxFormat, MetricFormat.watts(rated))
        }
        return l10n.s.powerPluggedIn
    }

    private func row(_ block: Block, _ value: String, color: Color = .secondary, caption: String? = nil,
                     icon: String? = nil, label: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon ?? block.symbol)
                .font(.system(size: 11))
                .foregroundStyle(color)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(label ?? block.config?.title ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.primary.opacity(0.74))
                if let caption {
                    Text(caption)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .frame(minWidth: 44, alignment: .trailing)
            PanelBlockHideButton()
        }
    }
}

private struct EnergyAppsBreakdown: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var monitor = SystemMonitor.shared
    @AppStorage(DefaultsKey.monitorInterval) private var monitorInterval = 2
    @State private var expanded = false
    @State private var rows: [ProcessUsage] = []
    @State private var loading = false
    @State private var lastRefresh = Date.distantPast
    @State private var requestID = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Bento: polish — a native disclosure, like Battery history and
            // Battery specifications next to it.
            DisclosureGroup(isExpanded: Binding(get: { expanded }, set: setExpanded)) {
                Group {
                    if rows.isEmpty {
                        Text(loading ? l10n.s.breakdownMeasuring : l10n.s.energyAppsIdle)
                            .foregroundStyle(.tertiary)
                    } else {
                        SignificantEnergyRows(rows: rows)
                    }
                }
                .padding(.top, 4)
            } label: {
                Text(l10n.s.energyAppsTitle)
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .onReceive(monitor.$snapshot) { _ in
            guard expanded, !loading,
                  Date().timeIntervalSince(lastRefresh) >= max(5, Double(Defaults.sanitizedMonitorInterval(monitorInterval)))
            else { return }
            refresh()
        }
        .onDisappear {
            expanded = false
            requestID = UUID()
            rows = []
            loading = false
        }
    }

    private func setExpanded(_ value: Bool) {
        expanded = value
        requestID = UUID()
        if value {
            rows = ProcessUsageService.shared.cachedTop(.energy, limit: 15) ?? []
            refresh()
        } else {
            rows = []
        }
    }

    private func refresh() {
        lastRefresh = Date()
        loading = true
        let currentRequest = requestID
        let interval = Double(Defaults.sanitizedMonitorInterval(monitorInterval))
        DispatchQueue.global(qos: .utility).async {
            let result = ProcessUsageService.shared.top(.energy, limit: 15, sampleInterval: interval)
            DispatchQueue.main.async {
                guard expanded, requestID == currentRequest else { return }
                loading = false
                if !result.isEmpty || rows.isEmpty { rows = result }
            }
        }
    }
}

struct SignificantEnergyRows: View {
    let rows: [ProcessUsage]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows) { row in
                ProcessUsageRow(row: row,
                                value: String(format: "%.1f", locale: MetricFormat.locale, row.value),
                                iconSize: 14, leadingPadding: 16)
            }
        }
    }
}
