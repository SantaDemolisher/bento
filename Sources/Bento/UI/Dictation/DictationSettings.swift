// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AVFoundation
import SwiftUI

/// Dictation's section on the Quick Tools page.
struct DictationSettings: View {
    @ObservedObject var service = DictationService.shared
    @AppStorage(DefaultsKey.dictationLanguage) private var language = ""
    @AppStorage(DefaultsKey.dictationMicrophone) private var microphone = ""
    @AppStorage(DefaultsKey.dictationWords) private var words = ""
    @State var languages: [(id: String, name: String)] = []
    @State private var microphones: [(id: String, name: String)] = []
    /// Settings restored from a newer Mac can turn dictation on where it can't run.
    var unsupported = AppFeature.dictation.hardwareUnsupportedReason
    private let text = DictationStrings.current

    var body: some View {
        if let unsupported { Section(text.title) { Caption(unsupported, .orange) } } else { controls }
    }

    private var controls: some View {
        Section(text.title) {
            Caption(text.caption)
            ShortcutPreferenceRow(role: .dictation, label: text.shortcut, alignment: .center) { service.syncWithPreferences() }
            if service.shortcutTaken { ShortcutUnavailable() }
            Picker(text.language, selection: $language) {
                Text(text.systemLanguage).tag("")
                ForEach(languages, id: \.id) { Text($0.name).tag($0.id) }
            }
            DictationModelRow(state: service.model) { service.download() }
            Picker(text.microphone, selection: $microphone) {
                Text(text.systemMicrophone).tag("")
                ForEach(microphones, id: \.id) { Text($0.name).tag($0.id) }
                if !microphone.isEmpty, !microphones.contains(where: { $0.id == microphone }) { Text(text.missingMicrophone).tag(microphone) }
            }
            SettingsToggle(text.removeFillers, DefaultsKey.dictationRemovesFillers, caption: text.removeFillersHint, together: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(text.words)
                // Autocorrect would make another word of "pnpm".
                PlainTextEditor(text: $words, fontSize: 12)
                    .padding(6)
                    .frame(height: 96)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityLabel(text.words)
                Caption(text.wordsHint)
            }
            NeededPermission(.microphone, in: .row)
            NeededPermission(.accessibility, in: .row)
        }
        .onChange(of: language) { service.lookForModel() }
        .task {
            service.lookForModel()
            // Listing microphones opens none of them and asks for nothing.
            microphones = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
                .devices.map { ($0.uniqueID, $0.localizedName) }
            guard #available(macOS 26.0, *), languages.isEmpty else { return }
            languages = await DictationModel.languages()
                .map { ($0, Locale.current.localizedString(forIdentifier: $0) ?? $0) }.sorted { $0.1 < $1.1 }
        }
    }
}

/// Whether Apple's speech model is here, and the one button that fetches it.
struct DictationModelRow: View {
    let state: DictationModelState
    var download: () -> Void = {}
    private let text = DictationStrings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(text.model) {
                switch state {
                case .ready: Label(text.modelReady, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                case .missing, .downloadFailed: Button(text.download, action: download)
                case .downloading(let part): ProgressView(value: part).frame(width: 120)
                case .unknown: ProgressView().controlSize(.small)
                case .unsupportedMac, .unsupportedLanguage: Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                }
            }
            switch state {
            case .missing: Caption(text.modelMissing + " " + text.modelDownloadHint)
            case .downloading: Caption(text.modelDownloadHint)
            case .downloadFailed: Caption(text.downloadFailed, .orange)
            case .unsupportedLanguage: Caption(text.languageUnsupported, .orange)
            case .unsupportedMac: Caption(text.macUnsupported, .orange)
            case .ready, .unknown: EmptyView()
            }
        }
    }
}
