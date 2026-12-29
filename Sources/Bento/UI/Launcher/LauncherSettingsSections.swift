// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The launcher's own settings, shown inside the Command Bar page: the AI model,
/// web search, script command folders and what the browser sources need.
struct LauncherSettingsSections: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.launcherSearchEngine) private var searchEngine = LauncherSearchEngine.google.rawValue
    @AppStorage(DefaultsKey.launcherScriptFolders) private var scriptFoldersRaw = ""
    @AppStorage(DefaultsKey.launcherRememberQuery) private var rememberQuery = false

    private var text: LauncherFeatureStrings { FeatureStrings.launcher(l10n.language) }

    var body: some View {
        AIModelSettings().settingsFormSectionAnchor(.aiModel) // Bento: built-in-ai

        Section {
            Picker(text.settingsSearchEngine, selection: $searchEngine) {
                ForEach(LauncherSearchEngine.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Toggle(text.settingsRememberQuery, isOn: $rememberQuery)
            Text(text.settingsCurrencyNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text(text.settingsSection)
        }

        Section {
            // Bento: final — tinted folder rows, and a clear first step when
            // there are none yet.
            if scriptFolders.isEmpty {
                HStack(spacing: 10) {
                    PanelIconChip(symbol: "folder.badge.plus", tint: PanelPalette.slate, size: 28)
                    Text("Pick a folder of scripts and each one becomes a launcher command.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { addScriptFolder() } label: { Label(text.settingsAddFolder, systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                }
            }
            ForEach(scriptFolders, id: \.self) { folder in
                HStack(spacing: 10) {
                    PanelIconChip(symbol: "folder.fill", tint: PanelPalette.slate, size: 24)
                    Text(folder)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(FeatureStrings.commandBar(l10n.language).removeButton) {
                        scriptFoldersRaw = scriptFolders.filter { $0 != folder }.joined(separator: "\n")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            if !scriptFolders.isEmpty {
                Button { addScriptFolder() } label: { Label(text.settingsAddFolder, systemImage: "plus") }
            }
            Text(text.settingsScriptFoldersNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text(text.settingsScriptFolders)
        }

        Section {
            Text(text.settingsBrowsersNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Full Disk Access…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Automation…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .controlSize(.small)
        } header: {
            Text(text.settingsBrowsers)
        }
    }

    private var scriptFolders: [String] {
        scriptFoldersRaw.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
    }

    /// Stored with a tilde, like the file search folders, so the list reads
    /// the same on another Mac.
    private func addScriptFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let home = NSHomeDirectory()
        var folders = scriptFolders
        for url in panel.urls {
            var path = url.path
            if path.hasPrefix(home) { path = "~" + path.dropFirst(home.count) }
            if !folders.contains(path) { folders.append(path) }
        }
        scriptFoldersRaw = folders.joined(separator: "\n")
    }
}
