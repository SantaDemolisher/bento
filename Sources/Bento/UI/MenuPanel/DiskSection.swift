// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

struct DiskSection: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @ObservedObject private var protection = DiskProtectionService.shared
    @Environment(\.colorScheme) private var colorScheme
    var collapsible = true
    @AppStorage(DefaultsKey.monitorGraphDisk) private var showGraph = true
    @AppStorage(DefaultsKey.monitorDiskUsage) private var diskUsage = true
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.localeDefault()
    @State private var selectedDiskID: String?

    enum Block: String, PanelBlock {
        case usage, activity, smart, protection, tools

        static let section = PanelSectionID.disk
        static let orderKey = DefaultsKey.panelDiskOrder

        /// One row for each case.
        private var row: (visibleKey: String, symbol: String) {
            switch self {
            case .usage: (DefaultsKey.monitorDiskUsage, "internaldrive")
            case .activity: (DefaultsKey.monitorDiskActivity, "arrow.up.arrow.down")
            case .smart: (DefaultsKey.monitorDiskSMART, "checkmark.shield")
            case .protection: (DefaultsKey.monitorDiskProtection, "eject")
            case .tools: (DefaultsKey.monitorDiskTools, "folder.badge.gearshape")
            }
        }

        var visibleKey: String { row.visibleKey }
        var symbol: String { row.symbol }
    }

    var body: some View {
        PanelSection(.disk, title: L10n.s.diskSection, collapsible: collapsible,
                     supportsEditing: true, resetAction: Block.resetPanelDefaults) { editing in
            VStack(alignment: .leading, spacing: 10) {
                if disks.isEmpty {
                    Text(L10n.s.diskNoDisks)
                        .typeset(10.5, .tertiary)
                } else {
                    diskSelector
                    if let selected = selectedDisk {
                        PanelBlockList<Block, _>(editing: editing, dividesFirst: true) { block in
                            VStack(alignment: .leading, spacing: block == .protection || block == .tools ? 7 : 8) {
                                PanelBlockHeader(title: block.config?.title ?? "", isQuiet: true)
                                switch block {
                                case .usage: usageBlock(selected)
                                case .activity: activityBlock(selected)
                                case .smart: smartBlock(selected)
                                case .protection: protectionBlock(selected)
                                case .tools: toolsBlock(selected)
                                }
                            }
                        }
                    }
                }
            }
            .panelCard()
            .onAppear(perform: ensureSelectedDisk)
            .onChange(of: disks.map(\.id)) { _, _ in ensureSelectedDisk() }
        }
        // Bento: livefix — volumes and activity sample while shown.
        .holdsMonitorNeeds(SystemMonitorPanelNeeds(disk: true))
    }

    private var disks: [DiskDeviceReading] {
        monitor.snapshot.disk?.devices ?? []
    }

    private var selectedDisk: DiskDeviceReading? {
        if let selectedDiskID,
           let disk = disks.first(where: { $0.id == selectedDiskID }) {
            return disk
        }
        return disks.first
    }

    private var ejectableDisks: [DiskDeviceReading] {
        var seen = Set<String>()
        return disks.filter { disk in
            guard disk.canEject, let id = disk.ejectBSDName else { return false }
            guard !protection.isExcluded(disk: disk) else { return false }
            return seen.insert(id).inserted
        }
    }

    private func ensureSelectedDisk() {
        guard !disks.isEmpty else {
            selectedDiskID = nil
            return
        }
        if selectedDiskID == nil || !disks.contains(where: { $0.id == selectedDiskID }) {
            selectedDiskID = disks.first?.id
        }
    }

    @ViewBuilder
    private var diskSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Select disk")
                .typeset(10, .medium, .tertiary)
            LazyVGrid(columns: diskSelectorColumns, alignment: .leading, spacing: 6) {
                ForEach(disks) { disk in
                    diskSelectorButton(for: disk)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var diskSelectorColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 96, maximum: 138), spacing: 6, alignment: .leading)]
    }

    private func diskSelectorButton(for disk: DiskDeviceReading) -> some View {
        HStack(spacing: 0) {
            Button {
                selectedDiskID = disk.id
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: disk.isInternal ? "internaldrive" : "externaldrive")
                        .font(.system(size: 10, weight: .semibold))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(disk.name)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(MetricFormat.percent(disk.usedFraction)) \(L10n.s.diskUsed)")
                            .typeset(9, .secondary, lines: 1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .padding(.trailing, disk.canEject ? 2 : 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if disk.canEject {
                DiskSelectorEjectButton(state: protection.state(for: disk),
                                        idleHelp: L10n.s.diskEject,
                                        busyHelp: L10n.s.diskEjecting,
                                        readyHelp: L10n.s.diskReadyToRemove,
                                        failedHelp: L10n.s.diskEjectFailed) {
                    protection.eject(disk)
                }
                .padding(.trailing, 5)
            }
        }
        .background(selectorBackground(for: disk))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func selectorBackground(for disk: DiskDeviceReading) -> some ShapeStyle {
        disk.id == selectedDisk?.id ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06)
    }

    @ViewBuilder
    private func usageBlock(_ disk: DiskDeviceReading) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            diskTitleRow(disk)
            DiskUsageBar(fraction: disk.usedFraction)
            HStack(spacing: 6) {
                Text("\(MetricFormat.percent(disk.usedFraction)) \(L10n.s.diskUsed)")
                Spacer()
                Text("\(MetricFormat.diskBytes(disk.freeBytes)) \(L10n.s.diskAvailable)")
            }
            .typeset(10.5, .medium, .secondary)
            .monospacedDigit()
            HStack(spacing: 6) {
                Text("\(MetricFormat.diskBytes(disk.usedBytes)) / \(MetricFormat.diskBytes(disk.totalBytes))")
                if let purgeable = disk.purgeableBytes, purgeable >= 500_000_000 {
                    Spacer()
                    Text("\(MetricFormat.diskBytes(purgeable)) \(L10n.s.diskPurgeable)")
                }
            }
            .typeset(10, .tertiary)
            .monospacedDigit()
        }
    }

    @ViewBuilder
    private func activityBlock(_ disk: DiskDeviceReading) -> some View {
        HStack(spacing: 10) {
            PanelRate(icon: "arrow.down", label: L10n.s.diskRead,
                      value: disk.readBytesPerSec.map { MetricFormat.bytesPerSec($0) }, color: .accentColor)
            Divider().frame(height: 28)
            PanelRate(icon: "arrow.up", label: L10n.s.diskWrite,
                      value: disk.writeBytesPerSec.map { MetricFormat.bytesPerSec($0) },
                      color: PanelMetricColor.pink(for: colorScheme))
        }
        if showGraph {
            PanelHistoryGraph.disk(monitor.snapshot, write: PanelMetricColor.pink(for: colorScheme))
        }
        HStack(spacing: 6) {
            Text(L10n.s.networkThisSession)
                .typeset(10, .tertiary)
            Spacer()
            Text("↓ \(MetricFormat.diskBytes(disk.totalReadBytes ?? 0))  ↑ \(MetricFormat.diskBytes(disk.totalWrittenBytes ?? 0))")
                .typeset(10.5, .medium, .secondary)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private func smartBlock(_ disk: DiskDeviceReading) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            diskTitleRow(disk, showsTags: !diskUsage)
            if let smart = disk.smart {
                smartRows(smart)
            } else {
                Text("SMART unavailable for this disk")
                    .typeset(10.5, .tertiary)
            }
        }
    }

    @ViewBuilder
    private func smartRows(_ smart: DiskSMARTReading) -> some View {
        if let status = smart.status {
            smartRow("Status", status)
        }
        if let written = smart.totalWrittenBytes {
            smartRow("Total written", MetricFormat.diskBytesPrecise(written))
        }
        if let read = smart.totalReadBytes {
            smartRow("Total read", MetricFormat.diskBytesPrecise(read))
        }
        if let temp = smart.temperatureCelsius {
            smartRow("Temperature", MetricFormat.temperature(temp, unit: temperatureUnit))
        }
        if let health = smart.healthPercent {
            smartRow("Health", "\(health)%")
        }
        if let cycles = smart.powerCycles {
            smartRow("Power cycles", "\(cycles)")
        }
        if let hours = smart.powerOnHours {
            smartRow("Power on hours", "\(hours)")
        }
    }

    private func smartRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .typeset(10.5, .secondary)
            Spacer()
            Text(value)
                .typeset(10.5, .semibold, .primary)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private func protectionBlock(_ disk: DiskDeviceReading) -> some View {
        HStack(spacing: 7) {
            Button {
                protection.eject(disk)
            } label: {
                Label(L10n.s.diskEject, systemImage: "eject.fill")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!disk.canEject || protection.state(for: disk) == .ejecting)

            Button {
                protection.ejectAll(disks)
            } label: {
                Label("Eject all", systemImage: "eject.fill")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(ejectableDisks.isEmpty)
        }
        Text(disk.canEject ? ejectCaption(for: disk) : L10n.s.diskNoExternal)
            .typeset(9.5, disk.canEject ? ejectCaptionColor(for: disk) : .secondary, lines: 2)
    }

    private func ejectCaption(for disk: DiskDeviceReading) -> String {
        switch protection.state(for: disk) {
        case .ejecting: return L10n.s.diskEjecting
        case .ready: return L10n.s.diskReadyToRemove
        case .failed: return L10n.s.diskEjectFailed
        case .none: return "Eject before unplugging."
        }
    }

    private func ejectCaptionColor(for disk: DiskDeviceReading) -> Color {
        switch protection.state(for: disk) {
        case .ready: return PanelMetricColor.green(for: colorScheme)
        case .failed: return PanelMetricColor.red(for: colorScheme)
        default: return .secondary
        }
    }

    @ViewBuilder
    private func toolsBlock(_ disk: DiskDeviceReading) -> some View {
        HStack(spacing: 8) {
            Text(disk.name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: disk.mountPath))
            } label: {
                Label("Open", systemImage: "folder")
                    .font(.system(size: 10.5))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        Button {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Storage-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        } label: {
            Label("Storage", systemImage: "gearshape")
                .font(.system(size: 10.5, weight: .medium))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func diskTitleRow(_ disk: DiskDeviceReading, showsTags: Bool = true) -> some View {
        HStack(spacing: 6) {
            Image(systemName: disk.isInternal ? "internaldrive" : "externaldrive")
                .typeset(10, .semibold, .secondary)
            Text(disk.name)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if showsTags {
                if let fileSystem = disk.fileSystem {
                    titleTag(fileSystem)
                }
                titleTag(disk.isInternal ? "Internal" : "External")
            }
        }
    }

    private func titleTag(_ text: String) -> some View {
        Text(text)
            .typeset(9, .medium, .secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
}

private struct DiskSelectorEjectButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let state: DiskEjectState?
    let idleHelp: String
    let busyHelp: String
    let readyHelp: String
    let failedHelp: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            icon
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(hovering && !busy ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    @ViewBuilder
    private var icon: some View {
        switch state {
        case .ejecting:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.55)
        case .ready:
            Image(systemName: "checkmark")
                .typeset(9, .semibold, PanelMetricColor.green(for: colorScheme))
        case .failed:
            Image(systemName: "eject.fill")
                .typeset(9, .semibold, PanelMetricColor.red(for: colorScheme))
        case .none:
            Image(systemName: "eject.fill")
                .typeset(9, .semibold, hovering ? .primary : .secondary)
        }
    }

    private var busy: Bool {
        state == .ejecting
    }

    private var help: String {
        switch state {
        case .ejecting: return busyHelp
        case .ready: return readyHelp
        case .failed: return failedHelp
        case .none: return idleHelp
        }
    }
}

private struct DiskUsageBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(color)
                    .frame(width: max(3, proxy.size.width * min(1, max(0, fraction))))
                    .animation(.easeOut(duration: 0.4), value: fraction)
            }
        }
        .frame(height: 6)
    }

    private var color: Color {
        switch fraction {
        case ..<0.75: return .accentColor
        case ..<0.9: return PanelMetricColor.yellow(for: colorScheme)
        default: return PanelMetricColor.red(for: colorScheme)
        }
    }
}
