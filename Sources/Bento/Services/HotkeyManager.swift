// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Foundation

/// The global Keep Awake shortcut.
final class HotkeyManager: ObservableObject {
    static let shared = HotkeyManager()

    @Published private(set) var registrationFailed = false
    var onActivate: (() -> Void)? {
        get { hotkey.onPress }
        set { hotkey.onPress = newValue }
    }
    private let hotkey = QuickToolHotkey(id: 1)

    private init() {}

    func syncWithPreferences() {
        let failed = !hotkey.sync(.keepAwake, enabled: AppFeature.keepAwake.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.hotkeyEnabled))
        if registrationFailed != failed { registrationFailed = failed }
    }
}
