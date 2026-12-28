// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the quick toggles tab. Same contract as the other
/// FeatureStrings structs: memberwise init in declaration order, one static
/// per language, all in this file.
struct QuickToggleFeatureStrings {
    let pageTitle = "Quick toggles"
    let hubDescription = "One-click actions like dark mode and Trash"
    let panelCaption = "One-click system actions in the menu bar panel and in the quick panel."
    let darkModeToDark = "Switch to dark mode"
    let darkModeToLight = "Switch to light mode"
    let darkModeCaption = "Changes the appearance of the whole system."
    let emptyTrashTitle = "Empty the Trash"
    let emptyTrashCaption = "Removes everything from the Trash."
    let emptyTrashConfirmTitle = "Empty the Trash?"
    let emptyTrashConfirmMessage = "All items in the Trash will be removed. This cannot be undone."
    let emptyTrashConfirmButton = "Empty the Trash"
    let quitAllTitle = "Quit all apps"
    let quitOthersTitle = "Quit all apps except the front one"
    let quitAppsHeader = "Open apps"
    let quitAppsQuitAll = "Quit all"
    let quitAppsQuitAllExcept = "Quit all except %@"
    let quitAppsQuitOne = "Quit %@"
    let quitAppsFrontBadge = "Front"
    let quitAppsKeptBadge = "Kept"
    let quitAppsEmpty = "No other apps are open."
    let exceptionsTitle = "Kept apps"
    let exceptionsCaption = "Quit all leaves these apps running. Finder, Bento and Phone are always kept. You can still quit a kept app from its own row."
    let ejectTitle = "Eject all disks"
    let ejectCaption = "Safely ejects every external disk."
    let hiddenFilesShow = "Show hidden files"
    let hiddenFilesHide = "Hide hidden files"
    let desktopIconsHide = "Hide desktop icons"
    let desktopIconsShow = "Show desktop icons"
    let finderRestartCaption = "The Finder restarts to apply it."
    let lockScreenTitle = "Lock the screen"
    let lockScreenCaption = "Asks for the password to come back."
    let displayOffTitle = "Turn off the display"
    let displayOffCaption = "The Mac keeps running with the display off."
    let screenSaverTitle = "Start the screen saver"
    let screenSaverCaption = "Starts right away, on every display."
    let actionFailed = "Could not complete."
}

extension FeatureStrings {
    static func quickToggles(_ language: AppLanguage) -> QuickToggleFeatureStrings { .enUS }
}

extension QuickToggleFeatureStrings {
    static let enUS = QuickToggleFeatureStrings()
}
