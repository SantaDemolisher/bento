// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The one-line description under a redesigned Settings page's title, for
/// pages whose own string catalog has no room for it.
struct SettingsPageStrings {
    let energyDescription = "Keep the Mac awake, control your displays and save battery."
    let monitorDescription = "What the menu bar and the panel show about your Mac, and when to warn you."
    let mouseDescription = "Give the wheel, the side buttons and the trackpad new jobs."
    let switcherDescription = "Switch between apps and windows your way."
    let dockTitle = "Dock"
    let dockDescription = "See an app’s windows from its Dock icon, and choose what a click on it does."
    let switcherLayoutWindows = "Window previews"
    let switcherLayoutWindowsCaption = "One preview per window, minimized ones included."
    let switcherLayoutIcons = "Large icons"
    let switcherLayoutSimple = "Simple list"
}

extension FeatureStrings {
    static func settingsPages(_ language: AppLanguage) -> SettingsPageStrings { .enUS }
}

extension SettingsPageStrings {

    static let enUS = SettingsPageStrings()
}
