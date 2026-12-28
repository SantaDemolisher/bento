// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct DisplayBrightnessShortcutControls: View {
    @ObservedObject private var brightness = BrightnessService.shared
    @AppStorage(DefaultsKey.displayBrightnessShortcutsEnabled) private var enabled = false
    var showsShortcutRows = true
    var showsSettingsRow = false

    var body: some View {
        let s = L10n.shared.s
        let strings = FeatureStrings.brightness(L10n.shared.language)
        let inset = showsSettingsRow ? settingsRowTextInset : 0
        Group {
            if showsSettingsRow {
                SettingsSwitch(symbol: "keyboard", title: strings.displayBrightnessShortcuts,
                               caption: strings.displayBrightnessShortcutCaption,
                               key: DefaultsKey.displayBrightnessShortcutsEnabled)
            } else {
                Toggle(isOn: $enabled) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(strings.displayBrightnessShortcuts)
                        Text(strings.displayBrightnessShortcutCaption).captionStyle()
                    }
                }
            }
        }
        .onChange(of: enabled) { _, _ in brightness.syncWithPreferences() }
        if showsShortcutRows, enabled {
            ForEach([GlobalShortcutRole.displayBrightnessDecrease, .displayBrightnessIncrease]) { role in
                ShortcutPreferenceRow(role: role, label: role.title(s), additionalConflict: { shortcut in
                    guard AppFeature.windowLayout.isAvailable else { return nil }
                    return WindowLayoutService.shared.shortcutConflictTitle(shortcut, excluding: nil)
                }, onChange: brightness.syncWithPreferences)
                .padding(.leading, inset)
            }
        }
        if enabled, brightness.displayBrightnessShortcutRegistrationFailed {
            Text(s.shortcutUnavailable).captionStyle(.red).padding(.leading, inset)
        }
    }
}
