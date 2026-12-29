// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct CutPasteSettings: View {
    @ObservedObject private var service = FinderCutPaste.shared
    @AppStorage(DefaultsKey.finderCutPasteEnabled) private var enabled = false
    @AppStorage(DefaultsKey.finderRenameEnabled) private var renameEnabled = false
    private let s = L10n.s
    private let renameText = FeatureStrings.finderRename

    var body: some View {
        let cutting = AppFeature.finderCutPaste.isAvailable && enabled
        let renaming = AppFeature.finderRename.isAvailable && renameEnabled
        Form {
            if AppFeature.finderCutPaste.isAvailable {
                Section {
                    SettingsToggle(s.cutPasteEnable, DefaultsKey.finderCutPasteEnabled,
                                   caption: s.cutPasteEnableCaption, changed: service.syncWithPreferences)
                    if enabled {
                        SettingsToggle("Show floating panel", DefaultsKey.finderCutPasteShowHUD,
                                       caption: s.cutPasteShowHUDCaption, changed: service.syncWithPreferences)
                    }
                    if enabled, service.isRunning { ActiveNowLabel("Ready to cut in Finder") }
                }
                .settingsFormSectionAnchor(.finderCutPaste)
                Section("How to use") {
                    howRow(keys: ["⌘", "X"], text: "Select items in Finder and press ⌘X to cut them.")
                    howRow(keys: ["⌘", "V"], text: "Open the destination folder and press ⌘V to move them there.")
                    Caption("In text fields (like when renaming), ⌘X and ⌘V keep working as usual.")
                }
            }
            if AppFeature.finderRename.isAvailable {
                Section(renameText.hubTitle) {
                    ShortcutToggle(renameText.enableLabel, DefaultsKey.finderRenameEnabled, role: .finderRename,
                                   label: renameText.shortcutLabel, caption: renameText.caption, alignment: .center,
                                   failed: false, sync: FinderRenameService.shared.syncWithPreferences)
                }
                .settingsFormSectionAnchor(.finderRename)
            }
            NeededPermission(.accessibility, when: cutting || renaming) {
                if cutting { Caption(s.cutPasteAutomationNote) }
            }
        }
        .formStyle(.grouped)
    }

    private func howRow(keys: [String], text: String) -> some View {
        HStack(spacing: 10) {
            ShortcutCaps(keys: keys).frame(width: 56, alignment: .leading)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
