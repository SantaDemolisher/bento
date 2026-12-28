// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct AppUpdateStrings {
    let pageTitle = "App updates"
    let hubDescription = "Find and install updates for the apps you have"
    let caption = "Looks for newer versions of the apps on this Mac and helps you finish each update from its original source."
    let panelCaption = "See which apps have a newer version"
    let checkNow = "Check now"
    let checking = "Checking"
    let lastCheckFormat = "Last checked %@"
    let neverChecked = "Not checked yet"
    let upToDate = "No updates found"
    let partialUpToDate = "No updates found in this partial check"
    let coverageNote = "Checks the original sources of installed apps and a public catalog. Updates install through their original source."
    let selectAll = "Select all"
    let clearSelection = "Clear"
    let updateSelectedFormat = "Update %d"
    let updateOne = "Update"
    let openAppStore = "Open the App Store"
    let appStoreBadge = "App Store"
    let storeHint = "Opens the App Store, where this update is installed"
    let frequencyLabel = "Check in the background"
    let frequencyOff = "Off"
    let frequencyDaily = "Every day"
    let frequencyWeekly = "Every week"
    let nextCheckFormat = "Next check %@"
    let notifyToggle = "Tell me when an app has an update"
    let includeStoreToggle = "Include apps from the App Store"
    let includeStoreCaption = "Checks store versions using this Mac’s region. Apple installs these updates."
    let packageMissing = "Homebrew is not installed, so apps cannot be updated from here yet."
    let notificationBodyFormat = "%@ apps have a newer version."
    /// Used when exactly one app is waiting, so the note never reads "1 apps".
    let notificationBodyOne = "One app has a newer version."
    let showInPanel = "Show in panel"
    let homebrewBadge = "Homebrew"
    let sourcesTitle = "Sources"
    let includeHomebrewToggle = "Include Homebrew apps"
    let onlineBadge = "Online"
    let openApp = "Open"
    let openAppHint = "Opens the app so its own updater can finish"
    let includeOnlineToggle = "Include other installed apps"
    let includeOnlineCaption = "Checks directly with app developers when supported, then uses a public catalog. The app’s own updater installs the update."
    let incompleteCheck = "Check incomplete"
    let onlineUnavailable = "The online check could not be completed. Other results are still shown."
    let skipVersionFormat = "Skip version %@"
    let excludeApp = "Don’t check this app"
    let rulesTitle = "Update exceptions"
    let addException = "Add an app that should not be checked"
    let skippedVersionFormat = "Skipped version %@"
    let excludedApp = "Not checked until this rule is removed"
    let removeRule = "Remove"
    let rulesHint = "Skipping a version still allows newer releases. After removing an app exclusion, use Check now to refresh it."
    let noVisibleUpdates = "No updates outside your rules"
    let uncomparableVersions = "Versions not compared"
    let uncomparableVersionsNote = "No update is shown when an app’s own version can’t be compared with the catalog. Check for updates in the app itself."
}

extension FeatureStrings {
    static func appUpdates(_ language: AppLanguage) -> AppUpdateStrings { .enUS }
}

extension AppUpdateStrings {
    static let enUS = AppUpdateStrings()
}
