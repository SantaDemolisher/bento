// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum FeatureStrings {
    static func settingsCategories(_ language: AppLanguage) -> SettingsCategoryStrings { .enUS }

    static func clipboard(_ language: AppLanguage) -> ClipboardFeatureStrings { .enUS }

    static func windowLayout(_ language: AppLanguage) -> WindowLayoutFeatureStrings { .enUS }

    static func monitorAlerts(_ language: AppLanguage) -> MonitorAlertFeatureStrings { .enUS }

    static func mixer(_ language: AppLanguage) -> MixerFeatureStrings { .enUS }

    static func whatsAppDownloads(_ language: AppLanguage) -> WhatsAppDownloadStrings {
        WhatsAppDownloadStrings.localized(language)
    }
}

struct MixerFeatureStrings {
    let hideInactiveApps = "Hide inactive apps"
    let pin = "Pin to Top"
    let unpin = "Unpin"
    let moveUp = "Move Up"
    let moveDown = "Move Down"
    /// The island runs the rows sideways, pinned ones first.
    let pinFirst = "Pin to Front"
    let moveLeft = "Move Left"
    let moveRight = "Move Right"
    let arrange = "Hold Command and drag to reorder"
    let actions = "Actions"

    static let enUS = MixerFeatureStrings()
}





struct SettingsCategoryStrings {
    let essentials = "Essentials"
    let windowsControls = "Window controls"
    let files = "Files"
    let utilities = "Utilities"
    let app = "App"
    let appManagement = "App management"

    static let enUS = SettingsCategoryStrings()
}

struct ClipboardFeatureStrings {
    let title = "Clipboard"
    let enable = "Save clipboard history"
    let caption = "Stores copied text so you can reuse it later. Everything stays local and can be cleared anytime."
    let localNote = "Everything stays on this Mac. Very large items are ignored."
    let skipSensitive = "Skip text that looks sensitive"
    let skipSensitiveCaption = "May skip ordinary text that resembles passwords or tokens. Content marked as confidential by its source app is always excluded."
    let limit = "Limit"
    let limitUnlimited = "Unlimited"
    let showInPanel = "Show in panel"
    let shortcut = "History shortcut"
    let shortcutCaption = "Opens a quick window with search, pinned items and ⌘1 to ⌘9 shortcuts for pasting into the previous app."
    let shortcutHint = "Click a row to paste it into the previous app. ⌘-click selects several; ⌘C copies without pasting."
    let clickRowShortcut = "Click row"
    let commandClickShortcut = "⌘ Click"
    let pinned = "Pinned"
    let recent = "Recent"
    let pin = "Pin"
    let unpin = "Unpin"
    let clearRecent = "Clear unpinned"
    let clearRecentKeywords = "Clear recent"
    let empty = "No saved text"
    let disabled = "Enable history to start saving copied text."
    let search = "Search copied text"
    let copy = "Copy"
    let copied = "Copied"
    let delete = "Delete item"
    let selectMultiple = "Add to pile"
    let unselectMultiple = "Remove from pile"
    let selectShortcutAction = "Select"
    let pasteSelectedFormat = "Paste %d"
    let copySelectedFormat = "Copy %d"
    let clearSelection = "Clear selection"
    let moveUp = "Move up"
    let moveDown = "Move down"
    let noResults = "No results"
    let active = "Saving new text"
    let includeImagesFiles = "Also save copied images and files"
    let includeImagesFilesCaption = "Images join the history and files are remembered as links to their location. Pin and paste them like any text item."
    let imageEntryLabel = "Image"
    let fileCountFormat = "%d files"
    let pasteImageAsFile = "Paste copied images as files"
    let pasteImageAsFileCaption = "When Finder is active, ⌘V saves a copied image as a PNG in the current folder."
    let previewLabel = "Preview"
    let edit = "Edit"
    let cancel = "Cancel"
    let save = "Save"
    let autoClearEnable = "Auto clear clipboard with a delay of"
    let autoClearSecondsSuffix = "seconds"
    let autoClearOnSleep = "Clear clipboard on computer sleep"
    let autoClearOnDisplaySleep = "Clear clipboard on display sleep"
    let autoClearOnScreenLock = "Clear clipboard on screen lock"
    let autoClearCaption = "Clears the system clipboard only. Items already saved stay in the history."
    let deleteSelectedFormat = "Delete %d"
    let menuBarPreview = "Show latest copy in the menu bar"
    let menuBarPreviewCaption = "Shows a shortened preview of your last copy next to the icon. Click it to open the history."
    let menuBarPreviewLength = "Preview length"
    let menuBarPreviewLengthSuffix = "characters"
    let clearRecentConfirmFormat = "Clear unpinned (%d)?"
    let clearRecentConfirmMessage = "Pinned items stay, and so does anything copied after this. This can’t be undone."
    let historyLayout = "History layout"
    let historyLayoutCards = "Cards"
    let historyLayoutList = "List"
    let showSourceAppIconsInList = "Show source app icons in list view"

    static let enUS = ClipboardFeatureStrings()
}

struct WindowLayoutFeatureStrings {
    let title = "Window layout"
    let caption = "Arrange windows into screen sections or move and resize them with a trackpad or mouse."
    let showInPanel = "Show in panel"
    let gestureSection = "Window dragging"
    let gestureEnable = "Move and resize by dragging"
    let gestureCaption = "On a trackpad or mouse, hold the shown modifier keys and drag anywhere inside a window."
    let gestureModifiers = "Keys to move"
    let gestureMove = "Drag to move"
    let gestureResize = "Add Shift and drag to resize"
    let gestureResizeHint = "The starting point chooses the nearest edge or corner. On a mouse, right-button drag also resizes."
    let gestureRaiseWindow = "Bring the dragged window to front"
    let shortcuts = "Shortcuts"
    let shortcutsCaption = "Use global shortcuts to arrange the active window without opening the panel."
    let permissionCaption = "Uses Accessibility only to move and resize windows."
    let noWindow = "No active window found."
    let missingPermission = "Grant Accessibility to move windows."
    let failed = "Could not move this window."
    let done = "Window arranged."
    let restored = "Window restored."
    let noRestore = "No previous layout to restore."
    let target = "Active window"
    let halves = "Halves"
    let thirds = "Thirds"
    let quarterRows = "Quarter rows"
    let quarterColumns = "Quarter columns"
    let sixths = "Sixths"
    let corners = "Corners"
    let other = "Actions"
    let leftHalf = "Left"
    let rightHalf = "Right"
    let topHalf = "Top"
    let bottomHalf = "Bottom"
    let centerHalf = "Center half"
    let leftThird = "Left 1/3"
    let centerThird = "Center 1/3"
    let rightThird = "Right 1/3"
    let leftTwoThirds = "Left 2/3"
    let rightTwoThirds = "Right 2/3"
    let centerTwoThirds = "Center 2/3"
    let topThird = "Top 1/3"
    let middleThird = "Middle 1/3"
    let bottomThird = "Bottom 1/3"
    let topTwoThirds = "Top 2/3"
    let bottomTwoThirds = "Bottom 2/3"
    let topQuarter = "Top 1/4"
    let upperMiddleQuarter = "Upper middle 1/4"
    let lowerMiddleQuarter = "Lower middle 1/4"
    let bottomQuarter = "Bottom 1/4"
    let leftQuarter = "Left 1/4"
    let leftMiddleQuarter = "Left middle 1/4"
    let rightMiddleQuarter = "Right middle 1/4"
    let rightQuarter = "Right 1/4"
    let topLeftSixth = "Top left 1/6"
    let topCenterSixth = "Top center 1/6"
    let topRightSixth = "Top right 1/6"
    let bottomLeftSixth = "Bottom left 1/6"
    let bottomCenterSixth = "Bottom center 1/6"
    let bottomRightSixth = "Bottom right 1/6"
    let topLeft = "Top left"
    let topRight = "Top right"
    let bottomLeft = "Bottom left"
    let bottomRight = "Bottom right"
    let maximize = "Maximize"
    let center = "Center"
    let nextDisplay = "Next display"
    let restore = "Restore"
    let fullScreen = "Full Screen"
    let previousDisplay = "Previous display"
    let edgeSnapEnable = "Snap windows at screen edges"
    let edgeSnapCaption = "Turn this on and drag a window title bar to a highlighted area below. A window moved by holding the modifier keys snaps too. Click an area to choose where the window goes."
    let edgeSnapSystemConflict = "macOS is using the same edges. Turn off window tiling in Desktop & Dock so Bento can take over."
    let edgeSnapOpenSystemSettings = "Open Desktop & Dock"
    let edgeSnapWaitingForSystem = "Enabled in Bento. It starts working as soon as macOS tiling is off."
    let edgeSnapUseCorner = "Use this corner"
    let edgeSnapUseEdge = "Use this edge"
    let edgeSnapAreasOnEdge = "Areas on this edge"
    let marginMaximize = "Maximize with Margin"
    let marginPerEdge = "Margin per edge"
    let gapsSection = "Gaps"
    let gapsCaption = "Space between snapped windows, and between windows and the screen edge."
    let windowGap = "Window gap"
    let screenGap = "Screen gap"
    let sideRepeatCycle = "Repeat Left or Right to cycle sizes"
    let sideRepeatCycleCaption = "Half, then two thirds, then one third on the same display. Off, with more than one display, the repeat moves the window to the next display on that side."
    let gapNone = "None"
    let gapTiny = "Tiny"
    let gapSmall = "Small"
    let gapMedium = "Medium"
    let gapLarge = "Large"
    let gapExtraLarge = "Extra large"

    static let enUS = WindowLayoutFeatureStrings()
}

struct MonitorAlertFeatureStrings {
    let section = "Alerts"
    let caption = "Alerts fire when their selected limits are reached. CPU use and temperature alerts ignore spikes shorter than about 12 seconds. Alerts for the same disk volume repeat after 6 hours, with one earlier alert if free space drops below half the selected limit. The repeat setting applies separately to each other alert."
    let notificationsDenied = "Notifications for Bento are off in System Settings, so alerts cannot appear."
    let cpu = "High CPU"
    let cpuTemperature = "High CPU temperature"
    let memory = "Critical memory pressure"
    let disk = "Low disk space"
    let battery = "Low battery"
    let cpuThreshold = "CPU above"
    let cpuTemperatureThreshold = "Temperature above"
    let diskThreshold = "Free space below"
    let batteryThreshold = "Battery below"
    let cooldown = "Repeat the same alert after"
    let cooldown2 = "2 minutes"
    let cooldown5 = "5 minutes"
    let cooldown15 = "15 minutes"
    let cooldown30 = "30 minutes"
    let cooldown60 = "1 hour"
    let cpuTitle = "High CPU"
    let cpuBodyFormat = "CPU stayed above %d%% for a few seconds."
    let cpuTemperatureTitle = "Hot CPU"
    let cpuTemperatureBodyFormat = "CPU reached %@."
    let memoryTitle = "Critical memory"
    let memoryBody = "Memory pressure reached the critical level."
    let diskTitle = "Low disk space"
    let diskBodyFormat = "%@ has less than %@%% free."
    let batteryTitle = "Low battery"
    let batteryBodyFormat = "Battery is at %d%%."
    let batteryTemperature = "High battery temperature"
    let batteryTemperatureThreshold = "Temperature above"
    let batteryTemperatureTitle = "Hot battery"
    let batteryTemperatureBodyFormat = "Battery reached %@."

    static let enUS = MonitorAlertFeatureStrings()
}





