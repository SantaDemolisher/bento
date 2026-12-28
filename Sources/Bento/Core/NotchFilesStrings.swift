// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchFilesStrings {
    let archive = "Create ZIP"
    let archiveHint = "Each selected item is saved as a separate ZIP. Originals stay unchanged."
    let saved = "Saved"
    let downloadsTitle = "Downloads"
    let downloadsDescription = "See files arriving in a folder you choose, directly in the Dynamic Island."
    let downloadsHint = "Choose the folder where your browser saves downloads. Only that folder is watched."
    let chooseFolder = "Choose Folder…"
    let folderUnavailable = "This folder is unavailable. Choose it again to restore access."
    let waiting = "No files in this folder"
    let inProgress = "Downloading"
    let totalUnknown = "Total size unavailable"
    let completed = "Download complete"
    let clearFolder = "Forget Folder"
    let optimizeMedia = "Optimize media"
    let optimizeDropHint = "Drag images or one video onto the island, then drop on Optimize media to choose how to save a copy."
    let resumeMedia = "Return to media"
}

extension FeatureStrings {
    static func notchFiles(_ language: AppLanguage) -> NotchFilesStrings { NotchFilesStrings() }
}
