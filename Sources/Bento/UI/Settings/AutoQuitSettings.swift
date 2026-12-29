// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct AutoQuitSettings: View {
    @ObservedObject private var service = AutoQuitService.shared
    @AppStorage(DefaultsKey.autoQuitEnabled) private var enabled = false
    private let s = L10n.s
    private let dockText = FeatureStrings.autoQuitDockApps

    var body: some View {
        Form {
            Section {
                SettingsToggle(s.autoQuitEnable, DefaultsKey.autoQuitEnabled, caption: s.autoQuitEnableCaption,
                               changed: service.syncWithPreferences)
                if enabled, service.isRunning { ActiveNowLabel("Active now") }
            }
            Section("How it works") {
                HowToRow("rectangle.badge.xmark", "Close an app’s last window (⌘W or the red button).")
                HowToRow("bolt.fill", "The app quits on its own. “Save changes?” dialogs still appear.")
                Caption(s.autoQuitPredictableNote)
                Label(s.autoQuitOngoingWorkNote, systemImage: "exclamationmark.triangle.fill")
                    .captionStyle()
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The exception list has one reader, the window check, and that only
            // runs while the feature does. With the switch off every edit here
            // is a no-op, so the list follows it.
            Section("Exceptions") {
                let listed = AutoQuitSupport.visibleExceptions(service.exceptions) {
                    InstalledApps.url(for: $0) != nil
                }
                if listed.isEmpty {
                    Text("No exceptions").font(.callout).foregroundStyle(.secondary)
                }
                AppRows(bundleIDs: InstalledApps.sortedByName(listed), iconSize: 20, removeLabel: s.actionRemove,
                        isLocked: service.isMandatoryException, onRemove: service.removeException)
                    .disabled(!enabled)
                AppAddButton(title: s.autoQuitAddApp, listed: service.exceptions, onAdd: service.addException)
                    .disabled(!enabled)
                Caption("Apps on this list stay open even with no windows.")
            }
            Section(dockText.listTitle) {
                AppRows(bundleIDs: InstalledApps.sortedByName(service.dockApps), iconSize: 20,
                        removeLabel: dockText.removeButton, onRemove: service.removeDockApp)
                    .disabled(!enabled)
                AppAddButton(title: dockText.addButton,
                             listed: service.dockApps + Defaults.mandatoryAutoQuitExceptionBundleIDs,
                             emptyNote: dockText.emptyNote,
                             accepts: { AutoQuitSupport.canAllowMenuBarQuit(bundleURL: $0) },
                             onAdd: service.addDockApp)
                    .disabled(!enabled)
                Caption(dockText.caption)
            }
            NeededPermission(.accessibility, when: enabled)
        }
        .formStyle(.grouped)
    }
}
