// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The naming section of the screenshot page.
struct ScreenshotNamingSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.screenshotAutoName) private var isOn = false
    @AppStorage(DefaultsKey.screenshotAutoNameIncludesDate) private var includesDate = true
    @AppStorage(DefaultsKey.screenshotAutoNameIncludesApp) private var includesApp = true
    @AppStorage(DefaultsKey.screenshotAutoNameOverPattern) private var overPattern = false
    @AppStorage(DefaultsKey.screenshotFileNamePattern) private var pattern = ""
    @State private var excluded = Self.savedApps

    private var text: ScreenshotNamingStrings { FeatureStrings.screenshotNaming(l10n.language) }

    var body: some View {
        Section {
            Toggle(text.toggle, isOn: $isOn)
                .onChange(of: isOn) { _, _ in ScreenshotNamer.shared.syncWithPreferences() }
            Text(text.caption)
                .font(.caption)
                .foregroundStyle(.secondary)
            if isOn {
                Toggle(text.includeApp, isOn: $includesApp)
                Toggle(text.includeDate, isOn: $includesDate)
                LabeledContent(text.exampleTitle) {
                    Text(ScreenshotTitle.fileName(title: text.exampleName, app: includesApp ? "Safari" : nil,
                                                  date: includesDate ? Date() : nil, fileExtension: "png"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Toggle(text.overPattern, isOn: $overPattern)
                }
                AppBundleList(title: text.excludedTitle,
                              caption: text.excludedCaption,
                              addTitle: text.addApp,
                              removeLabel: text.removeApp,
                              bundleIDs: excluded,
                              reachesEveryApp: true,
                              onAdd: { save(excluded + [$0]) },
                              onRemove: { id in save(excluded.filter { $0 != id }) })
            }
        }
    }

    private static var savedApps: [String] {
        Defaults.sanitizedBundleIdentifierList(
            UserDefaults.standard.stringArray(forKey: DefaultsKey.screenshotAutoNameExcludedApps) ?? [])
    }

    private func save(_ apps: [String]) {
        excluded = Defaults.sanitizedBundleIdentifierList(apps)
        UserDefaults.standard.set(excluded, forKey: DefaultsKey.screenshotAutoNameExcludedApps)
    }
}
