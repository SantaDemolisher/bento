// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct AppUpdatesSettings: View {
    @ObservedObject private var updates = AppUpdatesService.shared
    @AppStorage(DefaultsKey.appUpdatesCheckFrequency)
    private var frequencyRaw = AppUpdatesSupport.CheckFrequency.off.rawValue
    @AppStorage(DefaultsKey.appUpdatesNotify) private var notify = true
    @AppStorage(DefaultsKey.appUpdatesIncludeHomebrewApps) private var includeHomebrewApps = true
    @AppStorage(DefaultsKey.appUpdatesIncludeAppStore) private var includeAppStore = true
    @AppStorage(DefaultsKey.appUpdatesIncludeOnlineCatalog)
    private var includeOnlineCatalog = true
    @AppStorage(DefaultsKey.panelUtilityAppUpdates) private var showInPanel = true

    private var text: AppUpdateStrings { FeatureStrings.appUpdates }

    var body: some View {
        Form {
            Section(text.pageTitle) {
                Caption(text.caption)
                AppUpdatesListView()
                    .padding(.vertical, 2)
            }

            Section(text.frequencyLabel) {
                Picker(text.frequencyLabel, selection: frequencyBinding) {
                    Text("Off").tag(AppUpdatesSupport.CheckFrequency.off)
                    Text("Every day").tag(AppUpdatesSupport.CheckFrequency.daily)
                    Text("Every week").tag(AppUpdatesSupport.CheckFrequency.weekly)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                if let next = updates.nextCheck {
                    Caption(String(format: text.nextCheckFormat, nextCheckText(next)))
                }
                Toggle("Tell me when an app has an update", isOn: $notify)
                    .disabled(AppUpdatesSupport.CheckFrequency.sanitized(frequencyRaw) == .off)
                    .onChange(of: notify) { _, value in
                        guard value else { return }
                        Notifier.requestPermission()
                    }
            }

            Section(text.sourcesTitle) {
                Toggle("Include Homebrew apps", isOn: $includeHomebrewApps)
                    .disabled(includeHomebrewApps && enabledSourceCount == 1)
                    .onChange(of: includeHomebrewApps) { _, _ in
                        updates.sourceSelectionDidChange()
                    }
                Toggle("Include apps from the App Store", isOn: $includeAppStore)
                    .disabled(includeAppStore && enabledSourceCount == 1)
                    .onChange(of: includeAppStore) { _, _ in
                        updates.sourceSelectionDidChange()
                    }
                Caption("Checks store versions using this Mac’s region. Apple installs these updates.")
                Toggle("Include other installed apps", isOn: $includeOnlineCatalog)
                    .disabled(includeOnlineCatalog && enabledSourceCount == 1)
                    .onChange(of: includeOnlineCatalog) { _, _ in
                        updates.sourceSelectionDidChange()
                    }
                Caption(text.includeOnlineCaption)
                Caption("If Homebrew is installed, this also runs brew info, even with Homebrew off, so its apps aren't listed twice. Homebrew may go online.")
            }

            Section {
                Toggle(text.showInPanel, isOn: $showInPanel)
            }
        }
        .formStyle(.grouped)
        .onAppear { updates.checkIfNeeded() }
    }

    private var frequencyBinding: Binding<AppUpdatesSupport.CheckFrequency> {
        Binding {
            AppUpdatesSupport.CheckFrequency.sanitized(frequencyRaw)
        } set: { frequency in
            frequencyRaw = frequency.rawValue
            AppUpdatesService.shared.syncWithPreferences()
            if frequency != .off, notify { Notifier.requestPermission() }
        }
    }

    private var enabledSourceCount: Int {
        [includeHomebrewApps, includeAppStore, includeOnlineCatalog].filter { $0 }.count
    }

    private func nextCheckText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.locale = .current
        return formatter.string(from: date)
    }
}
