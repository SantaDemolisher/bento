// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

struct BluetoothSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var bluetooth: BluetoothPanelService
    private let interactive: Bool
    private let settingsMode: Bool
    @ObservedObject private var shortcuts = BluetoothDeviceShortcuts.shared
    @AppStorage(DefaultsKey.bluetoothConnectionHUD) private var showConnectionPopup = false
    @AppStorage(DefaultsKey.bluetoothSleepEnabled) private var bluetoothSleep = false
    @State private var batteries: [PeripheralBatteryDevice]
    @State private var editingDevice: BluetoothPanelDevice?
    @State private var showAllDevices = false

    let collapsible: Bool

    init(collapsible: Bool = true, settingsMode: Bool = false, bluetooth: BluetoothPanelService = .shared,
         interactive: Bool = true, batteries: [PeripheralBatteryDevice]? = nil, showAllDevices: Bool = false) {
        _showAllDevices = State(initialValue: showAllDevices)
        self.collapsible = collapsible
        self.settingsMode = settingsMode
        self.bluetooth = bluetooth
        self.interactive = interactive
        _batteries = State(initialValue: batteries ?? SystemMonitor.shared.snapshot.peripheralBatteries)
    }

    var body: some View {
        if settingsMode {
            controls
        } else {
            PanelSection(.bluetooth, title: PanelSectionID.bluetooth.title(l10n.s), collapsible: collapsible) { controls }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            radioCard
            if bluetooth.authorization == .allowedAlways {
                devicesCard
                optionsCard
            } else {
                permissionCard
            }
        }
        .onAppear { if interactive { bluetooth.begin() } }
        .onDisappear { if interactive { bluetooth.end() } }
        .task {
            guard interactive else { return }
            for await snapshot in SystemMonitor.shared.$snapshot.map(\.peripheralBatteries).removeDuplicates().values {
                batteries = snapshot
            }
        }
        .popover(item: $editingDevice, arrowEdge: .trailing) { device in shortcutEditor(device) }
    }

    private var radioCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "wave.3.right")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(bluetooth.powered == true ? Color.accentColor : .secondary)
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Bluetooth").font(.system(size: 14, weight: .semibold))
                    Text(radioStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if bluetooth.changingPower { ProgressView().controlSize(.small) }
                Toggle("Bluetooth", isOn: Binding(get: { bluetooth.powered ?? false }, set: bluetooth.setPower))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .disabled(bluetooth.authorization != .allowedAlways || bluetooth.powered == nil
                              || bluetooth.changingPower || bluetooth.busyDevice != nil)
            }
            if let error = bluetooth.error?.message {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .panelCard()
    }

    private var radioStatus: String {
        guard bluetooth.authorization == .allowedAlways else {
            if let powered = bluetooth.powered { return powered ? "On · Access required" : "Off · Access required" }
            return "Bluetooth access required"
        }
        guard let powered = bluetooth.powered else { return bluetooth.loaded ? "Power control unavailable" : "Reading controller…" }
        guard powered else { return "Wireless radio disabled" }
        let count = bluetooth.devices.filter(\.connected).count
        return count == 1 ? "1 device connected" : "\(count) devices connected"
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Paired Devices").font(.system(size: 12, weight: .semibold))
            Text("Allow Bluetooth access to see paired devices, check their batteries and connect from Bento.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Bluetooth Privacy Settings…") {
                    open("com.apple.settings.PrivacySecurity.extension?Privacy_Bluetooth")
                }
                .controlSize(.small)
                Spacer()
                MacSettingsLink(title: "Settings…", page: .bluetooth, help: "Pair or connect a device in Bluetooth Settings")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard()
    }

    private var devicesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Paired Devices").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Settings…") { MacSettingsPage.bluetooth.open() }
                    .controlSize(.small)
                    .help("Pair a device, or change AirPods listening modes")
                    .accessibilityLabel("Open Bluetooth Settings")
            }
            if bluetooth.devices.isEmpty {
                Text(bluetooth.loaded ? "No paired devices found" : "Reading paired devices…")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            // Bento: livefix — connected, then recent, the rest folded.
            let pinned = Set([bluetooth.busyDevice, editingDevice?.id].compactMap { $0 })
            let folded = BluetoothDeviceListPolicy.visible(bluetooth.devices, showAll: false, pinned: pinned)
            let list = showAllDevices
                ? BluetoothDeviceListPolicy.visible(bluetooth.devices, showAll: true)
                : folded
            ForEach(list.devices) { device in deviceRow(device) }
            if folded.hiddenCount > 0 {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showAllDevices.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(showAllDevices ? "Show fewer" : "Show all \(bluetooth.devices.count) devices")
                        Image(systemName: showAllDevices ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .panelCard()
    }

    private func deviceRow(_ device: BluetoothPanelDevice) -> some View {
        HStack(spacing: 8) {
            Image(systemName: device.symbol)
                .foregroundStyle(device.connected ? Color.accentColor : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name).lineLimit(1).fontWeight(.medium)
                HStack(spacing: 6) {
                    if let battery = device.battery(in: batteries) {
                        BluetoothBatteryReadings(battery: battery, compact: true)
                    } else {
                        Text(device.connected ? "Connected" : "Disconnected")
                    }
                }
                .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button {
                editingDevice = device
            } label: {
                Image(systemName: shortcuts.shortcuts[device.id] == nil ? "command" : "keyboard")
                    .foregroundStyle(shortcuts.conflicts.contains(device.id) ? Color.orange : .secondary)
            }
            .buttonStyle(.borderless)
            .help("Shortcut for \(device.name)")
            .accessibilityLabel("Edit shortcut for \(device.name)")
            if bluetooth.busyDevice == device.id {
                ProgressView().controlSize(.small).frame(width: 70)
            } else {
                Button(device.connected ? "Disconnect" : "Connect") {
                    bluetooth.toggle(device.id, connect: !device.connected)
                }
                .controlSize(.small)
                .disabled(bluetooth.powered == false || bluetooth.changingPower || bluetooth.busyDevice != nil)
                .accessibilityLabel("\(device.connected ? "Disconnect" : "Connect") \(device.name)")
            }
        }
        .font(.system(size: 11))
        .padding(.vertical, 3)
    }

    func shortcutEditor(_ device: BluetoothPanelDevice) -> some View {
        BluetoothShortcutEditor(device: device)
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Show connection popup", isOn: $showConnectionPopup)
                .onChange(of: showConnectionPopup) { _, _ in bluetooth.syncWithPreferences() }
            if AppFeature.bluetoothSleep.isAvailable, BluetoothSleepService.isSupported {
                Toggle("Turn off Bluetooth on sleep", isOn: $bluetoothSleep)
                    .onChange(of: bluetoothSleep) { _, _ in BluetoothSleepService.shared.syncWithPreferences() }
            }
        }
        .font(.system(size: 11))
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard()
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
}

/// One device's global shortcut. A combination is saved only when nothing
/// else in Bento holds it and macOS does not answer it, the same rule every
/// other shortcut field follows.
private struct BluetoothShortcutEditor: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var shortcuts = BluetoothDeviceShortcuts.shared
    let device: BluetoothPanelDevice
    @State private var errorText: String?
    @State private var liveClash: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(device.name).font(.headline)
            Text("Toggle the connection from any app.").font(.caption).foregroundStyle(.secondary)
            ShortcutRecorderButton(shortcut: shortcuts.shortcuts[device.id] ?? .soundOutputSwitcherDefault,
                                   isEnabled: true, waitingTitle: "Press shortcut…",
                                   emptyTitle: shortcuts.shortcuts[device.id] == nil ? "Record Shortcut" : nil,
                                   clearAction: {
                                       errorText = nil
                                       shortcuts.set(nil, for: device.id)
                                       refreshLiveClash()
                                   },
                                   notCapturedAction: { errorText = l10n.s.shortcutNotCaptured },
                                   recordingChanged: { recording in
                                       if recording { errorText = nil }
                                   },
                                   invalidAction: { errorText = l10n.s.shortcutInvalid },
                                   captureAction: save)
                .frame(width: 125)
            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.orange)
            } else if let liveClash {
                Text(liveClash).font(.caption).foregroundStyle(.orange)
            } else if shortcuts.conflicts.contains(device.id) {
                Text("This shortcut is already in use. Choose another combination.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(14)
        .frame(width: 230, alignment: .leading)
        .onAppear(perform: refreshLiveClash)
    }

    private func save(_ shortcut: GlobalShortcut) {
        if let conflict = GlobalShortcutRole.claimConflictMessage(for: shortcut,
                                                                  excluding: .bluetoothDevice(device.id)) {
            errorText = conflict
            return
        }
        // Device shortcuts register no take-over claim, so a combination
        // macOS answers is refused rather than offered.
        if SystemShortcutTakeover.conflictsWithMacOS(shortcut) {
            errorText = String(format: l10n.s.shortcutConflictFormat, "macOS")
            return
        }
        errorText = nil
        shortcuts.set(shortcut, for: device.id)
        refreshLiveClash()
    }

    /// A combination saved before this check existed, or one that another
    /// feature's toggle has since switched on, is reported here.
    private func refreshLiveClash() {
        liveClash = shortcuts.shortcuts[device.id].flatMap {
            GlobalShortcutRole.claimConflictMessage(for: $0, excluding: .bluetoothDevice(device.id),
                                                    includeInactive: false)
        }
    }
}

final class BluetoothConnectionNotice: ObservableObject {
    let name: String
    let symbol: String
    @Published var battery: PeripheralBatteryDevice?

    init(name: String, symbol: String, battery: PeripheralBatteryDevice? = nil) {
        self.name = name
        self.symbol = symbol
        self.battery = battery
    }
}

struct BluetoothConnectionNoticeView: View {
    @ObservedObject var notice: BluetoothConnectionNotice

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: notice.symbol)
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 35, height: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text("Connected").font(.system(size: 11)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if let battery = notice.battery {
                        BluetoothBatteryReadings(battery: battery)
                    } else {
                        Text("Checking battery…").foregroundStyle(.tertiary)
                    }
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 260, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct BluetoothBatteryReadings: View {
    let battery: PeripheralBatteryDevice
    var compact = false

    var body: some View {
        let components = battery.components.readings
        if components.isEmpty {
            Label("\(battery.percent)%", systemImage: symbol(for: battery.percent))
                .accessibilityLabel("Battery \(battery.percent) percent")
        } else {
            ForEach(components, id: \.label) { reading in
                let visibleLabel = compact && reading.label != "Case" ? String(reading.label.prefix(1)) : reading.label
                Text("\(visibleLabel) \(reading.percent)%")
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false).accessibilityLabel("\(reading.label) battery \(reading.percent) percent")
            }
        }
    }

    private func symbol(for percent: Int) -> String {
        switch percent {
        case 0...12: return "battery.0percent"
        case 13...37: return "battery.25percent"
        case 38...62: return "battery.50percent"
        case 63...87: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
