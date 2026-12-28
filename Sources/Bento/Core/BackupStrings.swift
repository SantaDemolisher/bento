// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the settings backup (export and import on the Advanced page).
/// Same contract as the other FeatureStrings structs: memberwise init in
/// declaration order, one static per language, all in this file.
struct BackupFeatureStrings {
    let title = "Backup"
    let description = "Take your setup to another Mac: export every preference to a file and import it there. Your Scratchpad notes, clipboard history, Shelf items and system permissions never leave this Mac."
    let exportButton = "Export settings…"
    let importButton = "Import settings…"
    let exported = "Backup saved"
    let exportFailed = "Could not save the backup."
    let importConfirmTitle = "Import these settings?"
    let importConfirmBody = "Your current settings are replaced by the file’s and the app restarts. Nothing else on this Mac is touched."
    let importConfigFileNotice = "On relaunch, settings in your XDG file take precedence over the imported values."
    let importMissingIslandBody = "This backup has no Dynamic Island settings. This Mac’s island settings will be kept. Re-export with Bento 3.4 or newer on the other Mac to copy them. Other settings will be imported and the app will restart."
    let importAction = "Import and restart"
    let invalidFile = "This file is not a valid Bento backup."
    let configFileButton = "Save to settings file…"
    let configFileConfirmTitle = "Save to the settings file?"
    let configFileConfirmFormat = "Your current settings are written to %@ as a complete snapshot, replacing that file if it exists. Bento applies it at each launch, so save again after changing settings here."
    let configFileAction = "Save"

    var importRoutineNotice: String {
        "Imported routine schedules start off. Review each routine in Home & Routines before turning its schedule on."
    }
}

extension FeatureStrings {
    static func backup(_ language: AppLanguage) -> BackupFeatureStrings { .enUS }
}


extension BackupFeatureStrings {
    static let enUS = BackupFeatureStrings()
}
