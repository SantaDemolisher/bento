// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct ClipboardSettings: View {
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var history = ClipboardHistoryService.shared
    @ObservedObject private var ignored = ClipboardIgnoredApps.shared
    @ObservedObject private var pastePlain = PastePlainService.shared
    @State private var clearingIDs: [UUID: Date]?
    @AppStorage(DefaultsKey.pastePlainEnabled) private var pastePlainEnabled = false
    @AppStorage(DefaultsKey.clipboardHistoryEnabled) private var enabled = false
    @AppStorage(DefaultsKey.clipboardHistoryLimit) private var limit = 50
    @AppStorage(DefaultsKey.clipboardHistoryRetentionDays) private var retentionDays = 0
    @AppStorage(DefaultsKey.clipboardHistoryShortcutEnabled) private var shortcutEnabled = true
    @AppStorage(DefaultsKey.clipboardHistoryLayout) private var historyLayout = ClipboardHistoryLayout.list
    @AppStorage(DefaultsKey.clipboardHistoryMenuBarPreview) private var menuBarPreview = false
    @AppStorage(DefaultsKey.clipboardHistoryMenuBarPreviewLength)
    private var menuBarPreviewLength = Defaults.defaultClipboardMenuBarPreviewLength
    @AppStorage(DefaultsKey.finderPasteImageAsFile) private var pasteImageAsFile = false
    @AppStorage(DefaultsKey.clipboardAutoClearOnDelay) private var autoClearOnDelay = false
    @AppStorage(DefaultsKey.clipboardAutoClearDelay)
    private var autoClearDelay = Defaults.defaultClipboardAutoClearDelay
    private let s = L10n.s
    private let text = FeatureStrings.clipboard
    private let retentionText = FeatureStrings.clipboardRetention

    var body: some View {
        Form {
            if AppFeature.clipboardHistory.isAvailable {
                Section {
                    SettingsToggle(text.enable, DefaultsKey.clipboardHistoryEnabled, caption: text.caption,
                                   changed: history.syncWithPreferences)
                    Text(text.localNote).font(.caption2).foregroundStyle(.tertiary)
                    if enabled, history.isRunning { ActiveNowLabel(text.active) }
                }
                .settingsFormSectionAnchor(.clipboardHistory)
                shortcutSection
                menuBarPreviewSection
                savedSection
                // Its own section because it is the one setting here that keeps
                // working with capture off: the panel entry stays, saying so,
                // and still opens the saved items. Sitting among the disabled
                // rows it read as one that had been missed.
                Section { SettingsToggle(text.showInPanel, DefaultsKey.panelUtilityClipboard) }
                autoClearSection
            }
            if AppFeature.finderCutPaste.isAvailable {
                Section {
                    SettingsToggle(text.pasteImageAsFile, DefaultsKey.finderPasteImageAsFile,
                                   caption: text.pasteImageAsFileCaption,
                                   changed: FinderCutPaste.shared.syncWithPreferences)
                    NeededPermission(.accessibility, when: pasteImageAsFile, in: .row)
                }
            }
            if AppFeature.pastePlain.isAvailable {
                Section(s.pastePlainName) {
                    ShortcutToggle(s.pastePlainName, DefaultsKey.pastePlainEnabled, role: .pastePlain,
                                   caption: s.pastePlainCaption, failed: pastePlain.shortcutRegistrationFailed,
                                   sync: pastePlain.syncWithPreferences)
                    NeededPermission(.accessibility, when: pastePlainEnabled, in: .row)
                }
                .settingsFormSectionAnchor(.pastePlain)
            }
            if AppFeature.clipboardHistory.isAvailable { statsSection }
        }
        .formStyle(.grouped)
        .sanitizing($limit, Defaults.sanitizedClipboardHistoryLimit, changed: history.trimToLimit)
        .sanitizing($retentionDays, Defaults.sanitizedClipboardHistoryRetentionDays, changed: history.trimToLimit)
        // No syncWithPreferences() here, unlike the auto-clear toggles: the
        // running poll reads this value from UserDefaults on every tick, so a
        // new delay takes effect on the next one. Syncing would just tear the
        // timer down and restart the wait.
        .sanitizing($autoClearDelay, Defaults.sanitizedClipboardAutoClearDelay)
        .sanitizing($menuBarPreviewLength, Defaults.sanitizedClipboardMenuBarPreviewLength)
    }

    private var shortcutSection: some View {
        Section(text.shortcut) {
            SettingsToggle(text.shortcut, DefaultsKey.clipboardHistoryShortcutEnabled, changed: history.syncHotkey)
                .disabled(!enabled)
            ShortcutPreferenceRow(role: .clipboard, isEnabled: enabled && shortcutEnabled,
                                  additionalConflict: WindowLayoutService.shared.shortcutConflictTitle,
                                  onChange: history.syncHotkey)
            if enabled, shortcutEnabled, history.shortcutRegistrationFailed { ShortcutUnavailable() }
            Caption(text.shortcutCaption)
            // Not disabled with capture off: the window still opens on the
            // saved items, like the button below.
            ChoicePicker(text.historyLayout, $historyLayout,
                         [(text.historyLayoutList, .list), (text.historyLayoutCards, .cards)])
                .pickerStyle(.segmented)
            SettingsToggle("Show source app icons in list view", DefaultsKey.clipboardHistoryShowSourceAppIcons)
            Button { history.showHistoryWindow() } label: {
                Label(text.shortcut, systemImage: "doc.on.clipboard")
            }
            .disabled(history.entries.isEmpty)
        }
    }

    private var menuBarPreviewSection: some View {
        Section {
            SettingsToggle(text.menuBarPreview, DefaultsKey.clipboardHistoryMenuBarPreview).disabled(!enabled)
            HStack {
                Text(text.menuBarPreviewLength)
                Spacer()
                NumberField($menuBarPreviewLength, in: Defaults.allowedClipboardMenuBarPreviewLengthRange, width: 50)
                    .multilineTextAlignment(.trailing)
                Text("characters").foregroundStyle(.secondary)
            }
            .disabled(!enabled || !menuBarPreview)
            Caption("Shows a shortened preview of your last copy next to the icon. Click it to open the history.")
        }
    }

    private var savedSection: some View {
        Section {
            Group {
                SettingsToggle(text.includeImagesFiles, DefaultsKey.clipboardHistoryIncludeImagesFiles)
                    .disabled(!enabled)
                Caption(text.includeImagesFilesCaption)
                SettingsToggle(text.skipSensitive, DefaultsKey.clipboardHistoryFilterSensitiveText)
                    .disabled(!enabled)
                Caption(text.skipSensitiveCaption)
                // The apps the history never saves from (issue #423).
                AppBundleList(FeatureStrings.clipboardIgnoredApps, bundleIDs: ignored.apps,
                              onAdd: ignored.add, onRemove: ignored.remove)
                    .disabled(!enabled)
            }
            ChoicePicker(text.limit, $limit, Defaults.allowedClipboardHistoryLimits.map {
                ($0 == 0 ? text.limitUnlimited : "\($0)", $0)
            })
            .disabled(!enabled)
            ChoicePicker(retentionText.title, $retentionDays,
                         Defaults.allowedClipboardHistoryRetentionDays.map { (retentionText.label(days: $0), $0) })
                .disabled(!enabled)
            Caption(retentionText.caption)
        }
    }

    // Never disabled by the capture toggle, unlike the sections above it:
    // emptying the pasteboard is a security setting in its own right, and
    // someone who keeps no history is exactly who reaches for it.
    private var autoClearSection: some View {
        let sync = ClipboardAutoClearService.shared.syncWithPreferences
        return Section {
            HStack {
                SettingsToggle(text.autoClearEnable, DefaultsKey.clipboardAutoClearOnDelay, changed: sync)
                NumberField($autoClearDelay, in: Defaults.allowedClipboardAutoClearDelayRange, width: 60)
                    .disabled(!autoClearOnDelay)
                Text("seconds").foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            SettingsToggle(text.autoClearOnSleep, DefaultsKey.clipboardAutoClearOnSleep, changed: sync)
            SettingsToggle(text.autoClearOnDisplaySleep, DefaultsKey.clipboardAutoClearOnDisplaySleep, changed: sync)
            SettingsToggle(text.autoClearOnScreenLock, DefaultsKey.clipboardAutoClearOnScreenLock, changed: sync)
            Caption("Clears the system clipboard only. Items already saved stay in the history.")
        }
    }

    private var statsSection: some View {
        Section {
            HStack {
                Text("\(history.pinnedEntries.count)")
                Text(text.pinned).foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Text("\(history.recentEntries.count)")
                Text(text.recent).foregroundStyle(.secondary)
                Spacer()
                Button(text.clearRecent) { clearingIDs = history.recentEntriesSnapshot }
                    .disabled(history.recentEntries.isEmpty)
                    .modifier(ClipboardClearRecentConfirmation(entryIDs: $clearingIDs))
            }
        }
    }
}
