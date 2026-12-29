// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct ShelfSettings: View {
    @ObservedObject private var shelf = ShelfService.shared
    @AppStorage(DefaultsKey.shelfEnabled) private var enabled = false
    @AppStorage(DefaultsKey.shelfShortcutEnabled) private var shortcutEnabled = true
    @AppStorage(DefaultsKey.shelfShortcutAddsFinderSelection) private var shortcutAddsFinderSelection = false
    @AppStorage(DefaultsKey.shelfDropZoneEnabled) private var dropZone = true
    @AppStorage(DefaultsKey.shelfDockPlacement) private var dockPlacement = ShelfDockPlacement.menuBar
    @AppStorage(DefaultsKey.notchEnabled) private var islandEnabled = false
    @AppStorage(DefaultsKey.notchShelf) private var opensInIsland = true
    @State private var islandShowsFiles = NotchSupport.showsFiles()
    private let s = L10n.s

    var body: some View {
        Form {
            Section {
                SettingsToggle(s.shelfEnable, DefaultsKey.shelfEnabled, caption: s.shelfEnableCaption,
                               changed: shelf.syncWithPreferences)
                // Adding the Finder selection asks to control Finder, so the
                // promise only holds while that option is off.
                if !(shortcutEnabled && shortcutAddsFinderSelection) {
                    Label("Requires no permissions.", systemImage: "checkmark.shield").captionStyle()
                }
            }
            Section("How to use") {
                HowToRow("1", "Open it with the shortcut, or by shaking the mouse during a drag.")
                HowToRow("2", "Drop files, images, links or text onto it to hold them.")
                HowToRow("3", "Drag each item back out to any app when you need it.")
            }
            if enabled { options }
        }
        .formStyle(.grouped)
        // The island can be switched on or its modules changed elsewhere while this page is open.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            islandShowsFiles = NotchSupport.showsFiles()
        }
    }

    @ViewBuilder
    private var options: some View {
        // Mirrors the island page's Files choice, which only matters while the island shows Files.
        if islandShowsFiles {
            let editor = FeatureStrings.notchEditor
            Section {
                ChoicePicker(editor.destinations, $opensInIsland,
                             [(FeatureStrings.notch.title, true), (editor.separate, false)])
                    .pickerStyle(.segmented)
            }
        }
        Section {
            ShortcutToggle("Shelf shortcut", DefaultsKey.shelfShortcutEnabled, role: .shelf,
                           failed: shelf.hotkeyRegistrationFailed, sync: shelf.syncHotkey)
            if shortcutEnabled {
                VStack(alignment: .leading, spacing: 3) {
                    SettingsToggle(s.shelfShortcutFinderSelection, DefaultsKey.shelfShortcutAddsFinderSelection,
                                   caption: s.shelfShortcutFinderSelectionCaption)
                    if shortcutAddsFinderSelection { Caption(s.cutPasteAutomationNote) }
                }
            }
            SettingsToggle(s.shelfShakeToggle, DefaultsKey.shelfShakeToOpen, caption: s.shelfShakeCaption,
                           together: true, changed: shelf.syncDragMonitor)
            SettingsToggle(s.shelfDropZoneToggle, DefaultsKey.shelfDropZoneEnabled,
                           caption: dockPlacement == .topCenter && !islandOn
                               ? s.shelfDropZoneCaptionTopCenter : s.shelfDropZoneCaption,
                           together: true, changed: shelf.syncDragMonitor)
            if dropZone {
                VStack(alignment: .leading, spacing: 3) {
                    ChoicePicker(s.shelfDockPlacement, $dockPlacement,
                                 [("Below the menu bar icon", .menuBar), ("Top center of the screen", .topCenter)])
                        .disabled(islandOn)
                        .onChange(of: dockPlacement) { _, _ in shelf.syncDockedShelf() }
                    if islandOn { Caption("The Dynamic Island keeps the top center while it is on.") }
                }
            }
            SettingsToggle(s.shelfEdgeToggle, DefaultsKey.shelfEdgeDragEnabled, caption: s.shelfEdgeCaption,
                           together: true, changed: shelf.syncDragMonitor)
            Button { shelf.summon() } label: { Label(s.shelfOpenNow, systemImage: "tray.and.arrow.down") }
        }
        Section("After use") {
            SettingsToggle(s.shelfCloseAfterDrop, DefaultsKey.shelfCloseAfterDrop,
                           caption: s.shelfCloseAfterDropCaption, together: true)
            SettingsToggle(s.shelfRemoveAfterDrop, DefaultsKey.shelfRemoveAfterDrop,
                           caption: s.shelfRemoveAfterDropCaption, together: true)
            SettingsToggle(s.shelfClearOnClose, DefaultsKey.shelfClearOnClose,
                           caption: s.shelfClearOnCloseCaption, together: true)
        }
        Section("Automatic exceptions") {
            if shelf.automaticExclusions.isEmpty {
                Text("No apps added.").font(.callout).foregroundStyle(.secondary)
            }
            AppRows(bundleIDs: InstalledApps.sortedByName(Array(shelf.automaticExclusions)), iconSize: 20,
                    removeLabel: s.actionRemove, onRemove: shelf.removeAutomaticExclusion)
            AppAddButton(title: s.autoQuitAddApp, listed: Array(shelf.automaticExclusions),
                         onAdd: shelf.addAutomaticExclusion)
            Caption(s.shelfExclusionsCaption)
        }
    }

    private var islandOn: Bool { islandEnabled && NotchSupport.isEnabled() }
}
