// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Keeps the app's own global shortcuts quiet while the user records a new
/// one. A plain flag, not a counter: only one field records at a time, and if
/// they ever disagreed, shortcuts coming back early beats shortcuts left dead.
/// `end` is idempotent and every exit from recording calls it.
enum ShortcutCapture {
    private(set) static var isCapturing = false

    /// Main thread only.
    static func begin() {
        guard !isCapturing else { return }
        isCapturing = true
        // A flag, not a teardown: rebuilding the tap churns the keyboard path.
        AppSwitcher.shared.setCapturingShortcut(true)
        HotkeyManager.shared.setEnabled(false)
        ShelfService.shared.suspendShortcut()
        ClipboardHistoryService.shared.suspendShortcut()
        SoundOutputSwitcher.shared.suspendShortcut()
        WindowLayoutService.shared.suspendShortcuts()
        BluetoothDeviceShortcuts.shared.setCapturing(true)
        QuickToolHotkey.unregisterAll()
    }

    /// Features re-read their preferences, so one switched off meanwhile
    /// stays off.
    static func end() {
        guard isCapturing else { return }
        isCapturing = false
        AppSwitcher.shared.setCapturingShortcut(false)
        FeatureRuntime.shared.sync(GlobalShortcutRole.featuresToSilenceWhileRecording)
        BluetoothDeviceShortcuts.shared.setCapturing(false)
    }
}
