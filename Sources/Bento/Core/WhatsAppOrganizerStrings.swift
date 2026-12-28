// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct WhatsAppOrganizerStrings {
    let title = "Automatic organization"
    let experimental = "Experimental"
    let description = "Moves stable WhatsApp downloads to a dedicated folder and detects exact repeat downloads."
    let enabled = "Organize automatically"
    let enabledCaption = "WhatsApp may download a moved file again. Bento cannot prevent the network download, but it can detect and discard an identical extra copy."
    let destination = "Destination folder"
    let chooseFolder = "Choose…"
    let useDefault = "Use Downloads/WhatsApp"
    let invalidDestination = "Choose a folder other than Downloads itself."
    let organization = "Folder structure"
    let flat = "No subfolders"
    let byType = "By file type"
    let byMonth = "By year and month"
    let delay = "Wait before moving"
    let minutesFormat = "%d minutes"
    let duplicateAction = "When the same file is downloaded again"
    let trashDuplicate = "Move the new copy to Trash"
    let keepBoth = "Keep both copies"
    let replaceExisting = "Replace the organized copy"
    let duplicateCaption = "Duplicates are confirmed with a private SHA-256 digest. The organized copy is rechecked before another copy is discarded."
    let organizeNow = "Organize eligible files now"
    let undo = "Undo last organization"
    let waiting = "Watching Downloads"
    let working = "Organizing WhatsApp files…"
    let resultFormat = "%1$d moved · %2$d duplicates · %3$d failed"
    let lastRunFormat = "Last organization %@: %d moved · %d duplicates · %d failed"
    let neverRun = "No organization has run yet."
    let notificationTitle = "WhatsApp organization"
    let notificationFormat = "%1$d files organized. %2$d duplicate downloads handled. %3$d failed."
    let privacyNote = "To identify exact duplicates, file bytes are read locally only while calculating a cryptographic digest. Contents and chats are never stored or uploaded."

    static func localized(_ language: AppLanguage) -> WhatsAppOrganizerStrings { .enUS }
}

extension WhatsAppOrganizerStrings {
    static let enUS = WhatsAppOrganizerStrings()
}
