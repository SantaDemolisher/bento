// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Carbon.HIToolbox
import Combine
import Foundation

final class BluetoothDeviceShortcuts: ObservableObject {
    static let shared = BluetoothDeviceShortcuts()
    private static let signature: OSType = 0x424E_5442 // BNTB

    @Published private(set) var shortcuts: [String: GlobalShortcut] = [:]
    @Published private(set) var conflicts: Set<String> = []

    private var listener: EventHandlerRef?
    private var registrations: [String: EventHotKeyRef] = [:]
    private var devicesByHotKey: [UInt32: String] = [:]
    private var enabled = false
    private var suspended: Set<String> = []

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

    func setRecording(_ recording: Bool, for device: String) {
        if recording {
            suspended.insert(device)
        } else {
            suspended.remove(device)
        }
        register()
    }

    private func register() {
        for reference in registrations.values { UnregisterEventHotKey(reference) }
        registrations = [:]
        devicesByHotKey = [:]
        var failures = Set<String>()
        defer { if conflicts != failures { conflicts = failures } }
        guard enabled, !shortcuts.isEmpty else {
            if let listener { RemoveEventHandler(listener); self.listener = nil }
            return
        }
        if listener == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var hotKey = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                guard status == noErr, hotKey.signature == BluetoothDeviceShortcuts.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let shortcuts = Unmanaged<BluetoothDeviceShortcuts>.fromOpaque(context).takeUnretainedValue()
                guard let device = shortcuts.devicesByHotKey[hotKey.id] else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async { BluetoothPanelService.shared.toggle(device) }
                return noErr
            }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &listener)
        }
        guard listener != nil else { failures = Set(shortcuts.keys); return }
        for (index, device) in shortcuts.keys.sorted().enumerated() where !suspended.contains(device) {
            guard let shortcut = shortcuts[device] else { continue }
            let hotKey = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.carbonKeyCode, shortcut.carbonModifiers, hotKey,
                                             GetEventDispatcherTarget(), 0, &reference)
            if status == noErr, let reference {
                registrations[device] = reference
                devicesByHotKey[hotKey.id] = device
            } else {
                failures.insert(device)
            }
        }
    }
}
