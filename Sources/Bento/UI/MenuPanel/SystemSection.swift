// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Which per-app breakdown is expanded in the System section.
enum BreakdownKind {
    case cpu, gpu, memory, energy, network

    func processRefreshInterval(configuredMonitorInterval: Int) -> TimeInterval {
        switch self {
        case .energy: return 5
        case .cpu, .gpu:
            return TimeInterval(Defaults.sanitizedMonitorInterval(configuredMonitorInterval))
        case .memory, .network:
            return 4
        }
    }
}

/// The "System" section of the panel: component temperatures, hardware usage
/// and memory pressure, only the readings that matter, presented cleanly.
/// Tapping CPU, GPU or Memory expands the top consumers of that resource;
/// CPU also shows the load of each core.
struct SystemSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var monitor = SystemMonitor.shared
    @Environment(\.colorScheme) private var colorScheme
    var collapsible = true
    let showConnectedDevices: () -> Void
    @State private var expanded: BreakdownKind?
    @State private var cpuAppsExpanded = true
    @State private var breakdownRows: [ProcessUsage] = []
    @State private var breakdownIsLoading = false
    @State private var lastBreakdownRefresh = Date.distantPast
    private let breakdownLimit = 15
    @AppStorage(DefaultsKey.monitorInterval) private var monitorInterval = 2
    @AppStorage(DefaultsKey.monitorGraphCPU) private var graphCPU = true
    @AppStorage(DefaultsKey.monitorGraphGPU) private var graphGPU = true
    @AppStorage(DefaultsKey.monitorGraphMemory) private var graphMemory = true
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.localeDefault()
    @AppStorage(DefaultsKey.monitorSysCPUCores) private var sysCPUCores = true

    var body: some View {
        PanelSection(.system, title: l10n.s.systemSection, collapsible: collapsible,
                     supportsEditing: true, resetAction: Block.resetPanelDefaults) { editing in
            VStack(alignment: .leading, spacing: 10) {
                PanelBlockList<Block, _>(editing: editing) { block in
                    switch block {
                    case .temps: temperatureGrid
                    case .usage: usageRows(editing: editing)
                    case .memory: memoryRows
                    case .uptime: uptimeRow
                    case .connectedDevices: connectedDevicesRow
                    }
                }
            }
            .panelCard()
        }
        .onReceive(monitor.$snapshot) { _ in
            guard let kind = expanded,
                  Date().timeIntervalSince(lastBreakdownRefresh) >= kind.processRefreshInterval(
                      configuredMonitorInterval: monitorInterval
                  ) * 0.8
            else { return }
            refreshBreakdown()
        }
        .onDisappear {
            expanded = nil
            breakdownRows = []
            breakdownIsLoading = false
        }
        // Bento: livefix — same lease as Network and Disk.
        .holdsMonitorNeeds(SystemMonitorPanelNeeds(system: true))
    }

    /// The hub decides per metric: one that is off there leaves the card entirely, also while editing.
    /// Alert rules live in Settings only, so the panel doesn't present the same controls twice.
    enum Block: String, PanelBlock {
        case temps, usage, memory, uptime, connectedDevices

        static let section = PanelSectionID.system
        static let orderKey = DefaultsKey.panelSystemOrder
        static let extraKeys = [DefaultsKey.monitorSysGPU, DefaultsKey.monitorSysCPUCores]

        var visibleKey: String {
            switch self {
            case .temps: return DefaultsKey.monitorSysTemps
            case .usage: return DefaultsKey.monitorSysCPU
            case .memory: return DefaultsKey.monitorSysMemory
            case .uptime: return DefaultsKey.monitorSysUptime
            case .connectedDevices: return DefaultsKey.monitorSysConnectedDevices
            }
        }

        var symbol: String {
            switch self {
            case .temps: return "thermometer.medium"
            case .usage: return "cpu"
            case .memory: return "memorychip.fill"
            case .uptime: return "clock"
            case .connectedDevices: return "cable.connector"
            }
        }

        /// CPU and GPU are hidden one at a time, so their part goes when both are.
        var isAvailable: Bool {
            self == .usage ? !Meter.available.isEmpty : config?.isAvailable == true
        }

        func isShown(editing: Bool) -> Bool {
            self == .usage ? editing || Meter.available.contains(where: \.visibility.wrappedValue)
                : visibility.wrappedValue
        }
    }

    enum Meter: CaseIterable {
        case cpu, gpu

        static var available: [Meter] { allCases.filter(\.feature.isAvailable) }

        var feature: AppFeature { self == .cpu ? .monitorCPU : .monitorGPU }
        var kind: BreakdownKind { self == .cpu ? .cpu : .gpu }
        var label: String { self == .cpu ? L10n.shared.s.cpuLabel : L10n.shared.s.gpuLabel }
        var symbol: String { self == .cpu ? "cpu" : "memorychip" }
        var visibility: Binding<Bool> {
            .saved(self == .cpu ? DefaultsKey.monitorSysCPU : DefaultsKey.monitorSysGPU, default: true)
        }
    }

    // MARK: Connected devices

    private var connectedDevicesRow: some View {
        let strings = FeatureStrings.connectedDevices(l10n.language)
        let count = monitor.snapshot.connectedDevices.count
        return PanelBlockButton(action: showConnectedDevices) {
            HStack(spacing: 8) {
                Label(strings.title, systemImage: "cable.connector")
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(strings.formattedCount(count))
                PanelChevron()
                PanelBlockHideButton()
            }
        }
    }

    // MARK: Per-app breakdown

    private func toggleBreakdown(_ kind: BreakdownKind) {
        if expanded == kind {
            expanded = nil
            breakdownRows = []
            breakdownIsLoading = false
        } else {
            expanded = kind
            breakdownRows = ProcessUsageService.shared.cachedTop(kind, limit: breakdownLimit) ?? []
            refreshBreakdown()
        }
    }

    /// Opening the folded CPU apps list starts from the same recent reading
    /// expanding a row does, not from rows kept while it was folded.
    private func toggleCPUApps() {
        cpuAppsExpanded.toggle()
        if cpuAppsExpanded {
            breakdownRows = ProcessUsageService.shared.cachedTop(.cpu, limit: breakdownLimit) ?? []
        }
        refreshBreakdown()
    }

    private func refreshBreakdown() {
        guard let kind = expanded, kind != .cpu || !sysCPUCores || cpuAppsExpanded else { return }
        lastBreakdownRefresh = Date()
        breakdownIsLoading = breakdownRows.isEmpty
        let sampleInterval = percentageSampleInterval
        let cpuPercentage = monitor.snapshot.cpuUsage.map { $0 * 100 }
        let gpuPercentage = monitor.snapshot.gpuUsage.map { $0 * 100 }
        DispatchQueue.global(qos: .utility).async {
            let rows = ProcessUsageService.shared.top(kind,
                                                      limit: breakdownLimit,
                                                      sampleInterval: sampleInterval,
                                                      cpuPercentage: cpuPercentage,
                                                      gpuPercentage: gpuPercentage)
            DispatchQueue.main.async {
                guard expanded == kind else { return }
                breakdownIsLoading = false
                if !rows.isEmpty || breakdownRows.isEmpty {
                    breakdownRows = rows
                }
            }
        }
    }

    private var percentageSampleInterval: TimeInterval {
        TimeInterval(Defaults.sanitizedMonitorInterval(monitorInterval))
    }

    @ViewBuilder
    private func breakdownList(for kind: BreakdownKind) -> some View {
        if expanded == kind {
            VStack(alignment: .leading, spacing: 4) {
                if breakdownRows.isEmpty {
                    Text(breakdownIsLoading ? l10n.s.breakdownMeasuring : emptyBreakdownText(for: kind))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 38)
                } else {
                    ForEach(breakdownRows) { row in
                        ProcessUsageRow(row: row,
                                        value: breakdownValue(row, for: kind),
                                        iconSize: 14,
                                        leadingPadding: 38)
                    }
                }
            }
        }
    }

    private func emptyBreakdownText(for kind: BreakdownKind) -> String {
        kind == .energy ? l10n.s.energyAppsIdle : l10n.s.breakdownMeasuring
    }

    private func breakdownValue(_ row: ProcessUsage, for kind: BreakdownKind) -> String {
        if kind == .memory { return formatMemory(UInt64(row.value)) }
        return String(format: kind == .energy ? "%.1f" : "%.1f%%", locale: MetricFormat.locale, row.value)
    }

    // MARK: Temperatures

    private var temperatureGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelBlockHeader(title: l10n.s.temperatures)
            HStack(spacing: 8) {
                ForEach(Meter.available, id: \.self) { meter in
                    temperatureCell(meter, meter == .cpu ? monitor.snapshot.cpuTemperature
                                        : monitor.snapshot.gpuTemperature)
                }
            }
            if monitor.snapshot.cpuTemperature == nil,
               monitor.snapshot.gpuTemperature == nil {
                Text(l10n.s.monitorUnavailable)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func temperatureCell(_ meter: Meter, _ value: Double?) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: meter.symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(PanelSectionID.system.accent) // Bento: final
                Text(meter.label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Text(value.map { MetricFormat.temperature($0, unit: temperatureUnit) } ?? "-")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(LinearGradient(colors: [PanelSectionID.system.accent.opacity(0.12),
                                              PanelSectionID.system.accent.opacity(0.03)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
    }

    // MARK: Hardware usage

    private func usageRows(editing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                PanelBlockTitle(text: l10n.s.usageSection)
                Spacer(minLength: 0)
                if !editing {
                    ActivityMonitorButton()
                }
            }
            ForEach(Meter.available, id: \.self) { meter in
                if meter.visibility.wrappedValue {
                    usageRow(meter)
                        .environment(\.panelBlockHide, editing ? meter.visibility : nil)
                    if meter == .cpu ? graphCPU : graphGPU {
                        PanelHistoryGraph(values: meter == .cpu ? monitor.snapshot.cpuHistory
                                              : monitor.snapshot.gpuHistory,
                                          color: meter == .cpu ? .accentColor : PanelMetricColor.cyan(for: colorScheme))
                    }
                    if meter == .cpu, sysCPUCores {
                        cpuCoresAndApps
                    } else {
                        breakdownList(for: meter.kind)
                    }
                } else if editing {
                    PanelHiddenItemRow(title: meter.label, systemImage: meter.symbol, isVisible: meter.visibility)
                }
            }
        }
    }

    /// The apps list folds only under the per-core bars; without them CPU
    /// expands straight to its apps, like GPU and Memory.
    @ViewBuilder
    private var cpuCoresAndApps: some View {
        if expanded == .cpu {
            if !monitor.snapshot.cpuCoreUsage.isEmpty {
                CPUCoreMatrix(usage: monitor.snapshot.cpuCoreUsage)
            }
            Button(action: toggleCPUApps) {
                HStack(spacing: 8) {
                    PanelChevron(isOpen: cpuAppsExpanded)
                    PanelBlockTitle(text: FeatureStrings.cpuCores(l10n.language).apps)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if cpuAppsExpanded { breakdownList(for: .cpu) }
        }
    }

    private func usageRow(_ meter: Meter) -> some View {
        let fraction = meter == .cpu ? monitor.snapshot.cpuUsage : monitor.snapshot.gpuUsage
        return PanelBlockButton { toggleBreakdown(meter.kind) } label: {
            HStack(spacing: 8) {
                PanelChevron(isOpen: expanded == meter.kind)
                Text(meter.label)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 52, alignment: .leading)
                UsageBar(fraction: fraction ?? 0)
                Text(fraction.map { String(format: "%.0f%%", locale: MetricFormat.locale, $0 * 100) } ?? "-")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
                PanelBlockHideButton()
            }
        }
    }

    // MARK: Uptime

    private var uptimeRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "clock")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text("\(l10n.s.systemUptime) \(Self.uptimeString())")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            PanelBlockHideButton()
        }
    }

    static func uptimeString() -> String {
        let total = SystemInfo.wallClockUptimeSeconds() ?? Int(ProcessInfo.processInfo.systemUptime)
        return MetricFormat.uptime(total)
    }

    // MARK: Memory

    private static let memoryFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        return formatter
    }()

    private var memoryRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelBlockHeader(title: l10n.s.memorySection)
            PanelBlockButton { toggleBreakdown(.memory) } label: { memoryRow }
            memorySecondaryRow(l10n.s.memoryCompressed, monitor.snapshot.memoryCompressed)
            memorySecondaryRow(l10n.s.memoryCachedFiles, monitor.snapshot.memoryCached)
            memorySecondaryRow(l10n.s.memorySwapUsed, monitor.snapshot.memorySwapUsed)
            if graphMemory {
                PanelHistoryGraph(values: MonitorMemoryMetric.current.history(in: monitor.snapshot),
                                  color: PanelMetricColor.mint(for: colorScheme))
            }
            breakdownList(for: .memory)
        }
    }

    private var memoryRow: some View {
        HStack(spacing: 8) {
            PanelChevron(isOpen: expanded == .memory)
            Text(l10n.s.memoryPressure)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            PressureIndicator(pressure: monitor.snapshot.memoryPressure)
            Spacer()
            let memoryValue = MonitorMemoryMetric.current.value(in: monitor.snapshot)
            if let used = memoryValue, let total = monitor.snapshot.memoryTotal {
                memoryText("\(formatMemory(used)) / \(formatMemory(total))")
            }
        }
    }

    @ViewBuilder
    private func memorySecondaryRow(_ title: String, _ bytes: UInt64?) -> some View {
        if let bytes {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                memoryText(formatMemory(bytes))
            }
            .padding(.leading, 16)
        }
    }

    private func memoryText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }

    private func formatMemory(_ bytes: UInt64) -> String {
        Self.memoryFormatter.string(fromByteCount: Int64(bytes))
    }
}

/// Thin capacity bar for CPU/GPU usage.
struct UsageBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let fraction: Double
    var tint: Color? = nil

    // Bento: pin — a gradient fill that springs to each new reading.
    var body: some View {
        PanelLevelBar(fraction: fraction, colors: tint.map { [$0] } ?? barColors)
    }

    /// Bento: final — the System tab's teal while there is headroom.
    private var barColors: [Color] {
        fraction < 0.6 ? [PanelSectionID.system.accent, PanelSectionID.network.accent] : [barColor]
    }

    private var barColor: Color {
        switch fraction {
        case ..<0.6: return .accentColor
        case ..<0.85: return PanelMetricColor.yellow(for: colorScheme)
        default: return PanelMetricColor.red(for: colorScheme)
        }
    }
}

/// Traffic-light pill for memory pressure: green = normal, yellow = caution,
/// red = critical.
struct PressureIndicator: View {
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var colorScheme
    let pressure: MemoryPressure

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.6), radius: 2)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.13)))
    }

    private var color: Color {
        switch pressure {
        case .normal: return PanelMetricColor.green(for: colorScheme)
        case .warning: return PanelMetricColor.yellow(for: colorScheme)
        case .critical: return PanelMetricColor.red(for: colorScheme)
        case .unknown: return .secondary
        }
    }

    private var label: String {
        switch pressure {
        case .normal: return l10n.s.pressureNormal
        case .warning: return l10n.s.pressureWarning
        case .critical: return l10n.s.pressureCritical
        case .unknown: return "-"
        }
    }
}
