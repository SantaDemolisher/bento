// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct QuitProtectionStrings {
    let name = "Quit & close protection"
    let description = "Protects ⌘Q and ⌘W from accidental presses"
    let intro = "Configure each shortcut independently. The original action passes only after the selected confirmation."
    let enabled = "Protect this shortcut"
    let enabledCaption = "Other Command shortcuts continue to work normally."
    let mode = "Confirmation mode"
    let hold = "Hold to confirm"
    let doublePress = "Double press"
    let extraModifier = "Require extra modifier"
    let holdDuration = "Hold duration"
    let doublePressInterval = "Double press interval"
    let modifier = "Extra modifier"
    let appScope = "Applications"
    let allApps = "All applications"
    let selectedOnly = "Selected applications only"
    let allExceptSelected = "All except selected applications"
    let exceptions = "Selected applications"
    let noExceptions = "No applications selected"
    let addApp = "Add application…"
    let feedback = "Show visual feedback"
    let accessibilityCaption = "Protection uses Accessibility to observe only ⌘Q and ⌘W globally."
    let holdQuitHUDFormat = "Hold %@ to quit"
    let holdCloseHUDFormat = "Hold %@ to close"
    let doubleQuitHUDFormat = "Press %@ again to quit"
    let doubleCloseHUDFormat = "Press %@ again to close"
    let extraQuitHUDFormat = "Use %@ to quit"
    let extraCloseHUDFormat = "Use %@ to close"
    let cancelHint = "Esc cancels"
    let releaseHint = "Release to confirm"
    let shiftKey = "Shift"
    let optionKey = "Option"
    let controlKey = "Control"

    func holdHUDFormat(for shortcut: QuitProtectionShortcut) -> String {
        shortcut == .quit ? holdQuitHUDFormat : holdCloseHUDFormat
    }

    func doubleHUDFormat(for shortcut: QuitProtectionShortcut) -> String {
        shortcut == .quit ? doubleQuitHUDFormat : doubleCloseHUDFormat
    }

    func extraHUDFormat(for shortcut: QuitProtectionShortcut) -> String {
        shortcut == .quit ? extraQuitHUDFormat : extraCloseHUDFormat
    }

    static func make(_ language: AppLanguage) -> QuitProtectionStrings {
        FeatureStrings.quitProtection(language)
    }
}

extension FeatureStrings {
    static func quitProtection(_ language: AppLanguage) -> QuitProtectionStrings { .enUS }
}

extension QuitProtectionStrings {
    static let enUS = QuitProtectionStrings()
}
