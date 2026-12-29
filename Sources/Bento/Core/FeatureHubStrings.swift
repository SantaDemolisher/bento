// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the Features hub and its permissions portal.
struct FeatureHubStrings {
    // Page chrome
    let pageTitle = "Features"
    let intro = "Install only what you use. Whatever you uninstall disappears from the whole app and stops loading."
    let tabPermissions = "Permissions"
    let activeCountFormat = "%1$d of %2$d features installed"      // "%1$d of %2$d features on"
    let titleDockClick = "Dock clicks"
    // Group headers
    let groupWindowsDock = "Windows and Dock"
    let groupMouseKeyboard = "Mouse and keyboard"
    let groupClipboardFiles = "Clipboard and files"
    let groupSound = "Sound"
    let groupEnergyDisplay = "Energy and display"
    let groupTools = "Tools"
    let groupMonitor = "System monitor"
    let experimentalBadge = "Experimental"
    // Permissions portal
    let permissionsIntro = "What each permission does and which features use it. Other access is requested only when you use it."
    let usedByFormat = "Used by %@"           // "Used by %@"
    let unusedBanner = "You granted this permission, but nothing that is on needs it. If you like, revoke it in System Settings."
    let openSystemSettings = "Open System Settings"
    let permFilesAndFolders = "Files & Folders"
    let permAutomationFinder = "Finder automation"
    let explainFilesAndFolders = "Lets WhatsApp downloads cleanup and the experimental organizer inspect your Downloads folder."
    let explainAudioCapture = "Lets the mixer adjust each app’s volume, the Dynamic Island bars follow the music and screen recordings include the Mac’s sound."
    // Install metaphor and the restart-to-unload card
    let footerNote = "Uninstalling deletes nothing: the feature just leaves the app and stops loading. Install it again anytime and everything returns as it was."
    let restartNote = "Features uninstalled in this session stay loaded until the app restarts. Restart to unload them from memory now."
    let restartButton = "Restart now"
    let installButton = "Install"
    let uninstallButton = "Uninstall"
    let presetConfirmFormat = "Install the %1$@ bundle and uninstall the rest? Nothing is deleted, and everything comes back with one click."
    let presetConfirmCancel = "Cancel"
    // Uninstalling the Dynamic Island while extensions of it are installed
    let notchUninstallMessageFormat = "These extensions only work inside the Dynamic Island: %@. Uninstall them too? Nothing is deleted, and everything comes back with one click."   // "…: %@. …", the installed extensions' names
    // Installed features never turned on, offered for uninstalling together
    let neverUsedTitle = "Never turned on"
    let neverUsedMessageFormat = "These features are installed but have never been on: %@. Uninstalling them makes the panel and Settings shorter. Nothing is deleted, and each one comes back with one click."   // "…: %@. …" with the feature names
}
