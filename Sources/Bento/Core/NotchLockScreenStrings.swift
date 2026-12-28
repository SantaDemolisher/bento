// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchLockScreenStrings {
    /// The name System Settings gives its own Lock Screen pane.
    let title = "Lock Screen"
    let show = "Show on the Lock Screen"
    let showHint = "Music and the Dynamic Island’s activities, like a timer, AI agents, downloads and your next event, appear above the password field. Anyone who can see your screen can read them."
    let sounds = "Lock and unlock sounds"
    let soundsHint = "Play the macOS padlock sound when your Mac locks and unlocks."
    /// Beside the names of the agents working while the Mac is locked.
    let working = "Working"
}

extension FeatureStrings {
    static func notchLockScreen(_ language: AppLanguage) -> NotchLockScreenStrings { NotchLockScreenStrings() }
}
