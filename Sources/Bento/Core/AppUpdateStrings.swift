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
    let upToDate = "No updates found"
    let partialUpToDate = "No updates found in this partial check"
    let coverageNote = "Checks the original sources of installed apps and a public catalog. Updates install through their original source."
    let selectAll = "Select all"
    let clearSelection = "Clear"
    let updateSelectedFormat = "Update %d"
    let updateOne = "Update"
    let appStoreBadge = "App Store"
    let frequencyLabel = "Check in the background"
    let nextCheckFormat = "Next check %@"
    let notificationBodyFormat = "%@ apps have a newer version."
    /// Used when exactly one app is waiting, so the note never reads "1 apps".
    let notificationBodyOne = "One app has a newer version."
    let showInPanel = "Show in panel"
    let sourcesTitle = "Sources"
    let openApp = "Open"
    let includeOnlineCaption = "Checks directly with app developers when supported, then uses a public catalog. The app’s own updater installs the update."
    let incompleteCheck = "Check incomplete"
    let skipVersionFormat = "Skip version %@"
    let excludeApp = "Don’t check this app"
    let addException = "Add an app that should not be checked"
    let skippedVersionFormat = "Skipped version %@"
    let removeRule = "Remove"
    let rulesHint = "Skipping a version still allows newer releases. After removing an app exclusion, use Check now to refresh it."
    let uncomparableVersions = "Versions not compared"
    let uncomparableVersionsNote = "No update is shown when an app’s own version can’t be compared with the catalog. Check for updates in the app itself."
}
