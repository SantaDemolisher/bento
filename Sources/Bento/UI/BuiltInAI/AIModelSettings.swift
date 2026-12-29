// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The one choice of AI model for all of Bento, whether text leaves this Mac
/// with it, and what each model still needs. Shown on the launcher's page and
/// on the selection toolbar's, since either can be off.
struct AIModelSettings: View {
    static let searchWords = ["AI model", "Apple Intelligence", "Ollama", "Claude", "Anthropic", "API key", "Rewrite"]

    @ObservedObject private var l10n = L10n.shared
    // `LauncherAIProvider` reads these; the page redraws when they change.
    @AppStorage(DefaultsKey.launcherAIProvider) private var savedForChat = ""
    @AppStorage(DefaultsKey.launcherAIWritingProvider) private var savedForWriting = ""
    @AppStorage(DefaultsKey.launcherOllamaModel) private var ollamaModel = ""
    @AppStorage(DefaultsKey.launcherAnthropicModel) private var anthropicModel = LauncherAIWire.defaultAnthropicModel
    @State private var ollamaModels: [String] = []
    @State private var ollamaError: String?
    @State private var keyDraft = ""
    @State private var hasKey = LauncherKeychain.hasAnthropicKey
    var appleProblem = AppleModel.problem

    private var text: LauncherFeatureStrings { FeatureStrings.launcher(l10n.language) }

    var body: some View {
        let _ = (savedForChat, savedForWriting)
        let chat = LauncherAIProvider.saved(for: .chat)
        let writing = LauncherAIProvider.saved(for: .edit), rewrite = LauncherAIProvider.saved(for: .rewrite)
        let needsOllama = [chat, writing, rewrite].contains { $0.resolved(appleProblem: appleProblem) == .ollama }
        Section {
            Picker(text.settingsAIProvider, selection: Binding(get: { chat }, set: { LauncherAIProvider.save($0) })) {
                ForEach(LauncherAIProvider.choices()) { Text($0.title).tag($0) }
            }
            .onAppear(perform: refreshModels)
            Label(note(for: chat), systemImage: chat == .anthropic ? "cloud" : "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if chat != rewrite {
                HStack(spacing: 10) {
                    Text(chat == writing ? String(format: text.settingsAIRewriteFormat, rewrite.title)
                         : String(format: text.settingsAISplitFormat, chat.title, writing.title))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(String(format: text.settingsAIUseForAllFormat, chat.title)) { LauncherAIProvider.save(chat) }
                }
                .font(.callout)
                .controlSize(.small)
            }
            if chat == .automatic || chat == .apple, let appleProblem {
                HStack(spacing: 10) {
                    Label(appleProblem.rawValue, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if appleProblem == .off {
                        Button(text.aiOpenAppleSettings) { NSWorkspace.shared.open(AppleModel.settingsURL) }
                    }
                }
                .font(.callout)
                .controlSize(.small)
            }
            if chat == .anthropic { claude }
            if needsOllama || !ollamaModels.isEmpty { ollama(isNeeded: needsOllama) }
        } header: {
            Text(text.sourceAI)
        }
    }

    private func note(for choice: LauncherAIProvider) -> String {
        switch choice {
        case .automatic: return text.settingsAIAutomaticNote
        case .apple, .ollama: return text.settingsAILocalNote
        case .anthropic: return text.settingsAIRemoteNote
        }
    }

    @ViewBuilder private var claude: some View {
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
    }

    private func ollama(isNeeded: Bool) -> some View {
        Group {
            HStack {
                Picker(text.settingsOllamaModel, selection: Binding(
                    get: { ollamaModels.contains(ollamaModel) ? ollamaModel : "" },
                    set: { ollamaModel = $0 }
                )) {
                    Text("Automatic").tag("")
                    ForEach(ollamaModels, id: \.self) { Text($0).tag($0) }
                }
                Button(text.settingsRefreshModels) { refreshModels() }
                    .controlSize(.small)
            }
            if isNeeded, let ollamaError {
                Text(ollamaError)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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
}

/// Why there is no answer, with what can be done about it under it.
struct AIFailureView: View {
    @ObservedObject var session: LauncherChatSession

    var body: some View {
        if let error = session.errorMessage {
            VStack(alignment: .leading, spacing: 10) {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if !session.otherWays.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(session.otherWays) { Button($0.title, systemImage: $0.symbolName, action: $0.run) }
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}
