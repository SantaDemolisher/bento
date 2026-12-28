// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the Features hub and its permissions portal. Same contract as
/// the other FeatureStrings structs: memberwise init with labeled arguments
/// in declaration order, one static per language, all in this file.
struct FeatureHubStrings {
    // Page chrome
    let pageTitle = "Features"
    let intro = "Install only what you use. Whatever you uninstall disappears from the whole app and stops loading."
    let tabFeatures = "Features"
    let tabPermissions = "Permissions"
    let activeCountFormat = "%1$d of %2$d features installed"      // "%1$d of %2$d features on"
    let monitorAllOffNote = "With everything off, the Monitor leaves the panel and the menu bar."
    let titleDockClick = "Dock clicks"
    let titleMouseNavigation = "Side buttons"
    let titleMusicBlock = "Music app blocker"
    let titleAudioPriority = "Audio device priority"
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
    let usedByNone = "Nothing that is on uses this permission right now."
    let unusedBanner = "You granted this permission, but nothing that is on needs it. If you like, revoke it in System Settings."
    let statusGranted = "Granted"
    let statusMissing = "Not granted"
    let statusUnknown = "The app can’t check this one"
    let requestButton = "Request"
    let openSystemSettings = "Open System Settings"
    let permAccessibility = "Accessibility"
    let permScreenRecording = "Screen Recording"
    let permFullDisk = "Full Disk Access"
    let permFilesAndFolders = "Files & Folders"
    let permNotifications = "Notifications"
    let permAutomationFinder = "Finder automation"
    let permAudioCapture = "App audio"
    let explainAccessibility = "Lets features react to clicks and keys, and move windows."
    let explainScreenRecording = "Lets features show window thumbnails and read text on screen."
    let explainFullDisk = "Lets the cleaner and the uninstaller find leftover files everywhere."
    let explainFilesAndFolders = "Lets WhatsApp downloads cleanup and the experimental organizer inspect your Downloads folder."
    let explainNotifications = "Lets the app notify you about alerts you turned on."
    let explainAutomationFinder = "Lets the app ask Finder to move files for you."
    let explainAudioCapture = "Lets the mixer adjust each app’s volume, the Dynamic Island bars follow the music and screen recordings include the Mac’s sound."
    // One-line feature descriptions
    let descSwitcher = "Switch apps and windows with previews"
    let descDockPreview = "Window previews when hovering the Dock"
    let descDockClick = "Click a Dock icon to minimize or cycle windows"
    let descWindowMaximizer = "The green button maximizes instead of full screen"
    let descWindowLayout = "Arrange windows with shortcuts or edge snapping, then adjust them by dragging"
    let descAutoQuit = "Quit apps when their last window closes"
    let descScrollInverter = "Invert the mouse wheel direction"
    let descSmoothScroll = "Smooth, animated mouse scrolling"
    let descMouseNavigation = "Side mouse buttons go back and forward"
    let descMiddleClick = "Three finger click acts as a middle click"
    let descKeyboardDebounce = "Ignore accidental double key presses"
    let descClipboardHistory = "Keep a local history of what you copy"
    let descPastePlain = "Paste text without formatting"
    let descFinderCutPaste = "Cut and paste files in Finder"
    let descShelf = "Drop files on the menu bar to hold them"
    let descURLCleaner = "Copied links lose their tracking junk"
    let descMixer = "Per-app volume, pinning and custom order"
    let descSoundOutputSwitcher = "Cycle sound outputs with a shortcut"
    let descAudioPriority = "Automatically use your preferred audio devices"
    let descMicMute = "Mute the microphone from anywhere"
    let descMusicBlock = "Block music launches from detected media keys"
    let descKeepAwake = "Keep the Mac awake on demand"
    let descExtraBrightness = "Extra brightness on XDR displays"
    let descQuickLauncher = "A floating panel with your favorite tools"
    let descColorPicker = "Pick any color on screen"
    let descScreenOCR = "Copy text or QR codes from anything on screen"
    let descCleaningMode = "Lock keyboard and screen for cleaning"
    let descMediaTools = "Compress videos, images and GIFs"
    let descCleaner = "Clear caches and junk files"
    let descUninstaller = "Remove apps and their leftovers"
    let descHomebrew = "Keep Homebrew packages up to date"
    let descMonitorCPU = "Processor usage and temperature"
    let descMonitorGPU = "Graphics usage and temperature"
    let descMonitorMemory = "Memory use and pressure"
    let descMonitorNetwork = "Network speed and usage"
    let descMonitorDisk = "Disk space and activity"
    let descMonitorPower = "Battery, power and charging"
    // Install metaphor and the restart-to-unload card
    let footerNote = "Uninstalling deletes nothing: the feature just leaves the app and stops loading. Install it again anytime and everything returns as it was."
    let restartNote = "Features uninstalled in this session stay loaded until the app restarts. Restart to unload them from memory now."
    let restartButton = "Restart now"
    let installButton = "Install"
    let uninstallButton = "Uninstall"
    let installAllButton = "Install all"
    let uninstallAllButton = "Uninstall all"
    let presetsTitle = "Start with a bundle"
    let presetsCaption = "One click sets the app up for how you use your Mac. Everything else stays one click away."
    let presetEssentialName = "Essentials"
    let presetEssentialDesc = "Volume mixer, system monitor and keep awake."
    let presetWindowsName = "Windows"
    let presetWindowsDesc = "Window switcher, window layout and the Dock features."
    let presetBatteryName = "Battery and quiet"
    let presetBatteryDesc = "A lean monitor with battery, memory and processor. Nothing listens to input."
    let presetApplyButton = "Apply"
    let presetConfirmFormat = "Install the %1$@ bundle and uninstall the rest? Nothing is deleted, and everything comes back with one click."
    let presetConfirmApply = "Apply bundle"
    let presetConfirmCancel = "Cancel"
    let energyIdle = "Nothing at rest"
    let energyMouse = "Listens to the mouse"
    let energyPointer = "Listens to pointer input"
    let energyKeyboard = "Listens to the keyboard"
    let energyInputs = "Listens to mouse and keyboard"
    let energyPeriodic = "Checks on an interval"
    let energyHelp = "What the feature keeps alive while it is on. Uninstalled features load nothing at all."
    let explainAppManagement = "Lets updates replace or remove apps installed by the package manager."
    let onboardingSelectedPermissionsTitle = "Permissions for your choices"
    let onboardingNoSelectedPermissions = "You do not need to grant any permission to finish setup."
    let onboardingOtherPermissionsTitle = "Other permissions"
    let onboardingOtherPermissionsCaption = "Optional. Grant these now or later, when a feature needs them."
    // Uninstalling the Dynamic Island while extensions of it are installed
    let notchUninstallTitle = "Uninstall Dynamic Island"
    let notchUninstallMessageFormat = "These extensions only work inside the Dynamic Island: %@. Uninstall them too? Nothing is deleted, and everything comes back with one click."   // "…: %@. …", the installed extensions' names
    let notchUninstallWithExtensions = "Uninstall extensions too"
    let notchUninstallKeepExtensions = "Keep extensions"
    // Installed features never turned on, offered for uninstalling together
    let neverUsedTitle = "Never turned on"
    let neverUsedMessageFormat = "These features are installed but have never been on: %@. Uninstalling them makes the panel and Settings shorter. Nothing is deleted, and each one comes back with one click."   // "…: %@. …" with the feature names
    let neverUsedUninstall = "Uninstall these"
    let neverUsedKeep = "Keep them"
}

extension FeatureStrings {
    static func hub(_ language: AppLanguage) -> FeatureHubStrings { .enUS }
}


extension FeatureHubStrings {
    static let enUS = FeatureHubStrings()
}

