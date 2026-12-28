// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Localized strings for the scratchpad, the floating pad for short-lived text.
struct ScratchpadFeatureStrings {
    let pageTitle = "Scratchpad"
    let hubDescription = "Floating pads for short-lived notes"
    let panelCaption = "Quick notes in separate tabs"
    let openButton = "Open scratchpad"
    let placeholder = "Type anything. It saves by itself."
    let copyAll = "Copy all"
    let copied = "Copied"
    let exportAction = "Save as file"
    let exportFailed = "The file could not be saved"
    let loadFailed = "Your notes could not be opened. They were left unchanged."
    let saveFailed = "Your notes could not be saved. Copy them elsewhere before quitting."
    let clearAction = "Clear"
    let retentionTitle = "Clear on its own"
    let retentionNever = "Never"
    let retentionDay = "After a day unused"
    let retentionWeek = "After a week unused"
    let retentionMonth = "After a month unused"
    let retentionCaption = "The pad empties itself once the text goes that long without edits."
    let closeOnClickOutside = "Close when I click outside"
    let keepOpen = "Keep open"
    let backgroundOpacity = "Pad background"
    let backgroundTranslucent = "Translucent"
    let backgroundOpaque = "Opaque"
    let newPad = "New scratchpad"
    let padActions = "Scratchpad actions"
    let renamePad = "Rename scratchpad"
    let closePad = "Close scratchpad"
    let saveName = "Save"
    let cancel = "Cancel"
    let deletePadMessageFormat = "Delete “%@” and everything in it?"
    let padLimitFormat = "You can keep up to %d scratchpads"
    let previewFormatting = "Show formatting"
    let editText = "Edit text"
    /// How a task's checkbox in the formatted reading tells VoiceOver whether
    /// it is done.
    let taskDone = "Done"
    let taskNotDone = "Not done"
    let markBold = "Bold"
    let markItalic = "Italic"
    let markStrikethrough = "Strikethrough"
    let markHeading = "Heading"
    let markBullet = "Bulleted list"
    let markNumbered = "Numbered list"
    let markQuote = "Quote"
    let markCode = "Code"
    let markLink = "Link"
    let formatMarks = "Formatting"
    let textSize = "Text size"
}

extension FeatureStrings {
    static func scratchpad(_ language: AppLanguage) -> ScratchpadFeatureStrings { .enUS }
}

extension ScratchpadFeatureStrings {
    static let enUS = ScratchpadFeatureStrings()
}

extension ScratchpadFeatureStrings {
    /// One place both toolbars read their labels from, so the floating pad and
    /// the island cannot drift into calling the same mark different things.
    func label(for mark: ScratchpadMark) -> String {
        switch mark {
        case .bold: return markBold
        case .italic: return markItalic
        // Bento: notes
        case .underline: return "Underline"
        case .strikethrough: return markStrikethrough
        case .heading: return markHeading
        case .bullet: return markBullet
        case .numbered: return markNumbered
        // Bento: notes
        case .task: return "Checklist"
        case .quote: return markQuote
        case .code: return markCode
        case .link: return markLink
        }
    }
}
