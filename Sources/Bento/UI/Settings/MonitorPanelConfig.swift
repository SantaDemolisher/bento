// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Reusable panel configuration: one block per panel section, each with a
/// master "show in panel" toggle plus per-item toggles. The onboarding panel
/// step draws it as expandable rows inside a grouped `Form`; Settings → Monitor
/// draws the same choices as tiles, one per block, with the chosen block's
/// items as tiles under it. Both write the same keys.
struct MonitorPanelConfig: View {
    var tiles = false
    @ObservedObject private var features = FeatureRuntime.shared
    @State private var expandedBlocks = Set<PanelSectionID>()
    @State private var selectedBlock = PanelSectionID.system

    var body: some View {
        // The mixer is a per-app list, so it has no items, just show or hide.
        let blocks = [PanelSectionID.system, .network, .disk, .power, .mixer].filter(\.isAvailable)
        if tiles {
            let current = blocks.contains(selectedBlock) ? selectedBlock : blocks.first
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), spacing: 10)], spacing: 10) {
                    ForEach(blocks) { block in
                        PanelBlockTile(block: block, isSelected: block == current) { selectedBlock = block }
                    }
                }
                if let current, current != .mixer {
                    MinorHeading(current.title(L10n.shared.s))
                    LazyVGrid(columns: monitorLargeTokenColumns, spacing: 10) {
                        ForEach(PanelConfigItem.shown(in: current)) { PanelItemTile(item: $0, block: current) }
                    }
                    .monitorTokenGroup()
                }
            }
        } else {
            ForEach(blocks) { block in
                if block == .mixer {
                    SettingsToggle(block.title(L10n.shared.s), block.visibilityKey)
                } else {
                    DisclosureHeaderRow(isExpanded: $expandedBlocks.contains(block)) {
                        Text(block.title(L10n.shared.s))
                        Spacer()
                    }
                    if expandedBlocks.contains(block) { PanelBlockRows(block: block).disclosureIndent() }
                }
            }
        }
    }
}

/// One thing a panel section can show, and the options that belong to it.
struct PanelConfigItem: Identifiable {
    let title: String
    let symbol: String
    let key: String
    /// Shown while any of these is installed, or always when it needs none.
    var features: [AppFeature] = []
    var needsBattery = false
    /// Where the item's history graph is switched on, when it draws one.
    var graphKey: String?
    var otherOption: (symbol: String, title: String, key: String)?
    /// Kept behind "More options" where the items are plain rows.
    var isExtra = false
    var id: String { key }

    static func shown(in block: PanelSectionID) -> [PanelConfigItem] {
        all(in: block).filter { item in
            (item.features.isEmpty || item.features.contains(where: \.isAvailable))
                && (!item.needsBattery || PowerSampler.hasInternalBattery)
        }
    }

    static func all(in block: PanelSectionID) -> [PanelConfigItem] {
        let s = L10n.shared.s
        let language = L10n.shared.language
        switch block {
        case .system:
            return [
                .init(title: s.temperatures, symbol: "thermometer.medium", key: DefaultsKey.monitorSysTemps,
                      features: [.monitorCPU, .monitorGPU]),
                .init(title: s.cpuLabel, symbol: MenuBarMetric.cpu.symbolName, key: DefaultsKey.monitorSysCPU,
                      features: [.monitorCPU], graphKey: DefaultsKey.monitorGraphCPU,
                      otherOption: ("square.grid.3x2", FeatureStrings.cpuCores(language).perCore,
                                    DefaultsKey.monitorSysCPUCores)),
                .init(title: s.gpuLabel, symbol: MenuBarMetric.gpu.symbolName, key: DefaultsKey.monitorSysGPU,
                      features: [.monitorGPU], graphKey: DefaultsKey.monitorGraphGPU),
                .init(title: s.memorySection, symbol: MenuBarMetric.memory.symbolName,
                      key: DefaultsKey.monitorSysMemory, features: [.monitorMemory],
                      graphKey: DefaultsKey.monitorGraphMemory),
                .init(title: s.monitorItemUptime, symbol: "clock", key: DefaultsKey.monitorSysUptime),
                .init(title: FeatureStrings.connectedDevices(language).title, symbol: "cable.connector",
                      key: DefaultsKey.monitorSysConnectedDevices, features: [.connectedDevices]),
            ]
        case .network:
            return [
                .init(title: s.monitorItemNetSpeed, symbol: "speedometer", key: DefaultsKey.monitorNetSpeed,
                      graphKey: DefaultsKey.monitorGraphNetwork),
                .init(title: s.networkApps, symbol: "app.badge", key: DefaultsKey.monitorNetApps),
                .init(title: s.monitorItemNetTotals, symbol: "sum", key: DefaultsKey.monitorNetTotals),
                .init(title: s.networkIPAddresses, symbol: "network", key: DefaultsKey.monitorNetAddresses),
                .init(title: s.monitorItemNetTest, symbol: "gauge.with.needle", key: DefaultsKey.monitorNetTest),
            ]
        case .disk:
            return [
                .init(title: s.monitorItemDiskUsage, symbol: "internaldrive", key: DefaultsKey.monitorDiskUsage),
                .init(title: s.monitorItemDiskActivity, symbol: "arrow.up.arrow.down",
                      key: DefaultsKey.monitorDiskActivity, graphKey: DefaultsKey.monitorGraphDisk),
                .init(title: s.monitorItemDiskSMART, symbol: "heart.text.square", key: DefaultsKey.monitorDiskSMART),
                .init(title: s.monitorItemDiskProtection, symbol: "shield", key: DefaultsKey.monitorDiskProtection),
                .init(title: s.monitorItemDiskTools, symbol: "wrench.and.screwdriver",
                      key: DefaultsKey.monitorDiskTools),
            ]
        case .power:
            return [
                .init(title: s.powerSystem, symbol: "bolt", key: DefaultsKey.monitorPwrSystem,
                      graphKey: DefaultsKey.monitorGraphPower),
                .init(title: s.powerAdapter, symbol: "powerplug", key: DefaultsKey.monitorPwrAdapter),
                .init(title: s.batteryCharge, symbol: "battery.75percent", key: DefaultsKey.monitorSysBattery,
                      needsBattery: true, graphKey: DefaultsKey.monitorGraphBattery),
                .init(title: s.powerBattery, symbol: "battery.100percent.bolt", key: DefaultsKey.monitorPwrBattery,
                      needsBattery: true),
                .init(title: FeatureStrings.batteryTime(language).title, symbol: "clock",
                      key: DefaultsKey.monitorPwrTimeRemaining, needsBattery: true),
                .init(title: s.monitorShowBatteryTemperature, symbol: "thermometer.medium",
                      key: DefaultsKey.monitorPwrTemperature, needsBattery: true, isExtra: true),
                .init(title: s.powerHealth, symbol: "heart", key: DefaultsKey.monitorPwrHealth,
                      needsBattery: true, isExtra: true),
                .init(title: s.monitorShowPeripheralBattery, symbol: MenuBarMetric.peripheralBattery.symbolName,
                      key: DefaultsKey.monitorPwrPeripherals),
            ]
        default: return []
        }
    }
}

private struct PanelBlockTile: View {
    let block: PanelSectionID
    let isSelected: Bool
    let select: () -> Void
    @AppStorage private var shown: Bool

    init(block: PanelSectionID, isSelected: Bool, select: @escaping () -> Void) {
        self.block = block
        self.isSelected = isSelected
        self.select = select
        _shown = AppStorage(wrappedValue: true, block.visibilityKey)
    }

    var body: some View {
        MonitorToken(symbol: block.symbolName, title: block.title(L10n.shared.s), included: $shown,
                     selected: isSelected, large: true, select: select)
    }
}

/// An item as a tile, greyed while its whole block is hidden.
private struct PanelItemTile: View {
    let item: PanelConfigItem
    @AppStorage private var blockShown: Bool
    @AppStorage private var shown: Bool
    @AppStorage private var drawsGraph: Bool
    @AppStorage private var other: Bool

    init(item: PanelConfigItem, block: PanelSectionID) {
        self.item = item
        _blockShown = AppStorage(wrappedValue: true, block.visibilityKey)
        _shown = AppStorage(wrappedValue: true, item.key)
        _drawsGraph = AppStorage(wrappedValue: true, item.graphKey ?? item.key)
        _other = AppStorage(wrappedValue: true, item.otherOption?.key ?? item.key)
    }

    var body: some View {
        let graph = L10n.shared.s.monitorGraphsSection
        // The names of the options that are on, or a plain "options" when none is.
        let on = [drawsGraph ? graph : nil, other ? item.otherOption?.title : nil].compactMap { $0 }
        MonitorToken(
            symbol: item.symbol, title: item.title, included: $shown, available: blockShown,
            options: item.graphKey == nil ? nil : AnyView(VStack(spacing: 10) {
                MonitorTokenOption(symbol: "chart.xyaxis.line", title: graph, isOn: $drawsGraph)
                if let option = item.otherOption {
                    MonitorTokenOption(symbol: option.symbol, title: option.title, isOn: $other)
                }
            }),
            optionsSummary: on.isEmpty ? FeatureStrings.mouseClickDebounce(L10n.shared.language).moreOptions
                : on.joined(separator: " · "),
            large: true)
    }
}

/// An opened block as rows: a master "show in panel" toggle, then the items,
/// which rest while the whole block is hidden.
private struct PanelBlockRows: View {
    let block: PanelSectionID
    @AppStorage private var shown: Bool

    init(block: PanelSectionID) {
        self.block = block
        _shown = AppStorage(wrappedValue: true, block.visibilityKey)
    }

    var body: some View {
        let items = PanelConfigItem.shown(in: block)
        let extras = items.filter(\.isExtra)
        Toggle(L10n.shared.s.monitorShowInPanel, isOn: $shown)
        Group {
            ForEach(items) { item in
                if item.id == extras.first?.id {
                    DisclosureGroup(FeatureStrings.mouseClickDebounce(L10n.shared.language).moreOptions) {
                        ForEach(extras) { SettingsToggle($0.title, $0.key) }
                    }
                } else if !item.isExtra {
                    SettingsToggle(item.title, item.key)
                }
            }
        }
        .disabled(!shown)
    }
}
