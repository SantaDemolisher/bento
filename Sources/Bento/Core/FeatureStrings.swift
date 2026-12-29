// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The words of every feature, one line each. Each struct holds the text itself.
enum FeatureStrings {
    static let agentSessions = AgentSessionStrings()
    static let appearance = AppearanceStrings()
    static let appUpdates = AppUpdateStrings()
    static let autoQuitDockApps = AutoQuitDockAppsStrings()
    static let backup = BackupFeatureStrings()
    static let batteryTime = BatteryTimeFeatureStrings()
    static let bluetoothSleep = BluetoothSleepStrings()
    static let brightness = BrightnessFeatureStrings()
    static let cameraPreview = CameraPreviewFeatureStrings()
    static let chargingSettings = ChargingSettingsStrings()
    static let claudeAccount = ClaudeAccountStrings()
    static let clipboard = ClipboardFeatureStrings()
    static let clipboardIgnoredApps = ClipboardIgnoredAppsStrings()
    static let clipboardRetention = ClipboardRetentionStrings()
    static let codexAccounts = CodexAccountStrings()
    static let commandBar = CommandBarFeatureStrings()
    static let connectedDevices = ConnectedDevicesFeatureStrings()
    static let connectionPanels = ConnectionPanelStrings()
    static let cpuCores = CPUCoreFeatureStrings()
    static let diskExclusions = DiskExclusionStrings()
    static let diskImageInstaller = DiskImageInstallerStrings()
    static let duplicateMenuBar = DuplicateMenuBarStrings()
    static let fanControl = FanControlFeatureStrings()
    static let feedback = FeedbackStrings()
    static let finderRename = FinderRenameFeatureStrings()
    static let focusSettings = FocusSettingsStrings()
    static let generalSettings = GeneralSettingsStrings()
    static let hub = FeatureHubStrings()
    static let keepAwakeAutomation = KeepAwakeAutomationStrings()
    static let killProcess = KillProcessFeatureStrings()
    static let launcher = LauncherFeatureStrings()
    static let mediaImageConverter = MediaImageConverterStrings()
    static let menuBar = MenuBarFeatureStrings()
    static let menuBarAppearance = MenuBarAppearanceStrings()
    static let mixer = MixerFeatureStrings()
    static let mixerScreenSharing = MixerScreenSharingStrings()
    static let monitorAlerts = MonitorAlertFeatureStrings()
    static let monitorLayout = MonitorLayoutFeatureStrings()
    static let mouseButtons = MouseButtonFeatureStrings()
    static let mouseClickDebounce = MouseClickDebounceStrings()
    static let mouseExceptions = MouseExceptionStrings()
    static let notch = NotchStrings()
    static let notchActivities = NotchActivityStrings()
    static let notchAgents = NotchAgentStrings()
    static let notchCalendar = NotchCalendarStrings()
    static let notchClipboardSize = NotchClipboardSizeStrings()
    static let notchEditor = NotchEditorStrings()
    static let notchFiles = NotchFilesStrings()
    static let notchGestures = NotchGestureStrings()
    static let notchLockScreen = NotchLockScreenStrings()
    static let notchLowBattery = NotchLowBatteryStrings()
    static let notchMascot = NotchMascotStrings()
    static let notchMusicExtras = NotchMusicExtrasStrings()
    static let notchNotifications = NotchNotificationStrings()
    static let notchWatch = NotchWatchStrings()
    static let onboarding = OnboardingStrings()
    static let permissionGuide = PermissionGuideStrings()
    static let portManager = PortManagerFeatureStrings()
    static let quickToggles = QuickToggleFeatureStrings()
    static let quitProtection = QuitProtectionStrings()
    static let radialMenu = RadialMenuFeatureStrings()
    static let recentCaptures = RecentCaptureStrings()
    static let recorder = RecorderFeatureStrings()
    static let recorderExport = RecorderExportStrings()
    static let recorderExportFormat = RecorderExportFormatStrings()
    static let reminders = ReminderStrings()
    static let reviewQueue = ReviewQueueStrings()
    static let scratchpad = ScratchpadFeatureStrings()
    static let screenshot = ScreenshotFeatureStrings()
    static let screenshotNaming = ScreenshotNamingStrings()
    static let settingsCategories = SettingsCategoryStrings()
    static let settingsNavigation = SettingsNavigationStrings()
    static let shelfPromiseDelivery = ShelfPromiseDeliveryStrings()
    static let shortcuts = ShortcutSettingsStrings()
    static let siteSearch = SiteSearchStrings()
    static let snippets = SnippetFeatureStrings()
    static let superKey = SuperKeyStrings()
    static let switcherAppRules = SwitcherAppRulesStrings()
    static let wallpaper = WallpaperFeatureStrings()
    static let whatsAppDownloads = WhatsAppDownloadStrings()
    static let whatsAppOrganizer = WhatsAppOrganizerStrings()
    static let windowLayout = WindowLayoutFeatureStrings()
    static let windowLayoutIgnoredApps = WindowLayoutIgnoredAppsStrings()
    static let windowMaximizerExclusions = WindowMaximizerExclusionStrings()
    static let windowPreviewExclusions = WindowPreviewExclusionStrings()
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
}

struct SettingsCategoryStrings {
    let essentials = "Essentials"
    let windowsControls = "Window controls"
    let files = "Files"
    let utilities = "Utilities"
    let app = "App"
    let appManagement = "App management"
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
    let autoClearOnSleep = "Clear clipboard on computer sleep"
    let autoClearOnDisplaySleep = "Clear clipboard on display sleep"
    let autoClearOnScreenLock = "Clear clipboard on screen lock"
    let deleteSelectedFormat = "Delete %d"
    let menuBarPreview = "Show latest copy in the menu bar"
    let menuBarPreviewLength = "Preview length"
    let clearRecentConfirmFormat = "Clear unpinned (%d)?"
    let clearRecentConfirmMessage = "Pinned items stay, and so does anything copied after this. This can’t be undone."
    let historyLayout = "History layout"
    let historyLayoutCards = "Cards"
    let historyLayoutList = "List"
}

struct WindowLayoutFeatureStrings {
    let pointerToNextDisplay = "Move pointer to next display"
    let directional = "Shortcut + pointer layout"
    let restoreOnDrag = "Restore size when dragging a snapped window away"
    let reserveStageManager = "Reserve space for Stage Manager"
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
    let edgeSnapEnable = "Snap windows at screen edges"
    let edgeSnapCaption = "Turn this on and drag a window title bar to a highlighted area below. A window moved by holding the modifier keys snaps too. Click an area to choose where the window goes."
    let edgeSnapSystemConflict = "macOS is using the same edges. Turn off window tiling in Desktop & Dock so Bento can take over."
    let edgeSnapOpenSystemSettings = "Open Desktop & Dock"
    let edgeSnapWaitingForSystem = "Enabled in Bento. It starts working as soon as macOS tiling is off."
    let windowGap = "Window gap"
    let screenGap = "Screen gap"
    let sideRepeatCycle = "Repeat Left or Right to cycle sizes"
    let sideRepeatCycleCaption = "Half, then two thirds, then one third on the same display. Off, with more than one display, the repeat moves the window to the next display on that side."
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
    let cpuBodyFormat = "CPU stayed above %d%% for a few seconds."
    let cpuTemperatureBodyFormat = "CPU reached %@."
    let diskBodyFormat = "%@ has less than %@%% free."
    let batteryBodyFormat = "Battery is at %d%%."
    let batteryTemperature = "High battery temperature"
    let batteryTemperatureThreshold = "Temperature above"
    let batteryTemperatureBodyFormat = "Battery reached %@."
}
