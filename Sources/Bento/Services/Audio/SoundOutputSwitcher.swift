// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation

/// Cycles the system output through the devices selected in the mixer panel.
final class SoundOutputSwitcher: ObservableObject {
    static let shared = SoundOutputSwitcher()

    @Published private(set) var registrationFailed = false
    @Published private(set) var lastSwitchFailed = false

    private let hotkey = QuickToolHotkey(id: 4)

    private init() {
        hotkey.onPress = { [weak self] in self?.switchToNextOutput() }
    }

    func syncWithPreferences() {
        let registered = hotkey.registeredShortcut
        let failed = !hotkey.sync(.soundOutputSwitcher, enabled: AppFeature.soundOutputSwitcher.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.soundOutputSwitcherEnabled))
        if registrationFailed != failed { registrationFailed = failed }
        if registered == nil || hotkey.registeredShortcut != registered { lastSwitchFailed = false }
    }

    func stop() {
        hotkey.unregister()
    }

    func selectedDeviceUIDs() -> [String] {
        Defaults.sanitizedSoundOutputSwitcherDeviceUIDs(
            UserDefaults.standard.array(forKey: DefaultsKey.soundOutputSwitcherDeviceUIDs) ?? []
        )
    }

    func setSelectedDeviceUIDs(_ uids: [String]) {
        let sanitized = Defaults.sanitizedSoundOutputSwitcherDeviceUIDs(uids)
        if sanitized.isEmpty {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.soundOutputSwitcherDeviceUIDs)
        } else {
            UserDefaults.standard.set(sanitized, forKey: DefaultsKey.soundOutputSwitcherDeviceUIDs)
        }
        lastSwitchFailed = false
    }

    @discardableResult
    func switchToNextOutput() -> Bool {
        let ok = AppVolumeMixer.shared.switchToNextSoundOutput(in: selectedDeviceUIDs())
        lastSwitchFailed = !ok
        return ok
    }
}
