// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The launcher's own settings, shown inside the Command Bar page: AI,
/// web search, script command folders and what the browser sources need.
struct LauncherSettingsSections: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.launcherAIProvider) private var provider = LauncherAIProvider.ollama.rawValue
    @AppStorage(DefaultsKey.launcherOllamaModel) private var ollamaModel = ""
    @AppStorage(DefaultsKey.launcherAnthropicModel) private var anthropicModel = LauncherAIWire.defaultAnthropicModel
    @AppStorage(DefaultsKey.launcherSearchEngine) private var searchEngine = LauncherSearchEngine.google.rawValue
    @AppStorage(DefaultsKey.launcherScriptFolders) private var scriptFoldersRaw = ""
    @AppStorage(DefaultsKey.launcherRememberQuery) private var rememberQuery = false
    @State private var ollamaModels: [String] = []
    @State private var ollamaError: String?
    @State private var keyDraft = ""
    @State private var hasKey = LauncherKeychain.anthropicKey() != nil

    private var text: LauncherFeatureStrings { FeatureStrings.launcher(l10n.language) }

    var body: some View {
        Section {
            Picker(text.settingsAIProvider, selection: $provider) {
                Text(text.settingsOllama).tag(LauncherAIProvider.ollama.rawValue)
                Text(text.settingsAnthropic).tag(LauncherAIProvider.anthropic.rawValue)
            }
            if provider == LauncherAIProvider.anthropic.rawValue {
                Picker(text.settingsModel, selection: $anthropicModel) {
                    ForEach(LauncherAIWire.anthropicModels, id: \.self) { Text($0).tag($0) }
                }
                // Bento: final — two numbered steps, or a green tick once saved.
                if hasKey {
                    HStack(spacing: 10) {
                        PanelIconChip(symbol: "key.fill", tint: .green, size: 26, filled: true)
                        Text(text.settingsAPIKeySaved)
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button(text.settingsAPIKeyRemove) {
                            if LauncherKeychain.setAnthropicKey(nil) {
                                hasKey = false
                            } else {
                                NSSound.beep()
                            }
                        }
                        .controlSize(.small)
                    }
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        SetupStepNumber(number: 1, tint: .orange, done: !keyDraft.isEmpty)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Create a key in the Anthropic Console").fontWeight(.medium)
                            Link(destination: URL(string: "https://console.anthropic.com/settings/keys")!) {
                                Label("Open the Console", systemImage: "arrow.up.right.square")
                                    .font(.callout)
                            }
                        }
                    }
                    HStack(alignment: .top, spacing: 10) {
                        SetupStepNumber(number: 2, tint: .orange, done: false)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Paste it here").fontWeight(.medium)
                            HStack {
                                SecureField(text.settingsAPIKey, text: $keyDraft)
                                    .textFieldStyle(.roundedBorder)
                                Button(FeatureStrings.snippets(l10n.language).saveButton) {
                                    hasKey = LauncherKeychain.setAnthropicKey(keyDraft) && !keyDraft.isEmpty
                                    keyDraft = ""
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                                .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            Text("It stays in your Keychain and is only sent to Anthropic.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                HStack {
                    Picker(text.settingsModel, selection: Binding(
                        get: { ollamaModels.contains(ollamaModel) ? ollamaModel : "" },
                        set: { ollamaModel = $0 }
                    )) {
                        Text("Automatic").tag("")
                        ForEach(ollamaModels, id: \.self) { Text($0).tag($0) }
                    }
                    Button(text.settingsRefreshModels) { refreshModels() }
                        .controlSize(.small)
                }
                if let ollamaError {
                    Text(ollamaError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(text.settingsAINetworkNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text(text.sourceAI)
        }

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
        .onAppear {
            if provider == LauncherAIProvider.ollama.rawValue, ollamaModels.isEmpty { refreshModels() }
        }
    }

    private var scriptFolders: [String] {
        scriptFoldersRaw.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
    }

    /// Asks Ollama for its models. Local only: 127.0.0.1.
    private func refreshModels() {
        LauncherAIClient.shared.ollamaModels { result in
            switch result {
            case .success(let models):
                ollamaModels = models
                ollamaError = models.isEmpty ? text.aiNoModel : nil
            case .failure(let error):
                ollamaError = error.message(text)
            }
        }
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
