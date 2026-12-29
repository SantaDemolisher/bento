// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// What dictation says: in the island beside the camera, or in a small pill when the island can't show it.
@MainActor
final class DictationDisplay: ObservableObject {
    static let shared = DictationDisplay()
    @Published private(set) var level = 0.0
    @Published private(set) var hint = ""
    @Published private(set) var symbol = "mic.fill"
    private var isLive = false

    init(level: Double = 0, hint: String = "") { self.level = level; self.hint = hint }

    func show(_ message: DictationMessage) {
        let text = DictationStrings.current
        let wasLive = isLive
        switch message {
        case .listening, .writing: isLive = true
        default: isLive = false
        }
        switch message {
        case .listening(let level, let hint): live(level, hint, "mic.fill", first: !wasLive)
        // The microphone is off by now, so its mark goes too.
        case .writing: live(0, text.writing, "character.cursor.ibeam", first: !wasLive)
        case .inserted: brief("checkmark", text.inserted)
        case .unsure: action("character.cursor.ibeam", text.unsure, text.copyText) { DictationService.shared.copyLast() }
        case .nothing: brief("waveform.slash", text.nothing)
        case .hidden: NotchService.shared.retractMicrophoneNotice(); QuickToolHUD.hideDictation()
        case .copied(let reason): full("doc.on.doc", reason)
        case .kept(let reason): action("mic.slash", reason, text.copyText) { DictationService.shared.copyLast() }
        case .problem(let problem, nil): full("mic.slash", problem)
        case .problem(let problem, .microphoneSettings?):
            action("mic.slash", problem, text.openSettings) { Permissions.shared.openMicrophoneSettings() }
        case .problem(let problem, .download?):
            action("arrow.down.circle", problem, text.download) {
                DictationService.shared.download()
                SettingsRouter.shared.request(AppFeature.dictation.settingsDestination)
            }
        case .problem(let problem, .settings?):
            action("mic.slash", problem, text.openSettings) { SettingsRouter.shared.request(AppFeature.dictation.settingsDestination) }
        }
    }

    private func live(_ level: Double, _ hint: String, _ symbol: String, first: Bool) {
        self.level = level
        self.hint = hint
        self.symbol = symbol
        if NotchService.shared.show(NotchNotice(event: .microphone, title: DictationStrings.current.title, detail: hint, symbol: symbol, level: level)) {
            QuickToolHUD.hideDictation()
        } else {
            QuickToolHUD.showDictation(replacing: first)
        }
    }

    private func brief(_ symbol: String, _ words: String) {
        if NotchService.shared.show(NotchNotice(event: .microphone, title: "", detail: words, symbol: symbol)) {
            QuickToolHUD.hideDictation()
        } else {
            QuickToolHUD.show(icon: symbol, message: words)
        }
    }

    private func full(_ symbol: String, _ words: String) {
        NotchService.shared.retractMicrophoneNotice()
        QuickToolHUD.show(icon: symbol, message: words, showsFullMessage: words.count > 30)
    }

    private func action(_ symbol: String, _ words: String, _ title: String, _ run: @escaping () -> Void) {
        NotchService.shared.retractMicrophoneNotice()
        QuickToolHUD.show(icon: symbol, message: words, actionTitle: title, action: run)
    }
}

struct DictationPill: View {
    @ObservedObject var display = DictationDisplay.shared

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: display.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.accentColor).frame(width: max(5, 64 * display.level))
                        .animation(.easeOut(duration: 0.12), value: display.level)
                }
                .frame(width: 64, height: 5)
            Text(display.hint)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
