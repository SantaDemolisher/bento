// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation

final class BluetoothDeviceShortcuts: ObservableObject {
    static let shared = BluetoothDeviceShortcuts()

    @Published private(set) var shortcuts: [String: GlobalShortcut] = [:]
    @Published private(set) var conflicts: Set<String> = []

    private var hotkeys: [QuickToolHotkey] = []
    private var enabled = false
    private var isCapturing = false

    private init() {}

    func sync(enabled: Bool) {
        let stored = UserDefaults.standard.dictionary(forKey: DefaultsKey.bluetoothDeviceShortcuts) as? [String: String] ?? [:]
        let decoded = stored.compactMapValues { GlobalShortcut(storageValue: $0) }
        guard self.enabled != enabled || shortcuts != decoded else { return }
        self.enabled = enabled
        shortcuts = decoded
        register()
    }

    func set(_ shortcut: GlobalShortcut?, for device: String) {
        var updated = shortcuts
        updated[device] = shortcut
        UserDefaults.standard.set(updated.mapValues(\.storageValue), forKey: DefaultsKey.bluetoothDeviceShortcuts)
        if shortcuts != updated { shortcuts = updated }
        register()
    }

    func setCapturing(_ capturing: Bool) {
        guard isCapturing != capturing else { return }
        isCapturing = capturing
        register()
    }

    private func register() {
        hotkeys.forEach { $0.unregister() }
        hotkeys = []
        var failures = Set<String>()
        defer { if conflicts != failures { conflicts = failures } }
        guard enabled, !isCapturing else { return }
        for (index, (device, shortcut)) in shortcuts.sorted(by: { $0.key < $1.key }).enumerated() {
            let hotkey = QuickToolHotkey(id: 3000 + UInt32(index))
            hotkey.onPress = { BluetoothPanelService.shared.toggle(device) }
            if hotkey.sync(enabled: true, shortcut: shortcut, storageKey: nil) {
                hotkeys.append(hotkey)
            } else {
                failures.insert(device)
            }
        }
    }
}
