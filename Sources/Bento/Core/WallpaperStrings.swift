// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Wallpaper panel strings.
struct WallpaperFeatureStrings {
    let pageTitle = "Wallpaper"
    let hubDescription = "Pick a still wallpaper without opening System Settings"
    /// Sentence form for the panel layout list, whose descriptions end in a stop.
    let panelDescription = "Pick a still wallpaper without opening System Settings."
    let filterAll = "All"
    let filterOwn = "Your pictures"
    let filterApple = "Apple"
    let applyAllDisplays = "Show on all Spaces"
    let addImage = "Add image"
    let addFolder = "Add folder"
    let removeAdded = "Remove"
    let doneRemoving = "Done"
    let sourceUnavailable = "Unavailable"
    let addImagePrompt = "Choose images to keep in Bento’s wallpaper list"
    let addFolderPrompt = "Choose a folder of images to keep in Bento’s wallpaper list"
    let openSystemSettings = "Open Wallpaper settings"
    let emptyAll = "No wallpapers found"
    let emptyOwn = "No pictures added yet"
    let emptyApple = "No Apple stills found"
    let downloading = "Downloading…"
    let downloadFailed = "Could not download the wallpaper"
    let applyFailed = "Could not set the wallpaper"
    let previousPage = "Previous"
    let nextPage = "Next"
}

extension FeatureStrings {
    static func wallpaper(_ language: AppLanguage) -> WallpaperFeatureStrings { .enUS }
}

extension WallpaperFeatureStrings {
    static let enUS = WallpaperFeatureStrings()
}
