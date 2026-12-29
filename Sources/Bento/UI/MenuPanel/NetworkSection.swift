// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The "Network" card: live download/upload speed, a history graph and the
/// totals moved this session.
struct NetworkSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var monitor = SystemMonitor.shared
    @StateObject private var addresses = NetworkAddressService()
    @Environment(\.colorScheme) private var colorScheme
    var collapsible = true
    @AppStorage(DefaultsKey.monitorGraphNetwork) private var showGraph = true
    @AppStorage(DefaultsKey.monitorNetApps) private var netApps = true
    @AppStorage(DefaultsKey.networkSpeedUnit) private var speedUnit = NetworkSpeedUnit.bytes
    @State private var appRows: [ProcessUsage]?
    @State private var lastAppRefresh = Date.distantPast
    @State private var appRefreshSerial = 0
    @State private var networkMonitoringActive = false
    private let appLimit = 6

    var body: some View {
        PanelSection(.network, title: l10n.s.networkSection, collapsible: collapsible,
                     supportsEditing: true, resetAction: Block.resetPanelDefaults) { editing in
            VStack(alignment: .leading, spacing: 10) {
                PanelBlockList<Block, _>(editing: editing) { block in
                    switch block {
                    case .speed: speedBlock(editing: editing)
                    case .apps: appUsageBlock
                    case .totals: totalsRow
                    case .addresses: NetworkAddressBlock(service: addresses)
                    case .test: PanelSpeedTest { PanelBlockHideButton() }
                    }
                }
            }
            .panelCard()
        }
        .onAppear {
            if netApps {
                startNetworkMonitoringIfNeeded()
            }
            refreshAppRows(force: true, delay: 0.2)
        }
        .onReceive(monitor.$snapshot) { _ in
            refreshAppRows(force: false, delay: 0.2)
        }
        .onChange(of: netApps) { _, visible in
            if visible {
                startNetworkMonitoringIfNeeded()
                refreshAppRows(force: true, delay: 0.2)
            } else {
                appRefreshSerial &+= 1
                appRows = nil
                stopNetworkMonitoringIfNeeded()
            }
        }
        .onDisappear {
            appRefreshSerial &+= 1
            appRows = nil
            stopNetworkMonitoringIfNeeded()
        }
        // Bento: livefix — the speed, graph and totals sample while shown.
        .holdsMonitorNeeds(SystemMonitorPanelNeeds(network: true))
    }

    enum Block: String, PanelBlock {
        case speed, apps, totals, addresses, test

        static let section = PanelSectionID.network
        static let orderKey = DefaultsKey.panelNetworkOrder

        var visibleKey: String {
            switch self {
            case .speed: return DefaultsKey.monitorNetSpeed
            case .apps: return DefaultsKey.monitorNetApps
            case .totals: return DefaultsKey.monitorNetTotals
            case .addresses: return DefaultsKey.monitorNetAddresses
            case .test: return DefaultsKey.monitorNetTest
            }
        }

        var symbol: String {
            switch self {
            case .speed: return "arrow.down"
            case .apps: return "list.bullet.rectangle"
            case .totals: return "sum"
            case .addresses: return "network"
            case .test: return "gauge.with.dots.needle.67percent"
            }
        }
    }

    private var appUsageBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelBlockHeader(title: l10n.s.networkApps, isQuiet: true)
            if let appRows, !appRows.isEmpty {
                ForEach(appRows) { row in
                    ProcessUsageRow(row: row,
                                    value: networkValue(row),
                                    iconSize: 14)
                }
            } else {
                HStack(spacing: 6) {
                    if appRows == nil {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(PanelSectionID.network.accent)
                    }
                    Text(appRows == nil ? l10n.s.breakdownMeasuring : l10n.s.networkAppsIdle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 16)
                .transition(.opacity)
            }
        }
    }

    private func speedBlock(editing: Bool) -> some View {
        let upload = PanelMetricColor.green(for: colorScheme)
        return VStack(alignment: .leading, spacing: 10) {
            if editing {
                HStack {
                    Spacer(minLength: 0)
                    PanelBlockHideButton()
                }
            }
            HStack(spacing: 10) {
                PanelRate(icon: "arrow.down", label: l10n.s.networkDownload,
                          value: rate(monitor.snapshot.netDownBytesPerSec), color: .accentColor)
                Divider().frame(height: 28)
                PanelRate(icon: "arrow.up", label: l10n.s.networkUpload,
                          value: rate(monitor.snapshot.netUpBytesPerSec), color: upload)
                speedUnitToggle
            }
            if showGraph {
                PanelHistoryGraph.network(monitor.snapshot, upload: upload, inBits: speedInBits)
            }
        }
    }

    private func rate(_ bytesPerSecond: Double?) -> String? {
        bytesPerSecond.map { MetricFormat.networkRate($0, inBits: speedInBits) }
    }

    private var speedInBits: Bool { speedUnit == .bits }

    /// Flips every live network speed (panel, menu bar, island) between
    /// bits and bytes per second. The label shows the unit in use. Its
    /// symbol alone would not tell VoiceOver or a hover what it changes.
    private var speedUnitToggle: some View {
        let title = FeatureStrings.monitorLayout(l10n.language).networkSpeedUnit
        let symbol = speedInBits ? "bit/s" : "B/s"
        return Button {
            speedUnit = speedInBits ? .bytes : .bits
        } label: {
            Text(symbol)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.10))
                )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("\(title) · \(speedInBits ? "bit/s → B/s" : "B/s → bit/s")")
        .accessibilityLabel(title)
        .accessibilityValue(symbol)
    }

    private var totalsRow: some View {
        HStack(spacing: 6) {
            Text(l10n.s.networkThisSession)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer()
            if let down = monitor.snapshot.netTotalDown, let up = monitor.snapshot.netTotalUp {
                Text("↓\(MetricFormat.bytes(down))  ↑\(MetricFormat.bytes(up))")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            PanelBlockHideButton()
        }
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

    private func refreshAppRows(force: Bool, delay: TimeInterval = 0) {
        guard netApps else { return }
        if force {
            appRows = ProcessUsageService.shared.cachedTop(.network, limit: appLimit)
        }
        guard force || Date().timeIntervalSince(lastAppRefresh) > 2 else { return }
        lastAppRefresh = Date()

        appRefreshSerial &+= 1
        let serial = appRefreshSerial
        let run = {
            guard self.appRefreshSerial == serial, self.netApps else { return }
            DispatchQueue.global(qos: .utility).async {
                let rows = ProcessUsageService.shared.topNetworkSample(limit: appLimit)
                DispatchQueue.main.async {
                    guard self.appRefreshSerial == serial, self.netApps else { return }
                    if let rows {
                        self.appRows = rows
                    } else {
                        self.refreshAppRows(force: true, delay: 1.0)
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

    private func networkValue(_ row: ProcessUsage) -> String {
        let down = row.networkDownBytesPerSec ?? 0
        let up = row.networkUpBytesPerSec ?? 0
        return "↓\(MetricFormat.networkRateCompact(down, inBits: speedInBits)) ↑\(MetricFormat.networkRateCompact(up, inBits: speedInBits))"
    }
}

/// The local address block. Nothing here leaves the machine.
private struct NetworkAddressBlock: View {
    @ObservedObject var service: NetworkAddressService
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(l10n.s.networkLocalIP)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer()
            // Nothing connected: the value is left out, like the totals block.
            if !service.localAddresses.isEmpty {
                Text(service.localAddresses.joined(separator: "\n"))
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            PanelBlockHideButton()
        }
        // The interfaces are read only while this line is on screen: a
        // hidden block or a collapsed card costs nothing per snapshot.
        .onAppear { service.refreshLocalAddresses() }
        .onReceive(SystemMonitor.shared.$snapshot) { _ in service.refreshLocalAddresses() }
        .onDisappear { service.cancel() }
    }
}
