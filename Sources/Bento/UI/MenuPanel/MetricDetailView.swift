// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

enum MetricDetailKind: String, Equatable, Identifiable {
    case cpu, gpu, memory, network, disk, battery, power, fan, connectedDevices

    var id: String { rawValue }

    var panelSection: PanelSectionID {
        switch self {
        case .cpu, .gpu, .memory, .connectedDevices:
            return .system
        case .network:
            return .network
        case .disk:
            return .disk
        case .battery, .power:
            return .power
        case .fan:
            return .fanControl
        }
    }

    var symbolName: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "rectangle.connected.to.line.below"
        case .memory: return "memorychip"
        case .network: return "network"
        case .disk: return "internaldrive"
        case .battery: return "battery.100"
        case .power: return "powerplug.fill"
        case .fan: return "fanblades"
        case .connectedDevices: return "cable.connector"
        }
    }

    var monitorNeeds: SystemMonitorPanelNeeds {
        switch self {
        case .cpu:
            return SystemMonitorPanelNeeds(cpu: true, cpuTemperature: true)
        case .gpu:
            return SystemMonitorPanelNeeds(gpu: true, gpuTemperature: true)
        case .memory:
            return SystemMonitorPanelNeeds(memory: true)
        case .network:
            return SystemMonitorPanelNeeds(network: true)
        case .disk:
            return SystemMonitorPanelNeeds(disk: true)
        case .battery:
            if PowerSampler.hasInternalBattery {
                return SystemMonitorPanelNeeds(power: true,
                                               battery: true,
                                               peripheralBattery: true,
                                               batteryTemperature: true)
            }
            return SystemMonitorPanelNeeds(peripheralBattery: true)
        case .power:
            return SystemMonitorPanelNeeds(power: true)
        case .fan:
            return SystemMonitorPanelNeeds(fanSpeed: true)
        case .connectedDevices:
            return SystemMonitorPanelNeeds(connectedDevices: true)
        }
    }

    func title(_ s: Strings) -> String {
        switch self {
        case .cpu: return s.cpuLabel
        case .gpu: return s.gpuLabel
        case .memory: return s.memorySection
        case .network: return s.networkSection
        case .disk: return s.diskSection
        case .battery: return s.batteryLabel
        case .power: return s.powerSection
        case .fan: return FeatureStrings.fanControl.menuBarTitle
        case .connectedDevices: return FeatureStrings.connectedDevices.title
        }
    }

    var processKind: BreakdownKind? {
        switch self {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .memory: return .memory
        case .power: return .energy
        case .network: return .network
        case .disk, .battery, .fan, .connectedDevices: return nil
        }
    }
}

extension MenuBarMetric {
    var detailKind: MetricDetailKind {
        switch self {
        case .cpu, .cpuTemperature:
            return .cpu
        case .gpu, .gpuTemperature:
            return .gpu
        case .memory:
            return .memory
        case .network:
            return .network
        case .diskUsage, .diskActivity:
            return .disk
        case .battery, .batteryTemperature, .batteryTime, .peripheralBattery:
            return .battery
        case .power:
            return .power
        case .fanSpeed:
            return .fan
        case .connectedDevices:
            return .connectedDevices
        // Bento: refine — the glyph opens the Wi-Fi tab (see AppDelegate);
        // the network detail is the fallback when that tab is hidden.
        case .wifi:
            return .network
        }
    }
}

struct ActivityMonitorButton: View {
    @State private var isHovered = false

    var body: some View {
        Button {
            let fallback = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
            let url = NSWorkspace.shared
                .urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") ?? fallback
            NSWorkspace.shared.open(url)
        } label: {
            Image(systemName: "arrow.up.forward.app")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(isHovered ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(L10n.s.monitorOpenActivityMonitor)
        .accessibilityLabel(L10n.s.monitorOpenActivityMonitor)
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

struct MetricDetailView: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.localeDefault().rawValue
    @AppStorage(DefaultsKey.monitorInterval) private var monitorInterval = 2
    @AppStorage(DefaultsKey.networkSpeedUnit) private var speedUnit = NetworkSpeedUnit.bytes
    let kind: MetricDetailKind
    @State private var processRows: [ProcessUsage] = []
    @State private var processRowsLoading = false
    @State private var lastProcessRefresh = Date.distantPast
    @State private var refreshSerial = 0
    @State private var networkMonitoringActive = false
    private let processLimit = 15
    private let graphHeight: CGFloat = 38

    var body: some View {
        if kind == .battery, AppFeature.monitorPower.isAvailable, PowerSampler.hasInternalBattery {
            PowerSection(collapsible: false, batteryDetail: true)
        } else {
            metricContent
        }
    }

    private var metricContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            summaryCard
            detailCard
            if kind == .network {
                PanelSpeedTest { EmptyView() }.panelCard()
            }
            if kind.processKind != nil {
                processCard
            }
        }
        .onAppear {
            if kind == .network {
                startNetworkMonitoringIfNeeded()
            }
            refreshProcessRows(force: true, delay: 0.2)
        }
        .onChange(of: kind) { oldKind, newKind in
            if oldKind == .network, newKind != .network {
                stopNetworkMonitoringIfNeeded()
            } else if oldKind != .network, newKind == .network {
                startNetworkMonitoringIfNeeded()
            }
            refreshProcessRows(force: true, delay: 0.2)
        }
        .onReceive(monitor.$snapshot) { _ in refreshProcessRows(force: false) }
        .onDisappear {
            refreshSerial &+= 1
            processRows = []
            processRowsLoading = false
            stopNetworkMonitoringIfNeeded()
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: kind.symbolName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(summaryColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(primaryValue)
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(secondaryValue)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            graph
        }
        .panelCard()
    }

    @ViewBuilder
    private var graph: some View {
        switch kind {
        case .cpu:
            historyGraph(monitor.snapshot.cpuHistory)
        case .gpu:
            historyGraph(monitor.snapshot.gpuHistory)
        case .memory:
            historyGraph(MonitorMemoryMetric.current.history(in: monitor.snapshot))
        case .network:
            PanelHistoryGraph.network(monitor.snapshot, upload: PanelMetricColor.green(for: colorScheme),
                                      inBits: speedUnit == .bits, height: graphHeight)
        case .disk:
            PanelHistoryGraph.disk(monitor.snapshot, read: summaryColor,
                                   write: PanelMetricColor.pink(for: colorScheme), height: graphHeight)
        case .battery:
            if PowerSampler.hasInternalBattery { historyGraph(monitor.snapshot.batteryHistory) }
        case .power:
            PanelHistoryGraph.power(monitor.snapshot, color: summaryColor, height: graphHeight)
        case .fan, .connectedDevices:
            EmptyView()
        }
    }

    private func historyGraph(_ values: [Double]) -> some View {
        PanelHistoryGraph(values: values, color: summaryColor, height: graphHeight)
    }

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(detailRows) { row in
                detailRow(row)
            }
        }
        .panelCard()
    }

    private var processCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(processTitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                ActivityMonitorButton()
            }
            if processRows.isEmpty {
                Text(processRowsLoading ? L10n.s.breakdownMeasuring : emptyProcessText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(processRows) { row in
                    ProcessUsageRow(row: row, value: processValue(row))
                }
            }
        }
        .panelCard()
    }

    private var detailRows: [MetricDetailRow] {
        let snapshot = monitor.snapshot
        switch kind {
        case .cpu:
            return [
                row(L10n.s.usageSection, snapshot.cpuUsage.map(MetricFormat.percent) ?? L10n.s.networkMeasuring),
                row(L10n.s.temperatures, snapshot.cpuTemperature.map(formatTemperature) ?? L10n.s.monitorUnavailable),
                row(L10n.s.systemUptime, SystemSection.uptimeString()),
            ]
        case .gpu:
            return [
                row(L10n.s.usageSection, snapshot.gpuUsage.map(MetricFormat.percent) ?? L10n.s.networkMeasuring),
                row(L10n.s.temperatures, snapshot.gpuTemperature.map(formatTemperature) ?? L10n.s.monitorUnavailable),
            ]
        case .memory:
            let metric = MonitorMemoryMetric.current
            let memoryValue = metric.value(in: snapshot)
            let used = memoryValue.map(formatMemory) ?? L10n.s.networkMeasuring
            let total = snapshot.memoryTotal.map(formatMemory) ?? "-"
            var rows = [
                row(metric.title(in: L10n.s), "\(used) / \(total)"),
                row(L10n.s.memoryPressure, pressureText(snapshot.memoryPressure), showsPressure: true),
            ]
            if let compressed = snapshot.memoryCompressed {
                rows.append(row(L10n.s.memoryCompressed, formatMemory(compressed)))
            }
            if let cached = snapshot.memoryCached {
                rows.append(row(L10n.s.memoryCachedFiles, formatMemory(cached)))
            }
            if let swapUsed = snapshot.memorySwapUsed {
                rows.append(row(L10n.s.memorySwapUsed, formatMemory(swapUsed)))
            }
            return rows
        case .network:
            return [
                row(L10n.s.networkDownload,
                    snapshot.netDownBytesPerSec.map { MetricFormat.networkRate($0) } ?? L10n.s.networkMeasuring),
                row(L10n.s.networkUpload,
                    snapshot.netUpBytesPerSec.map { MetricFormat.networkRate($0) } ?? L10n.s.networkMeasuring),
                row(L10n.s.networkThisSession, sessionNetworkText(snapshot)),
            ]
        case .disk:
            guard let disk = primaryDisk(from: snapshot.disk) else {
                return [row(L10n.s.diskSection, L10n.s.diskNoDisks)]
            }
            let activity = diskActivity(from: snapshot.disk)
            var rows: [MetricDetailRow] = [
                row(disk.name, "\(MetricFormat.percent(disk.usedFraction)) \(L10n.s.diskUsed)"),
                row(L10n.s.diskAvailable, MetricFormat.diskBytes(disk.freeBytes)),
            ]
            if let purgeable = disk.purgeableBytes, purgeable >= 500_000_000 {
                rows.append(row(L10n.s.diskPurgeable, MetricFormat.diskBytes(purgeable)))
            }
            rows.append(contentsOf: [
                row(L10n.s.diskRead, activity.map { MetricFormat.bytesPerSec($0.read) } ?? L10n.s.networkMeasuring),
                row(L10n.s.diskWrite, activity.map { MetricFormat.bytesPerSec($0.write) } ?? L10n.s.networkMeasuring),
            ])
            return rows
        case .battery:
            let power = snapshot.power
            var rows: [MetricDetailRow] = []
            if PowerSampler.hasInternalBattery {
                rows.append(contentsOf: [
                    row(L10n.s.batteryCharge, power?.chargePercent.map { "\($0)%" } ?? L10n.s.networkMeasuring),
                    row(L10n.s.powerBattery, batteryFlowText(power)),
                    row(L10n.s.temperatures, snapshot.batteryTemperature.map(formatTemperature) ?? L10n.s.monitorUnavailable),
                    row(L10n.s.powerHealth, power?.healthPercent.map { "\(Int($0.rounded()))%" } ?? "-"),
                    row(L10n.s.powerCycles, power?.cycleCount.map(String.init) ?? "-"),
                ])
            }
            if snapshot.peripheralBatteries.isEmpty {
                rows.append(row(L10n.s.monitorShowPeripheralBattery,
                                L10n.s.peripheralBatteryNoDevices,
                                wrapsValue: true))
            } else {
                for device in PeripheralBatterySupport.sorted(snapshot.peripheralBatteries).prefix(5) {
                    rows.append(row(device.name, "\(device.percent)%"))
                }
            }
            return rows
        case .power:
            let power = snapshot.power
            var rows = [
                row(L10n.s.powerSystem, power?.systemWatts.map(MetricFormat.watts) ?? L10n.s.networkMeasuring),
                row(L10n.s.powerAdapter, adapterText(power)),
            ]
            if PowerSampler.hasInternalBattery {
                rows.append(row(L10n.s.powerBattery, batteryFlowText(power)))
                if let power, power.hasBattery,
                   !power.externalConnected, !power.isCharging {
                    let strings = FeatureStrings.batteryTime
                    rows.append(row(strings.title,
                                    power.timeRemainingSeconds.flatMap(BatteryTimeSupport.formatted)
                                        ?? strings.calculating))
                }
            }
            return rows
        case .fan:
            let strings = FeatureStrings.fanControl
            guard !snapshot.fanSpeeds.isEmpty else {
                return [row(strings.menuBarTitle, L10n.s.monitorUnavailable)]
            }
            return snapshot.fanSpeeds.enumerated().map { index, rpm in
                row(String(format: strings.fanNameFormat, index + 1),
                    String(format: strings.rpmFormat, Int(rpm.rounded())))
            }
        case .connectedDevices:
            let strings = FeatureStrings.connectedDevices
            guard !snapshot.connectedDevices.isEmpty else {
                return [row(strings.noDevices, "")]
            }
            return snapshot.connectedDevices.map { device in
                row(id: device.id,
                    device.name.isEmpty ? strings.unnamedDevice : device.name,
                    device.vendorName ?? "",
                    symbolName: "cable.connector")
            }
        }
    }

    private var primaryValue: String {
        let snapshot = monitor.snapshot
        switch kind {
        case .cpu:
            return snapshot.cpuUsage.map(MetricFormat.percent) ?? "-"
        case .gpu:
            return snapshot.gpuUsage.map(MetricFormat.percent) ?? "-"
        case .memory:
            let memoryValue = MonitorMemoryMetric.current.value(in: snapshot)
            guard let used = memoryValue, let total = snapshot.memoryTotal, total > 0 else { return "-" }
            return MetricFormat.percent(Double(used) / Double(total))
        case .network:
            return snapshot.netDownBytesPerSec.map { MetricFormat.networkRateCompact($0) } ?? "-"
        case .disk:
            return primaryDisk(from: snapshot.disk).map { MetricFormat.percent($0.usedFraction) } ?? "-"
        case .battery:
            if PowerSampler.hasInternalBattery {
                return snapshot.power?.chargePercent.map { "\($0)%" } ?? "-"
            }
            return PeripheralBatterySupport.sorted(snapshot.peripheralBatteries).first
                .map { "\($0.percent)%" } ?? "-"
        case .power:
            return snapshot.power?.systemWatts.map(MetricFormat.wattsCompact) ?? "-"
        case .fan:
            let strings = FeatureStrings.fanControl
            guard let rpm = snapshot.fanSpeeds.first else { return "-" }
            return String(format: strings.rpmFormat, Int(rpm.rounded()))
        case .connectedDevices:
            return "\(snapshot.connectedDevices.count)"
        }
    }

    private var secondaryValue: String {
        let snapshot = monitor.snapshot
        switch kind {
        case .cpu:
            return snapshot.cpuTemperature.map(formatTemperature) ?? L10n.s.temperatures
        case .gpu:
            return snapshot.gpuTemperature.map(formatTemperature) ?? L10n.s.temperatures
        case .memory:
            let memoryValue = MonitorMemoryMetric.current.value(in: snapshot)
            guard let used = memoryValue, let total = snapshot.memoryTotal else { return L10n.s.memoryPressure }
            return "\(formatMemory(used)) / \(formatMemory(total))"
        case .network:
            return "\(L10n.s.networkUpload) \(snapshot.netUpBytesPerSec.map { MetricFormat.networkRateCompact($0) } ?? "-")"
        case .disk:
            guard let disk = primaryDisk(from: snapshot.disk) else { return L10n.s.diskNoDisks }
            return "\(MetricFormat.diskBytes(disk.freeBytes)) \(L10n.s.diskAvailable)"
        case .battery:
            if PowerSampler.hasInternalBattery {
                return powerStateText(BatteryPowerSupport.state(
                    isCharging: snapshot.power?.isCharging ?? false,
                    externalConnected: snapshot.power?.externalConnected ?? false,
                    hasBattery: true))
            }
            return PeripheralBatterySupport.sorted(snapshot.peripheralBatteries).first?.name
                ?? L10n.s.peripheralBatteryNoDevices
        case .power:
            return powerSubtitle(snapshot.power)
        case .fan:
            let strings = FeatureStrings.fanControl
            return snapshot.fanSpeeds.isEmpty
                ? strings.menuBarTitle
                : String(format: strings.fanNameFormat, 1)
        case .connectedDevices:
            let count = snapshot.connectedDevices.count
            let strings = FeatureStrings.connectedDevices
            return strings.formattedCount(count)
        }
    }

    private var summaryColor: Color {
        switch kind {
        case .cpu, .network:
            return .accentColor
        case .gpu:
            return PanelMetricColor.cyan(for: colorScheme)
        case .memory:
            return PanelMetricColor.mint(for: colorScheme)
        case .disk:
            return PanelMetricColor.yellow(for: colorScheme)
        case .battery:
            return PanelMetricColor.green(for: colorScheme)
        case .power:
            return PanelMetricColor.orange(for: colorScheme)
        case .fan, .connectedDevices:
            return PanelMetricColor.cyan(for: colorScheme)
        }
    }

    private var emptyProcessText: String {
        switch kind {
        case .power: return L10n.s.energyAppsIdle
        case .network: return L10n.s.networkAppsIdle
        default: return L10n.s.breakdownMeasuring
        }
    }

    private var processTitle: String {
        switch kind {
        case .power: return L10n.s.energyAppsTitle
        case .network: return L10n.s.networkApps
        default: return L10n.s.usageSection
        }
    }

    @ViewBuilder
    private func detailRow(_ row: MetricDetailRow) -> some View {
        if row.wrapsValue {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(row.value)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: 8) {
                if let symbolName = row.symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                }
                Text(row.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if row.showsPressure, case .memory = kind {
                    PressureIndicator(pressure: monitor.snapshot.memoryPressure)
                } else {
                    Text(row.value)
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private func row(id: String? = nil,
                     _ title: String,
                     _ value: String,
                     showsPressure: Bool = false,
                     wrapsValue: Bool = false,
                     symbolName: String? = nil) -> MetricDetailRow {
        MetricDetailRow(id: id ?? title,
                        title: title,
                        value: value,
                        showsPressure: showsPressure,
                        wrapsValue: wrapsValue,
                        symbolName: symbolName)
    }

    private func refreshProcessRows(force: Bool, delay: TimeInterval = 0) {
        guard let processKind = kind.processKind else { return }
        if force {
            if let cached = ProcessUsageService.shared.cachedTop(processKind, limit: processLimit) {
                processRows = cached
                processRowsLoading = false
            } else {
                processRows = []
                processRowsLoading = true
            }
        }
        guard force || Date().timeIntervalSince(lastProcessRefresh) >= processKind.processRefreshInterval(
            configuredMonitorInterval: monitorInterval
        ) * 0.8
        else { return }

        refreshSerial &+= 1
        let serial = refreshSerial
        let sampleInterval = percentageSampleInterval
        let cpuPercentage = monitor.snapshot.cpuUsage.map { $0 * 100 }
        let gpuPercentage = monitor.snapshot.gpuUsage.map { $0 * 100 }
        let run = {
            guard self.refreshSerial == serial,
                  self.kind.processKind == processKind else { return }
            self.lastProcessRefresh = Date()
            self.processRowsLoading = self.processRows.isEmpty
            DispatchQueue.global(qos: .utility).async {
                let rows = ProcessUsageService.shared.top(processKind,
                                                          limit: processLimit,
                                                          sampleInterval: sampleInterval,
                                                          cpuPercentage: cpuPercentage,
                                                          gpuPercentage: gpuPercentage)
                let isWarmingUp = processKind == .network && ProcessUsageService.shared.networkMonitoringIsWarmingUp
                DispatchQueue.main.async {
                    guard self.refreshSerial == serial,
                          self.kind.processKind == processKind else { return }
                    self.processRowsLoading = rows.isEmpty && isWarmingUp
                    if !rows.isEmpty || self.processRows.isEmpty {
                        self.processRows = rows
                    }
                    if rows.isEmpty && isWarmingUp {
                        self.refreshProcessRows(force: true, delay: 1.0)
                    }
                }
            }
        }
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run)
        } else {
            run()
        }
    }

    private var percentageSampleInterval: TimeInterval {
        TimeInterval(Defaults.sanitizedMonitorInterval(monitorInterval))
    }

    private func startNetworkMonitoringIfNeeded() {
        guard !networkMonitoringActive else { return }
        networkMonitoringActive = true
        ProcessUsageService.shared.startNetworkMonitoring()
    }

    private func stopNetworkMonitoringIfNeeded() {
        guard networkMonitoringActive else { return }
        networkMonitoringActive = false
        ProcessUsageService.shared.stopNetworkMonitoring()
    }

    private func processValue(_ row: ProcessUsage) -> String {
        switch kind {
        case .memory:
            return formatMemory(UInt64(row.value))
        case .network:
            let down = row.networkDownBytesPerSec ?? 0
            let up = row.networkUpBytesPerSec ?? 0
            return "↓\(MetricFormat.networkRateCompact(down)) ↑\(MetricFormat.networkRateCompact(up))"
        default:
            return String(format: kind == .power ? "%.1f" : "%.1f%%",
                          locale: MetricFormat.locale, row.value)
        }
    }

    private func primaryDisk(from reading: DiskReading?) -> DiskDeviceReading? {
        guard let devices = reading?.devices, !devices.isEmpty else { return nil }
        return devices.first(where: { $0.isInternal }) ?? devices.first
    }

    private func diskActivity(from reading: DiskReading?) -> (read: Double, write: Double)? {
        let devices = reading?.uniqueIODevices ?? []
        guard !devices.isEmpty else { return nil }
        let readValues = devices.compactMap(\.readBytesPerSec)
        let writeValues = devices.compactMap(\.writeBytesPerSec)
        guard !readValues.isEmpty || !writeValues.isEmpty else { return nil }
        return (readValues.reduce(0, +), writeValues.reduce(0, +))
    }

    private func formatTemperature(_ celsius: Double) -> String {
        MetricFormat.temperature(celsius, unit: displayTemperatureUnit)
    }

    private var displayTemperatureUnit: TemperatureUnit {
        TemperatureUnit(rawValue: temperatureUnit) ?? .localeDefault()
    }

    private func formatMemory(_ bytes: UInt64) -> String {
        Self.memoryFormatter.string(fromByteCount: Int64(bytes))
    }

    private func pressureText(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: return L10n.s.pressureNormal
        case .warning: return L10n.s.pressureWarning
        case .critical: return L10n.s.pressureCritical
        case .unknown: return "-"
        }
    }

    private func sessionNetworkText(_ snapshot: SystemSnapshot) -> String {
        guard let down = snapshot.netTotalDown, let up = snapshot.netTotalUp else { return "-" }
        return "↓\(MetricFormat.bytes(down))  ↑\(MetricFormat.bytes(up))"
    }

    private func adapterText(_ power: PowerReading?) -> String {
        guard let power else { return "-" }
        if power.externalConnected, let adapter = power.adapterWatts {
            return MetricFormat.watts(adapter)
        }
        if power.externalConnected { return L10n.s.powerPluggedIn }
        return "-"
    }

    private func batteryFlowText(_ power: PowerReading?) -> String {
        guard let flow = power?.batteryWatts else { return "-" }
        let label = flow >= 0 ? L10n.s.powerCharging : L10n.s.powerOnBattery
        return "\(MetricFormat.watts(abs(flow))) · \(label)"
    }

    private func powerSubtitle(_ power: PowerReading?) -> String {
        guard let power else { return L10n.s.powerUnavailable }
        if power.externalConnected { return L10n.s.powerPluggedIn }
        if power.hasBattery { return L10n.s.powerOnBattery }
        return L10n.s.powerUnavailable
    }

    private func powerStateText(_ state: BatteryPowerSupport.State) -> String {
        switch state {
        case .charging: return L10n.s.powerCharging
        case .externalPower: return L10n.s.powerPluggedIn
        case .onBattery: return L10n.s.powerOnBattery
        case .unavailable: return L10n.s.powerUnavailable
        }
    }

    private static let memoryFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        return formatter
    }()
}

private struct MetricDetailRow: Identifiable {
    let id: String
    let title: String
    let value: String
    var showsPressure = false
    var wrapsValue = false
    var symbolName: String?
}
