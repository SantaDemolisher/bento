// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct SuperKeyStrings {
    let pageTitle = "Super key"
    let hubDescription = "Turns one key into the modifier combination you choose."
    let enableToggle = "Use this key as the super key"
    let enableCaption = "Hold it and press any key. Choose one or more modifiers below."
    let modifierKeysNote = "Keep this key set to its default action in System Settings › Keyboard › Modifier Keys."
    let sourceKey = "Key to hold"
    let capsLockKey = "Caps Lock"
    let rightKeyFormat = "Right %@"
    let holdHint = "Hold"
    let soloSection = "A tap on its own"
    let soloCaption = "What a quick tap does when no other key is pressed."
    let soloNothing = "Nothing"
    let soloCapsLock = "Turn capitals on and off"
    let soloEscape = "Press Escape"
    let activeNow = "Working now"
    let panelCaptionFormat = "%1$@ holds %2$@."
    let manageButton = "Set up…"
    let soloInputSource = "Switch input source; hold for Caps Lock"
    let mappingForeignMapping = "Another app’s key mapping uses the selected key. Remove it in that app: quitting it is not enough."
    let mappingSystemRefused = "macOS refused the key mapping. Reconnect the keyboard or restart the Mac, then switch this on again."
    let keyboardTapRefused = "macOS would not let Bento watch the keyboard. Turn Bento off and on in System Settings › Privacy & Security › Accessibility, then switch this on again."

    /// What to show when the key mapping was refused. Every refusal names one
    /// thing to change; none of them is visible in the key itself.
    func mappingFailure(_ failure: SuperKeyMappingFailure) -> String {
        switch failure {
        case .foreignMapping: return mappingForeignMapping
        case .systemRefused: return mappingSystemRefused
        case .keyboardTapRefused: return keyboardTapRefused
        }
    }
}

extension FeatureStrings {
    static func superKey(_ language: AppLanguage) -> SuperKeyStrings { .enUS }
}

extension SuperKeyStrings {
    func sourceLabel(_ source: SuperKeySource) -> String {
        guard let symbol = source.symbol else { return capsLockKey }
        return String(format: rightKeyFormat, symbol)
    }

    static let enUS = SuperKeyStrings()
}
