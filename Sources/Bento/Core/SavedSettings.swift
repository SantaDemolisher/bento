// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Every setting Bento saves, by the name it is saved under: `DefaultsKey.shelfEnabled`.
let DefaultsKey = SavedSettings()

/// Each setting is declared once, with its name, the value a new Mac starts
/// with and whether a settings backup carries it. The names are in people's
/// saved settings and backups, so one is never renamed.
struct SavedSettings {
    let homeRoutines = portable("homeRoutines")
    let homeLightsOutImported = local("homeLightsOutImported")
    let homeHueHost = local("homeHueHost")
    let homeHueFingerprint = local("homeHueFingerprint")
    let homeFireplaceScene = portable("homeFireplaceScene")
    let displayBrightnessLinked = portable("displayBrightnessLinked", false)
    let displayOverlayDimming = portable("displayOverlayDimming")
    let displayPresets = portable("displayPresets")
    let panelShowHome = portable("panelShowHome", true)
    let autoClickerConfiguration = portable("autoClickerConfiguration")
    let autoClickerHotkey = portable("autoClickerHotkey", GlobalShortcut.autoClickerDefault.storageValue)
    let autoClickerShortcutEnabled = portable("autoClickerShortcutEnabled", true)
    let agentUsagePin = portable("agentUsage.pin", "off")
    let agentUsageCheckStatus = portable("agentUsage.checkStatus", true)
    let agentUsageOverview = portable("agentUsage.overview", true)
    let panelShowAgentUsage = portable("panel.showAgentUsage", true)
    let fileToolsWatchAirDrop = portable("fileTools.watchAirDrop", false)
    let fileToolsOptimizeClipboard = portable("fileTools.optimizeClipboard", false)
    let fileToolsOptimizeScreenshots = portable("fileTools.optimizeScreenshots", false)
    let selectionActionsEnabled = portable("selectionActions.enabled", false)
    let selectionActionsHidden = portable("selectionActions.hiddenActions", "")
    let selectionActionsExcludedApps = portable("selectionActions.excludedApps", "")
    let selectionTranslationLanguage = portable("selectionActions.translationLanguage", "en")
    let browserRoutingRules = portable("browserRouting.rules", "")
    let browserRoutingFallback = portable("browserRouting.fallback", "")
    let browserRoutingModifier = portable("browserRouting.modifier", "option")
    let browserRoutingCleanLinks = portable("browserRouting.cleanLinks", true)
    let screenOCRTableMode = portable("screenOCR.tableMode", false)
    let panelShowFileTools = portable("panel.showFileTools", true)
    let panelShowRecall = portable("panel.showRecall", true)

    let appearance = portable("appAppearance", AppAppearance.fallback.rawValue) // AppAppearance.rawValue
    let liquidGlassEnabled = portable("liquidGlassEnabled", false) // Liquid Glass in windows and panels on macOS 26+
    // Dynamic Island glass, independently controlled
    let notchLiquidGlassEnabled = portable("notchLiquidGlassEnabled", false)
    let clamshellPreferred = portable("clamshellPreferred", false) // apply closed-lid mode to every session
    // dim the built-in display to zero while the lid is closed
    let dimScreenOnLidClose = portable("dimScreenOnLidClose", false)
    let onboardingStep = portable("onboardingStep") // resume point if onboarding is interrupted
    let featuresOnboardingVersion = portable("featuresOnboardingVersion") // last feature-tour marker handled
    let lastUpdateIntroVersion = portable("lastUpdateIntroVersion")
    let featureHubKeptFeatures = portable("featureHubKeptFeatures") // comma-joined AppFeature raw values
    let brightnessUpdatePromptState = portable("brightnessUpdatePromptState")
    let defaultDuration = portable("defaultDurationMinutes", 0) // 0 = indefinite
    let batteryLimit = portable("batteryLimitPercent", 10) // 0 = never
    let keepAwakeAutoStart = portable("keepAwakeAutoStart", false) // start Keep Awake when the app launches
    let keepAwakeRightClickToggle = portable("keepAwakeRightClickToggle", false)
    let keepAwakeAllowDisplaySleep = portable("keepAwakeAllowDisplaySleep", false)
    let keepAwakeExternalDisplay = portable("keepAwakeExternalDisplay", false)
    let keepAwakeConnectedToPower = portable("keepAwakeConnectedToPower", false)
    let keepAwakePowerDisconnectDelay = portable("keepAwakePowerDisconnectDelaySeconds", 0)
    let keepAwakeRunningApps = portable("keepAwakeRunningApps", false)
    let keepAwakeRunningAppBundleIDs = portable("keepAwakeRunningAppBundleIDs", [String]())
    // Match mode over the automation conditions: false is Any (one matching
    // condition starts a session), true is All (every enabled condition has
    // to match, and losing one ends the session). Issue #1587.
    let keepAwakeAutomationRequireAll = portable("keepAwakeAutomationRequireAll", false)
    let keepAwakePauseWhenLocked = portable("keepAwakePauseWhenLocked", false)
    // Bento: agents-awake
    let keepAwakeAgents = portable("keepAwakeAgents", false)
    let keepAwakeAgentsGrace = portable("keepAwakeAgentsGraceMinutes", 5)
    let keepAwakeSwitchUsesUntil = portable("keepAwakeSwitchUsesUntil", false) // panel switch restarts the Until chip
    let keepAwakeUntilTime = portable("keepAwakeUntilTime", 0.0) // last picked end time; 0 = none yet
    // The running manual session's end (0 = indefinite) and selected preset, if any.
    // Absent when there is no session to resume. Live state, never backed up.
    let keepAwakeSessionEnd = local("keepAwakeSessionEnd")
    let keepAwakeMouseJiggleEnabled = portable("keepAwakeMouseJiggleEnabled", false)
    let keepAwakeMouseJiggleInterval = portable("keepAwakeMouseJiggleIntervalMinutes", 5)
    let hotkeyEnabled = portable("hotkeyEnabled", true)
    let launchAtLoginWanted = portable("launchAtLoginWanted", false) // the user's choice; the system record can be lost
    let keepAwakeShortcut = portable("keepAwakeShortcut", "control+option+command:40") // GlobalShortcut storage value
    // KeepAwakeIconTint.rawValue
    let keepAwakeIconTint = portable("keepAwakeIconTint", KeepAwakeIconTint.orange.rawValue)
    // KeepAwakeActiveIcon.rawValue
    let keepAwakeActiveIcon = portable("keepAwakeActiveIcon", KeepAwakeActiveIcon.bento.rawValue)
    let showCountdown = portable("showCountdownInMenuBar", false)
    let statusItemPlacementGeneration = local("statusItemPlacementGeneration")
    // Experience flags: a restored Mac must not replay onboarding or the
    // feature intros the user has already been through.
    let hasOnboarded = portable("hasOnboarded")
    let sleepDisabledFlag = local("vorssDisabledSleep") // internal guard for pmset disablesleep
    // internal guard for closed-lid screen dimming recovery
    let dimmedDisplaySavedBrightness = local("vorssDimmedDisplaySavedBrightness")
    let scrollInverterEnabled = portable("scrollInverterEnabled", false)
    let scrollInverterHorizontalEnabled = portable("scrollInverterHorizontalEnabled", false)
    let scrollHorizontalEnabled = portable("scrollHorizontalEnabled", false)
    let scrollHorizontalModifier = portable("scrollHorizontalModifier", ScrollHorizontalModifier.shift.rawValue)
    let pinchZoomEnabled = portable("pinchZoomEnabled", false)
    let pinchZoomModifier = portable("pinchZoomModifier", ScrollZoomModifier.control.rawValue)
    let focusFollowsMouseEnabled = portable("focusFollowsMouseEnabled", false)
    let focusFollowsMouseDelay = portable(
        "focusFollowsMouseDelayMilliseconds", FocusFollowsMouseSupport.defaultDelayMilliseconds)
    let focusFollowsMouseRaise = portable("focusFollowsMouseRaise", true)
    let focusFollowsMouseWaitForStop = portable("focusFollowsMouseWaitForStop", true)
    let focusFollowsMouseExceptions = portable("focusFollowsMouseExceptions", [String]())
    let smoothScrollEnabled = portable("smoothScrollEnabled", false)
    let smoothScrollStep = portable("smoothScrollStep", 40) // pixels per wheel tick
    // every mouse wheel notch scrolls the same lines (issue #403)
    let linearScrollEnabled = portable("linearScrollEnabled", false)
    // lines per wheel notch while linear scrolling is on
    let linearScrollLines = portable("linearScrollLines", ScrollWheelSupport.defaultLinesPerNotch)
    // hold a modifier to multiply mouse wheel distance (issue #521)
    let scrollSpeedEnabled = portable("scrollSpeedEnabled", false)
    let scrollSpeedModifier = portable("scrollSpeedModifier", ScrollHorizontalModifier.option.rawValue)
    let scrollSpeedMultiplier = portable("scrollSpeedMultiplier", ScrollWheelSupport.defaultSpeedMultiplier)
    // sets HIDMouseAcceleration to -1 for mice
    let mouseAccelerationDisabled = portable("mouseAccelerationDisabled", false)
    // 0...100, higher follows the wheel sooner
    let smoothScrollResponse = portable("smoothScrollResponse", SmoothScrollSupport.defaultResponse)
    // 0...100, higher coasts the same distance out longer
    let smoothScrollCoast = portable("smoothScrollCoast", SmoothScrollSupport.defaultCoast)
    let mouseNavigationEnabled = portable("mouseNavigationEnabled", false) // side buttons trigger Back and Forward
    // extra buttons press a key combination (issue #282)
    let mouseButtonShortcutsEnabled = portable("mouseButtonShortcutsEnabled", false)
    // [button number: GlobalShortcut storage value]
    let mouseButtonShortcuts = portable("mouseButtonShortcuts", [String: String]())
    // hold a button and drag to switch Spaces (issue #1012)
    let mouseSpacesGestureEnabled = portable("mouseSpacesGestureEnabled", false)
    let mouseSpacesGestureButton = portable("mouseSpacesGestureButton", 0) // button number, 0 while none is chosen
    // the Space moves with the hand, the way natural scrolling does
    let mouseSpacesGestureFollowsDrag = portable("mouseSpacesGestureFollowsDrag", false)
    let mouseClickDebounceEnabled = portable("mouseClickDebounceEnabled", false)
    let mouseClickDebounceWindowMs = portable("mouseClickDebounceWindowMs", Defaults.defaultMouseClickDebounceWindowMs)
    let superKeyEnabled = portable("superKeyEnabled", false) // chosen key holds the configured modifiers (issue #330)
    let superKeySource = portable("superKeySource", SuperKeySource.capsLock.rawValue) // SuperKeySource raw value
    // GlobalShortcutModifiers storage tokens
    let superKeyModifiers = portable("superKeyModifiers", SuperKeySupport.defaultModifierStorageValue)
    // SuperKeySoloAction raw value
    let superKeySoloAction = portable("superKeySoloAction", SuperKeySoloAction.none.rawValue)
    // Machine state, never exported: whether the keyboard mapping is in place
    // and which source to take back after a crash.
    let superKeyMappingApplied = local("superKeyMappingApplied")
    let superKeyMappedSource = local("superKeyMappedSource")
    // One list of bundle ids per mouse feature: apps it leaves alone (issue #358).
    let smoothScrollExceptions = portable("smoothScrollExceptions", [String]())
    let linearScrollExceptions = portable("linearScrollExceptions", [String]())
    let scrollSpeedExceptions = portable("scrollSpeedExceptions", [String]())
    let scrollInverterExceptions = portable("scrollInverterExceptions", [String]())
    let mouseNavigationExceptions = portable("mouseNavigationExceptions", [String]())
    let mouseButtonExceptions = portable("mouseButtonExceptions", [String]())
    let middleClickExceptions = portable("middleClickExceptions", [String]())
    let superKeyExceptions = portable("superKeyExceptions", [String]())
    let switcherEnabled = portable("switcherEnabled", true)
    let switcherTakeOverSystemShortcuts = portable("switcherTakeOverSystemShortcuts", false)
    // Machine state, never exported: the system shortcuts this process owns,
    // so a launch after a crash can restore them. The switcher-only key is
    // what builds before the take-over was shared wrote; it is read once,
    // folded into the shared one, and then retired.
    let switcherNativeHotkeysSuppressed = local("switcherNativeHotkeysSuppressed")
    let systemShortcutsSuppressed = local("systemShortcutsSuppressed")
    // Storage keys of shortcuts the user chose to take over from macOS. A
    // preference, exported.
    let systemShortcutTakeOverKeys = portable("systemShortcutTakeOverKeys")
    let switcherShortcut = portable("switcherShortcut", "command:48") // GlobalShortcut storage value
    // GlobalShortcut storage value
    let switcherWindowShortcut = portable("switcherWindowShortcut", GlobalShortcut.switcherWindowDefault.storageValue)
    let switcherAllWindowsShortcut = portable(
        "switcherAllWindowsShortcut", GlobalShortcut.switcherAllWindowsDefault.storageValue)
    let switcherAllWindowsShortcutEnabled = portable("switcherAllWindowsShortcutEnabled", false)
    let switcherIconRowMode = portable("switcherIconRowMode", false)
    let switcherSimpleMode = portable("switcherSimpleMode", false) // app-only row without window captures
    // show one switcher entry per app (collapse all of an app's windows)
    let switcherMergeTabs = portable("switcherMergeTabs", false)
    // replaced by switcherWindowlessApps, kept so the migration can read it
    let switcherShowWindowlessFinder = portable("switcherShowWindowlessFinder", true)
    // SwitcherWindowlessApps raw value
    let switcherWindowlessApps = portable("switcherWindowlessApps", SwitcherWindowlessApps.fallback.rawValue)
    let switcherMinimizedPlacement = portable(
        "switcherMinimizedPlacement", WindowSwitchMinimizedPlacement.normal.rawValue)
    let switcherTreatHiddenAppsLikeMinimized = portable("switcherTreatHiddenAppsLikeMinimized", true)
    let switcherShowFullscreenWindows = portable("switcherShowFullscreenWindows", true)
    let switcherAppRules = portable("switcherAppRules", [String: String]()) // [bundle id: SwitcherAppRule raw value]
    // list only windows on the desktop the user is in (issue #337)
    let switcherCurrentSpaceOnly = portable("switcherCurrentSpaceOnly", false)
    // S pins the search field open, off by default so existing users typing S as a search letter see no change
    let switcherSearchPinEnabled = portable("switcherSearchPinEnabled", false)
    // show the shortcut bar under the large-icon switcher
    let switcherShowShortcutHints = portable("switcherShowShortcutHints", true)
    // milliseconds the shortcut must be held before the panel appears
    // (SwitcherSupport.appearanceDelayMillisecondsRange)
    let switcherAppearanceDelay = portable(
        "switcherAppearanceDelay", SwitcherSupport.defaultAppearanceDelayMilliseconds)
    // skip selection and reveal animations while browsing
    let switcherInstantSelection = portable("switcherInstantSelection", false)
    // pointer movement does not change the highlight; click still commits
    let switcherIgnoreHoverSelection = portable("switcherIgnoreHoverSelection", false)
    // SwitcherScreenPlacement raw value: which display the panel opens on
    let switcherScreenPlacement = portable("switcherScreenPlacement", SwitcherScreenPlacement.fallback.rawValue)
    // list only windows on the display under the pointer (issue #1391)
    let switcherCurrentDisplayOnly = portable("switcherCurrentDisplayOnly", false)
    // 0 = Auto, else the most items per row (SwitcherSupport.maxColumnsRange)
    let switcherMaxColumns = portable("switcherMaxColumns", 0)
    let minimalWindowPreviews = portable("minimalWindowPreviews", false)
    let dockPreviewEnabled = portable("dockPreviewEnabled", false)
    let dockPreviewKeepDockVisible = portable("dockPreviewKeepDockVisible", false)
    let dockPreviewRestoreAutohide = local("dockPreviewRestoreAutohide") // local crash recovery; never backed up
    let dockPreviewCurrentSpaceOnly = portable("dockPreviewCurrentSpaceOnly", false)
    // how solid the preview panel's material is drawn (DockPreviewSupport.backgroundOpacityRange)
    let dockPreviewBackgroundOpacity = portable("dockPreviewBackgroundOpacity", 1.0)
    // milliseconds the cursor must rest on a Dock icon before its panel opens
    // (DockPreviewSupport.openDelayMillisecondsRange)
    let dockPreviewOpenDelay = portable("dockPreviewOpenDelay", DockPreviewSupport.defaultOpenDelayMilliseconds)
    // the preview card's close button quits the owning app instead of closing one window
    let dockPreviewQuitAppOnClose = portable("dockPreviewQuitAppOnClose", false)
    // order Dock Preview windows by ascending window ID (creation proxy) instead of last use
    let dockPreviewOrderByCreation = portable("dockPreviewOrderByCreation", false)
    // click the active app's Dock icon to minimize its windows
    let dockClickMinimize = portable("dockClickMinimize", false)
    let dockClickHide = portable("dockClickHide", false) // click the active app's Dock icon to hide the app
    // click the active app's Dock icon to cycle through its windows
    let dockClickCycleWindows = portable("dockClickCycleWindows", false)
    // keeps macOS from rearranging Spaces by recent use (Dock mru-spaces)
    let spacesOrderEnabled = portable("spacesOrderEnabled", false)
    // The Space arrangement setting to put back, and a Dock restart still
    // owed, belong to this Mac's Dock.
    // local recovery; never backed up: "absent" or "on", the mru-spaces state to put back, or "off" when there was
    // nothing to put back
    let spacesOrderRestore = local("spacesOrderRestore")
    // local recovery; never backed up: "<Dock pid>" (3.6.8 appended more fields), the Dock process that owes the
    // restart reading a written mru-spaces
    let spacesOrderRestartPending = local("spacesOrderRestartPending")
    // three-finger PHYSICAL click on the trackpad acts as a middle click
    let middleClickEnabled = portable("middleClickEnabled", false)
    // 0 = off (default); 3 or 4 = a light tap with that many fingers also middle-clicks (issue #161)
    let middleClickTapFingers = portable("middleClickTapFingers", 0)
    // dock preview thumbnail size (once shared with the app switcher)
    let previewSize = portable("previewSize", "normal")
    let switcherPreviewSize = portable("switcherPreviewSize", "normal") // app switcher thumbnail size
    let autoCheckUpdates = portable("autoCheckUpdates", true)
    let includeBetaUpdates = portable("includeBetaUpdates", false)
    // release notes before downloading an update
    let showReleaseNotesBeforeUpdate = portable("showReleaseNotesBeforeUpdate", true)
    let appVolumes = portable("appVolumes") // [bundle id: 0...2]
    // appVolumes hold slider positions, not gains; travels with them so an older backup converts on restore
    let appVolumesArePositions = portable("appVolumesArePositions")
    let appOutputDevices = portable("appOutputDevices") // [bundle id: audio device UID]
    // bundle ids explicitly allowed to process call audio despite screen-sharing echo
    let mixerCallAppVolumeEnabled = portable("mixerCallAppVolumeEnabled")
    // retired: all-apps output saved by 3.4.1 betas
    let mixerUniversalOutputDevice = local("mixerUniversalOutputDevice")
    let mixerShowFinder = portable("mixerShowFinder", true)
    let mixerAppArrangement = portable("mixerAppArrangement", "")
    let mixerHideInactiveApps = portable("mixerHideInactiveApps", false)
    // [persistence id: display name] kept out of the mixer list (issue #300)
    let mixerHiddenApps = portable("mixerHiddenApps")
    let mixerLowerVolumeOnHeadphonesDisconnect = portable("mixerLowerVolumeOnHeadphonesDisconnect", false)
    let mixerHeadphonesDisconnectVolumePercent = portable(
        "mixerHeadphonesDisconnectVolumePercent", Defaults.defaultMixerHeadphonesDisconnectVolumePercent)
    // one-time: volumes below 10% were rewritten before silence became a choice
    let mixerHeadphonesDisconnectSilenceAllowed = portable("mixerHeadphonesDisconnectSilenceAllowed", false)
    let preciseVolumeRollerEnabled = portable("preciseVolumeRollerEnabled", false)
    let soundOutputSwitcherEnabled = portable("soundOutputSwitcherEnabled", false)
    let soundOutputSwitcherShortcut = portable(
        "soundOutputSwitcherShortcut", GlobalShortcut.soundOutputSwitcherDefault.storageValue)
    let soundOutputSwitcherDeviceUIDs = portable("soundOutputSwitcherDeviceUIDs")
    // Audio device priority: ordered output and microphone lists the feature
    // enforces automatically when its enable flags are on.
    // The feature itself ships uninstalled. On first install both halves
    // work immediately; an explicit off choice is persisted and wins over
    // these registered defaults on later launches or reinstalls.
    let audioPriorityOutputEnabled = portable("audioPriorityOutputEnabled", true)
    let audioPriorityInputEnabled = portable("audioPriorityInputEnabled", true)
    let audioPriorityOutputUIDs = portable("audioPriorityOutputUIDs", [String]()) // [String] ordered device UIDs
    let audioPriorityInputUIDs = portable("audioPriorityInputUIDs", [String]()) // [String] ordered device UIDs
    // [uid: name] last-known names
    let audioPriorityDeviceNames = portable("audioPriorityDeviceNames", [String: String]())
    let preferredInputDevice = portable("preferredInputDevice") // audio input device UID
    let finderCutPasteEnabled = portable("finderCutPasteEnabled")
    let finderCutPasteShowHUD = portable("finderCutPasteShowHUD", true)
    let finderRenameEnabled = portable("finderRenameEnabled", false)
    let finderRenameShortcut = portable("finderRenameShortcut", GlobalShortcut.finderRenameDefault.storageValue)
    let diskImageInstallerTrashesDownload = portable("diskImageInstallerTrashesDownload", true)
    let diskImageInstallerRevealsApp = portable("diskImageInstallerRevealsApp", false)
    let finderPasteImageAsFile = portable("finderPasteImageAsFile", false)
    let diskImageInstallerUseUserApplications = portable("diskImageInstallerUseUserApplications", false)
    let autoQuitEnabled = portable("autoQuitEnabled")
    // Finder never benefits from being "quit" (it just relaunches), so
    // it's excepted out of the box.
    // [bundle id] kept running
    let autoQuitExceptions = portable("autoQuitExceptions", Defaults.mandatoryAutoQuitExceptionBundleIDs)
    // [bundle id] menu bar apps explicitly allowed to quit in the Dock
    let autoQuitDockApps = portable("autoQuitDockApps", [String]())
    // Quit/close protection: each shortcut owns its full configuration and app list.
    let quitProtectionQuitEnabled = portable("quitProtectionQuitEnabled", false)
    let quitProtectionQuitMode = portable("quitProtectionQuitMode", QuitProtectionMode.hold.rawValue)
    let quitProtectionQuitHoldDurationMs = portable(
        "quitProtectionQuitHoldDurationMs", QuitProtectionSupport.defaultHoldDurationMilliseconds)
    let quitProtectionQuitDoubleIntervalMs = portable(
        "quitProtectionQuitDoubleIntervalMs", QuitProtectionSupport.defaultDoublePressIntervalMilliseconds)
    let quitProtectionQuitExtraModifier = portable(
        "quitProtectionQuitExtraModifier", QuitProtectionExtraModifier.shift.rawValue)
    let quitProtectionQuitScope = portable("quitProtectionQuitScope", QuitProtectionScope.all.rawValue)
    let quitProtectionQuitExceptions = portable("quitProtectionQuitExceptions", [String]())
    let quitProtectionQuitShowFeedback = portable("quitProtectionQuitShowFeedback", true)
    let quitProtectionCloseEnabled = portable("quitProtectionCloseEnabled", false)
    let quitProtectionCloseMode = portable("quitProtectionCloseMode", QuitProtectionMode.hold.rawValue)
    let quitProtectionCloseHoldDurationMs = portable(
        "quitProtectionCloseHoldDurationMs", QuitProtectionSupport.defaultHoldDurationMilliseconds)
    let quitProtectionCloseDoubleIntervalMs = portable(
        "quitProtectionCloseDoubleIntervalMs", QuitProtectionSupport.defaultDoublePressIntervalMilliseconds)
    let quitProtectionCloseExtraModifier = portable(
        "quitProtectionCloseExtraModifier", QuitProtectionExtraModifier.shift.rawValue)
    let quitProtectionCloseScope = portable("quitProtectionCloseScope", QuitProtectionScope.all.rawValue)
    let quitProtectionCloseExceptions = portable("quitProtectionCloseExceptions", [String]())
    let quitProtectionCloseShowFeedback = portable("quitProtectionCloseShowFeedback", true)
    let shelfEnabled = portable("shelfEnabled")
    // When the shelf is on, the shake gesture is on too (still toggleable).
    let shelfShortcutEnabled = portable("shelfShortcutEnabled", true)
    let shelfShortcut = portable("shelfShortcut", "control+option+command:2") // GlobalShortcut storage value
    let shelfShakeToOpen = portable("shelfShakeToOpen", true)
    // On by default (owner's call): it costs nothing until the shelf itself
    // is on, and then the shelf lives handily under the menu bar icon.
    let shelfDropZoneEnabled = portable("shelfDropZoneEnabled", true)
    // ShelfDockPlacement raw value
    let shelfDockPlacement = portable("shelfDockPlacement", ShelfDockPlacement.menuBar.rawValue)
    // New Shelf behavior stays opt-in for existing users.
    let shelfEdgeDragEnabled = portable("shelfEdgeDragEnabled", false)
    // Closing after a drop is new behavior, so it arrives OFF for people
    // who already rely on the panel staying put; removing after a drop
    // keeps the value shipped releases always had.
    let shelfCloseAfterDrop = portable("shelfCloseAfterDrop", false)
    let shelfRemoveAfterDrop = portable("shelfRemoveAfterDrop", true)
    let shelfClearOnClose = portable("shelfClearOnClose", false)
    let shelfShortcutAddsFinderSelection = portable("shelfShortcutAddsFinderSelection", false)
    // [bundle id] blocks automatic opening only
    let shelfAutomaticExclusions = portable("shelfAutomaticExclusions", [String]())
    let extraBrightnessEnabled = portable("extraBrightnessEnabled", false)
    let extraBrightnessLevel = portable("extraBrightnessLevel", 100) // Int percent 0-100
    let brightnessControlEnabled = portable("brightnessControlEnabled", false) // sliders for every display
    // brightness keys act on the display under the pointer
    let brightnessKeysEnabled = portable("brightnessKeysEnabled", false)
    let brightnessOSDEnabled = portable("brightnessOSDEnabled", false) // brightness adjustment overlay
    // Double percent of the monitor's range per key press
    let ddcVolumeStep = portable("ddcVolumeStep", MonitorVolumeKeySettings.defaultStepPercent)
    let ddcVolumeMinimum = portable("ddcVolumeMinimum", 0) // Int percent the volume keys stop at
    let ddcVolumeMaximum = portable("ddcVolumeMaximum", 100) // Int percent the volume keys stop at
    // BrightnessSupport.KeyStep raw value
    let brightnessKeyStep = portable("brightnessKeyStep", BrightnessSupport.KeyStep.standard.rawValue)
    let displayBrightnessShortcutsEnabled = portable("displayBrightnessShortcutsEnabled", false)
    let displayBrightnessDecreaseShortcut = portable("displayBrightnessDecreaseShortcut", "shift+command:27")
    let displayBrightnessIncreaseShortcut = portable("displayBrightnessIncreaseShortcut", "shift+command:24")
    let keyboardBrightnessShortcutsEnabled = portable("keyboardBrightnessShortcutsEnabled", false)
    let keyboardBrightnessDecreaseShortcut = portable("keyboardBrightnessDecreaseShortcut", "option+command:27")
    let keyboardBrightnessIncreaseShortcut = portable("keyboardBrightnessIncreaseShortcut", "option+command:24")
    // Per-monitor connection paths that accept brightness writes but never
    // answer reads. Kept local so wake handling does not repeatedly probe a
    // sensitive display path.
    // DDC capability belongs to one physical monitor on one Mac port.
    let brightnessDDCWriteOnlyPaths = local("brightnessDDCWriteOnlyPaths")
    let displayVolumeEnabled = portable("displayVolumeEnabled", false) // speakers built into external monitors
    let displayVolumeKeysEnabled = portable("displayVolumeKeysEnabled", false) // volume keys reach those speakers
    // Per-monitor connection paths whose display answered the audio controls
    // with no speakers behind them. Remembered for the same reason as the
    // write-only paths: two extra reads on a bus paced in tens of
    // milliseconds are not worth repeating on every scan.
    // Speaker probe verdicts: the same stated reason as the write-only paths.
    let displayAudioSilentPaths = local("displayAudioSilentPaths")
    // Set once the paths cached before paired discovery requests have been
    // dropped, so a monitor written off then is classified again exactly once.
    // Restoring it would skip the one-time recheck of the cache above on
    // a Mac that still holds its own stale verdicts.
    let brightnessDDCWriteOnlyPathsRechecked = local("brightnessDDCWriteOnlyPathsRechecked")
    // The read checksum fix needs its own recheck even if the paired-request
    // migration already ran and cached the monitor as write-only again.
    let brightnessDDCReadChecksumRechecked = local("brightnessDDCReadChecksumRechecked")
    // Monitors behind an MCDP29XX HDMI converter were probed at an address
    // it swallows; recheck them once now that it is addressed.
    let brightnessDDCHDMIConverterRechecked = local("brightnessDDCHDMIConverterRechecked")
    /// A beta already installed the companion for this Command Bar user, once.
    let notchMascotBetaInstalled = local("notchMascotBetaInstalled")
    // Per-monitor connection paths a person has told this app to dim in
    // software: the only way to know a write-only channel swallows its writes
    // is to watch the panel, which no probe can do. Issue #1589.
    let brightnessForcedSoftwarePaths = local("brightnessForcedSoftwarePaths")
    // Per-monitor connections where the lower end of the brightness slider
    // also dims the picture below the panel's hardware minimum.
    let brightnessExtendedDimmingPaths = local("brightnessExtendedDimmingPaths")
    // Displays this app switched off, so a run that ends without putting them
    // back can be repaired on the next start instead of needing a replug.
    let displaysSwitchedOff = local("displaysSwitchedOff")
    // Identity saved before disabling each display, kept separate so older
    // versions can still read the repair list of display numbers.
    let displaysSwitchedOffFingerprints = local("displaysSwitchedOffFingerprints")
    // Set while a start is under way and cleared once the app has run
    // healthily for a while, or when it is quit properly. Found still set at
    // the next start, it means the previous one died on the way up.
    let startupDidNotFinish = local("startupDidNotFinish")
    let bluetoothSleepEnabled = portable("bluetoothSleepEnabled", false)
    let bluetoothSleepRestoreOnWake = portable("bluetoothSleepRestoreOnWake", true)
    // Set only while Bento owes a Bluetooth restore, so a Mac shut down
    // while asleep still gets it back on the next launch.
    // A Bluetooth restore owed by one sleeping Mac means nothing on another.
    let bluetoothSleepRestorePending = local("bluetoothSleepRestorePending", false)
    let musicBlockEnabled = portable("musicBlockEnabled", false)
    let musicBlockReplacementPath = local("musicBlockReplacementPath", "") // app bundle path ("" = none)
    // play after Play/Pause opens the replacement
    let musicBlockPlayReplacement = portable("musicBlockPlayReplacement", true)
    let cleanerScheduleFrequency = portable("cleanerScheduleFrequency", "off") // off | daily | weekly
    let cleanerScheduleHour = portable("cleanerScheduleHour", 9)
    let cleanerScheduleMinute = portable("cleanerScheduleMinute", 0)
    let cleanerScheduleWeekday = portable("cleanerScheduleWeekday", 2) // 1 Sunday ... 7 Saturday
    let cleanerScheduleNotify = portable("cleanerScheduleNotify", true)
    let cleanerLastAutoRun = local("cleanerLastAutoRun", 0.0) // Double, epoch seconds
    let cleanerLastAutoFreed = local("cleanerLastAutoFreed", 0) // Int bytes
    let cleanerLastAutoFailed = local("cleanerLastAutoFailed", 0) // Int items left in place
    // Int, 0 = off
    let cleanerScreenshotAgeDays = portable("cleanerScreenshotAgeDays", CleanerPolicy.defaultScreenshotAgeDays)
    // Confirmed WhatsApp downloads in the top level of ~/Downloads.
    let whatsAppDownloadsEnabled = portable("whatsAppDownloadsEnabled", false)
    let whatsAppDownloadsAutomaticEnabled = portable("whatsAppDownloadsAutomaticEnabled", false)
    // comma-joined category ids
    let whatsAppDownloadsCategories = portable("whatsAppDownloadsCategories", "image,video,audio")
    let whatsAppDownloadsRetentionDays = portable("whatsAppDownloadsRetentionDays", 7)
    let whatsAppDownloadsNotify = portable("whatsAppDownloadsNotify", true)
    let whatsAppDownloadsIncludeExisting = portable("whatsAppDownloadsIncludeExisting", false)
    let whatsAppDownloadsAutomaticStartDate = local("whatsAppDownloadsAutomaticStartDate", 0.0)
    let whatsAppDownloadsLastAutoRun = local("whatsAppDownloadsLastAutoRun", 0.0)
    let whatsAppDownloadsLastCleanup = local("whatsAppDownloadsLastCleanup", 0.0)
    let whatsAppDownloadsLastCleanupCount = local("whatsAppDownloadsLastCleanupCount", 0)
    let whatsAppDownloadsLastCleanupBytes = local("whatsAppDownloadsLastCleanupBytes", 0)
    let whatsAppDownloadsLastCleanupFailed = local("whatsAppDownloadsLastCleanupFailed", 0)
    let whatsAppDownloadsLastCleanupAutomatic = local("whatsAppDownloadsLastCleanupAutomatic", false)
    let whatsAppDownloadsExclusions = local("whatsAppDownloadsExclusions", [String]()) // device:inode ids
    let whatsAppDownloadsAccessConfirmed = local("whatsAppDownloadsAccessConfirmed", false)
    // Experimental organizer for confirmed WhatsApp downloads.
    let whatsAppOrganizerEnabled = portable("whatsAppOrganizerEnabled", false)
    let whatsAppOrganizerDestinationPath = local("whatsAppOrganizerDestinationPath", "")
    let whatsAppOrganizerDelayMinutes = portable("whatsAppOrganizerDelayMinutes", 5)
    let whatsAppOrganizerCategories = portable(
        "whatsAppOrganizerCategories", "image,video,audio,document,archive,other")
    let whatsAppOrganizerLayout = portable("whatsAppOrganizerLayout", "flat")
    let whatsAppOrganizerDuplicateAction = portable("whatsAppOrganizerDuplicateAction", "trashNew")
    let whatsAppOrganizerRecords = local("whatsAppOrganizerRecords", Data())
    let whatsAppOrganizerUndoTransaction = local("whatsAppOrganizerUndoTransaction", Data())
    let whatsAppOrganizerLastRun = local("whatsAppOrganizerLastRun", 0.0)
    let whatsAppOrganizerLastMoved = local("whatsAppOrganizerLastMoved", 0)
    let whatsAppOrganizerLastDuplicates = local("whatsAppOrganizerLastDuplicates", 0)
    let whatsAppOrganizerLastFailed = local("whatsAppOrganizerLastFailed", 0)
    let settingsWindowWidth = local("settingsWindowWidth") // last user-chosen content size (0 = unset)
    let settingsWindowHeight = local("settingsWindowHeight")
    let shelfItems = local("shelfItems") // Data: [ShelfPersistedItem] JSON
    let urlCleanerEnabled = portable("urlCleanerEnabled", false)
    let urlCleanerCustomParameters = portable("urlCleanerCustomParameters", "")
    let urlCleanerSiteParameters = portable("urlCleanerSiteParameters", "") // host|name pairs added to one site
    // built-in host|name pairs switched off
    let urlCleanerDisabledParameters = portable("urlCleanerDisabledParameters", "")
    let windowMaximizeEnabled = portable("windowMaximizeEnabled", false)
    // [bundle id] whose green button stays native
    let windowMaximizeExcludedApps = portable("windowMaximizeExcludedApps", [String]())
    let keyboardDebounceEnabled = portable("keyboardDebounceEnabled", false)
    let keyboardDebounceWindowMs = portable("keyboardDebounceWindowMs", Defaults.defaultKeyboardDebounceWindowMs)
    let keyboardDebounceKeyWindows = portable("keyboardDebounceKeyWindows", "") // comma-separated keyCode:ms
    let panelUtilityCleaning = portable("panelUtilityCleaning", true)
    let cleaningModeKeepScreenVisible = portable("cleaningModeKeepScreenVisible", false)
    let panelUtilityURLCleaner = portable("panelUtilityURLCleaner", true)
    let panelUtilityUninstaller = portable("panelUtilityUninstaller", true)
    let uninstallerCommandBarEnabled = portable("uninstallerCommandBarEnabled", false)
    let uninstallerWatchesTrash = portable("uninstallerWatchesTrash", false)
    let killProcessCommandBarEnabled = portable("killProcessCommandBarEnabled", true)
    let killProcessGroupRelated = portable("killProcessGroupRelated", true)
    let killProcessSortBy = portable("killProcessSortBy", "cpu") // cpu | memory | name | pid
    let killProcessSortAscending = portable("killProcessSortAscending", false)
    let panelUtilityCleaner = portable("panelUtilityCleaner", true)
    let panelUtilityHomebrew = portable("panelUtilityHomebrew", true)
    let homebrewGroupDependencies = portable("homebrewGroupDependencies", true)
    let panelUtilityAppUpdates = portable("panelUtilityAppUpdates", true)
    // The list itself costs nothing until it is opened; only the
    // background check keeps a timer, so it starts off.
    // off | daily | weekly
    let appUpdatesCheckFrequency = portable("appUpdatesCheckFrequency", AppUpdatesSupport.CheckFrequency.off.rawValue)
    let appUpdatesIncludeHomebrewApps = portable("appUpdatesIncludeHomebrewApps", true)
    let appUpdatesIncludeAppStore = portable("appUpdatesIncludeAppStore", true)
    let appUpdatesIncludeOnlineCatalog = portable("appUpdatesIncludeOnlineCatalog", true)
    let appUpdatesNotify = portable("appUpdatesNotify", true)
    let appUpdatesRules = portable("appUpdatesRules", "[]") // JSON, portable bundle-ID rules
    // When the last check ran and what it found belong to one Mac.
    let appUpdatesLastCheck = local("appUpdatesLastCheck", 0.0) // Double, epoch seconds
    let appUpdatesLastCount = local("appUpdatesLastCount", 0)
    // Findings already announced once, so a pending update nobody installs
    // does not speak up again after every relaunch.
    let appUpdatesNotifiedIDs = local("appUpdatesNotifiedIDs", [String]())
    let panelUtilityMedia = portable("panelUtilityMedia", true)
    let panelUtilityClipboard = portable("panelUtilityClipboard", true)
    let panelUtilityWindowLayout = portable("panelUtilityWindowLayout", true)
    let panelControlMouseScroll = portable("panelControlMouseScroll", true)
    let panelControlFocusFollowsMouse = portable("panelControlFocusFollowsMouse", true)
    let panelControlMouseNavigation = portable("panelControlMouseNavigation", true)
    let panelControlSwitcher = portable("panelControlSwitcher", true)
    let panelControlDockPreview = portable("panelControlDockPreview", true)
    let panelControlCutPaste = portable("panelControlCutPaste", true)
    let panelControlAutoQuit = portable("panelControlAutoQuit", true)
    let panelControlShelf = portable("panelControlShelf", true)
    let panelControlWindowMaximize = portable("panelControlWindowMaximize", true)
    let panelControlKeyDebounce = portable("panelControlKeyDebounce", true)
    let panelControlDockClick = portable("panelControlDockClick", true)
    let panelControlDockClickHide = portable("panelControlDockClickHide", true)
    let panelControlDockClickCycle = portable("panelControlDockClickCycle", true)
    let panelControlMiddleClick = portable("panelControlMiddleClick", true)
    let panelControlTextSnippets = portable("panelControlTextSnippets", true)
    let panelControlSuperKey = portable("panelControlSuperKey", true)
    let panelControlRadialMenu = portable("panelControlRadialMenu", true)
    let panelControlMouseButtonShortcuts = portable("panelControlMouseButtonShortcuts", true)
    let panelControlMouseAcceleration = portable("panelControlMouseAcceleration", true)
    let panelControlLinearScroll = portable("panelControlLinearScroll", true)
    let panelControlSmoothScroll = portable("panelControlSmoothScroll", true)
    let panelControlMouseClickDebounce = portable("panelControlMouseClickDebounce", true)
    let panelControlSpacesOrder = portable("panelControlSpacesOrder", true)
    // Quick-control categories start collapsed and remember being opened.
    let panelControlWindowsExpanded = portable("panelControlWindowsExpanded", false)
    let panelControlInputExpanded = portable("panelControlInputExpanded", false)
    let panelControlFilesExpanded = portable("panelControlFilesExpanded", false)
    // Show/hide whole panel sections that have no monitorShow* key of their own.
    let panelShowKeepAwake = portable("panelShowKeepAwake", true)
    let panelShowBluetooth = portable("panelShowBluetooth", true)
    let mixerEqualizerPreset = portable("mixerEqualizerPreset", 0)
    let bluetoothConnectionHUD = portable("bluetoothConnectionHUD", false)
    let bluetoothDeviceShortcuts = portable("bluetoothDeviceShortcuts")
    let panelShowWiFi = portable("panelShowWiFi", true)
    let panelShowBrightness = portable("panelShowBrightness", true)
    let panelShowUtilities = portable("panelShowUtilities", true)
    let panelShowControls = portable("panelShowControls", true)
    let panelShowToggles = portable("panelShowToggles", true)
    let panelShowWallpaper = portable("panelShowWallpaper", true)
    // Quick toggles tab: per-action visibility (the order lives in panelToggleOrder).
    let panelToggleDarkMode = portable("panelToggleDarkMode", true)
    let panelToggleKeyboardLight = portable("panelToggleKeyboardLight", true)
    // Keep the existing storage key so moving the row preserves its visibility choice.
    let panelToggleMicMute = portable("panelUtilityMicMute", true)
    let panelToggleEmptyTrash = portable("panelToggleEmptyTrash", true)
    let panelToggleQuitAllApps = portable("panelToggleQuitAllApps", true)
    let panelToggleEjectDisks = portable("panelToggleEjectDisks", true)
    let panelToggleHiddenFiles = portable("panelToggleHiddenFiles", true)
    let panelToggleDesktopIcons = portable("panelToggleDesktopIcons", true)
    let panelToggleLockScreen = portable("panelToggleLockScreen", true)
    let panelToggleDisplayOff = portable("panelToggleDisplayOff", true)
    let panelToggleScreenSaver = portable("panelToggleScreenSaver", true)

    // System monitor — live metrics shown next to the menu bar icon (opt-in).
    let menuBarCPU = portable("menuBarCPU")
    let menuBarGPU = portable("menuBarGPU")
    let menuBarMemory = portable("menuBarMemory")
    let menuBarCPUTemperature = portable("menuBarCPUTemperature", false)
    let menuBarGPUTemperature = portable("menuBarGPUTemperature", false)
    let menuBarBatteryTemperature = portable("menuBarBatteryTemperature", false)
    let menuBarNetwork = portable("menuBarNetwork")
    let menuBarDiskUsage = portable("menuBarDiskUsage", false)
    let menuBarDiskActivity = portable("menuBarDiskActivity", false)
    let menuBarBattery = portable("menuBarBattery")
    let menuBarBatteryTime = portable("menuBarBatteryTime", false)
    let menuBarPeripheralBattery = portable("menuBarPeripheralBattery", false)
    let menuBarConnectedDevices = portable("menuBarConnectedDevices", false)
    let menuBarPower = portable("menuBarPower")
    let menuBarFanSpeed = portable("menuBarFanSpeed", false)
    let menuBarPreset = portable("menuBarPreset", "dense") // dense
    // owner's call: compact by default in 3.1.8
    let menuBarMetricSpacing = portable("menuBarMetricSpacing", "compact") // standard | compact
    let menuBarMetricAppearance = portable("menuBarMetricAppearance", "values") // values | bars
    let menuBarUsageBarNormalColor = portable("menuBarUsageBarNormalColor", "#64D2FF") // #RRGGBB
    let menuBarUsageBarElevatedColor = portable("menuBarUsageBarElevatedColor", "#FFD60A") // #RRGGBB
    let menuBarUsageBarCriticalColor = portable("menuBarUsageBarCriticalColor", "#FF453A") // #RRGGBB
    let menuBarUsageBarMediumThreshold = portable("menuBarUsageBarMediumThreshold", 70) // percent
    let menuBarUsageBarHighThreshold = portable("menuBarUsageBarHighThreshold", 90) // percent
    // glyph hides while metrics render in the main item
    let menuBarHideIconWithMetrics = portable("menuBarHideIconWithMetrics", false)
    // system symbol name drawn instead of the glyph; empty keeps the glyph
    let menuBarIconSymbol = portable("menuBarIconSymbol", "")
    // comma-separated MenuBarMetric raw values
    let menuBarMetricOrder = portable("menuBarMetricOrder", Defaults.defaultMenuBarMetricOrder.joined(separator: ","))
    // usage/charge + temperature in one block when possible
    let menuBarCombineTemperatures = portable("menuBarCombineTemperatures", true)
    let menuBarSeparateMetrics = portable("menuBarSeparateMetrics", false) // one status item per active metric
    // network menu bar block shows upload above download
    let menuBarNetworkUploadFirst = portable("menuBarNetworkUploadFirst", false)
    let menuBarLabelStyle = portable("menuBarLabelStyle", "compact") // compact | classic
    let menuBarMemoryStyle = portable("menuBarMemoryStyle", "percent") // dot | percent | both
    let menuBarDiskStyle = portable("menuBarDiskStyle", "percent") // percent | free | used
    let monitorMemoryMetric = portable("monitorMemoryMetric", "used") // used | app
    // Menu bar metrics start off (the icon stays clean) and are opt-in.
    // The panel shows every monitoring block by default; users hide what
    // they don't want.
    let monitorInterval = portable("monitorIntervalSeconds", 2) // sampling cadence: 1/2/5
    let temperatureUnit = portable("temperatureUnit", TemperatureUnit.localeDefault().rawValue) // celsius | fahrenheit
    // System monitor — which blocks appear in the panel.
    let monitorShowSystem = portable("monitorShowSystem", true)
    let monitorShowNetwork = portable("monitorShowNetwork", true)
    let monitorShowDisk = portable("monitorShowDisk", true)
    let monitorShowPower = portable("monitorShowPower", true)
    let monitorShowMixer = portable("monitorShowMixer", true)
    let panelShowFocus = portable("panelShowFocus", true)
    let panelShowFanControl = portable("panelShowFanControl", true)
    // A restored backup must never start an adapter cut or replay a local task.
    let powerChargingEnabled = local("powerChargingEnabled", false)
    let powerChargingPreferences = portable("powerChargingPreferences", Data())
    let powerSchedule = portable("powerSchedule", Data())
    let powerScheduleLog = local("powerScheduleLog", Data())
    let powerCalibration = local("powerCalibration", Data())
    let powerLastCalibration = local("powerLastCalibration", Date.distantPast)
    let focusConfiguration = portable("focusConfiguration", "")
    let focusRequestsHelper = local("focusRequestsHelper")
    let fanControlMode = portable("fanControlMode", FanControlMode.system.rawValue)
    let fanControlCoolingLevel = portable("fanControlCoolingLevel", FanControlPolicy.defaultCoolingLevel)
    let fanControlCurves = portable("fanControlCurves", FanControlConfiguration.defaultCurvesStorage)
    // Re-apply the last manual speed or curve when the app opens and after wake.
    let fanControlResume = portable("fanControlResume", false)
    // Machine-only: arm resume only after the helper releases this connection's control.
    // Control left running on one Mac must not start fans on another.
    let fanControlResumeConfiguration = local("fanControlResumeConfiguration", "")
    // Previous panel visibility key, read once by the migration below.
    // Machine-only recovery state. A true value means the helper must confirm
    // automatic fan control before this marker can be cleared.
    let fanControlRecoveryNeeded = local("fanControlRecoveryNeeded", false)
    let fanControlUnregisterPending = local("fanControlUnregisterPending")
    let fanControlInterruptedStop = local("fanControlInterruptedStop")
    let fanControlDismissedStop = local("fanControlDismissedStop")
    let fanControlHelperVersion = local("fanControlHelperVersion", "")
    // System monitor — per-metric history graphs (each independently toggleable).
    let monitorGraphCPU = portable("monitorGraphCPU", true)
    let monitorGraphGPU = portable("monitorGraphGPU", true)
    let monitorGraphMemory = portable("monitorGraphMemory", true)
    let monitorGraphNetwork = portable("monitorGraphNetwork", true)
    let monitorGraphDisk = portable("monitorGraphDisk", true)
    let monitorGraphPower = portable("monitorGraphPower", true)
    let monitorGraphBattery = portable("monitorGraphBattery", true)
    let monitorGraphScale = portable("monitorGraphScale", true)
    // System monitor — per-item visibility inside each panel section.
    // Every per-item block shows by default; users hide what they don't want.
    let monitorSysTemps = portable("monitorSysTemps", true)
    let monitorSysCPU = portable("monitorSysCPU", true)
    let monitorSysCPUCores = portable("monitorSysCPUCores", true)
    let monitorSysGPU = portable("monitorSysGPU", true)
    let monitorSysBattery = portable("monitorSysBattery", true)
    let monitorSysMemory = portable("monitorSysMemory", true)
    let monitorSysAlerts = portable("monitorSysAlerts", true)
    let monitorSysUptime = portable("monitorSysUptime", true)
    let monitorSysConnectedDevices = portable("monitorSysConnectedDevices", true)
    let monitorNetSpeed = portable("monitorNetSpeed", true)
    let monitorNetApps = portable("monitorNetApps", true)
    let monitorNetTotals = portable("monitorNetTotals", true)
    let monitorNetAddresses = portable("monitorNetAddresses", true)
    let monitorNetTest = portable("monitorNetTest", true)
    // bytes | bits, for every live network speed readout
    let networkSpeedUnit = portable("networkSpeedUnit", NetworkSpeedUnit.bytes.rawValue)
    let monitorDiskUsage = portable("monitorDiskUsage", true)
    let monitorDiskActivity = portable("monitorDiskActivity", true)
    let monitorDiskSMART = portable("monitorDiskSMART", true)
    let monitorDiskProtection = portable("monitorDiskProtection", true)
    let monitorDiskTools = portable("monitorDiskTools", true)
    let monitorPwrTemperature = portable("monitorPwrTemperature", true)
    let monitorPwrSystem = portable("monitorPwrSystem", true)
    let monitorPwrAdapter = portable("monitorPwrAdapter", true)
    let monitorPwrBattery = portable("monitorPwrBattery", true)
    let monitorPwrTimeRemaining = portable("monitorPwrTimeRemaining", true)
    let monitorPwrHealth = portable("monitorPwrHealth", true)
    let monitorPwrPeripherals = portable("monitorPwrPeripherals", false)
    // System monitor — optional notifications for sustained or actionable conditions.
    let monitorAlertCPU = portable("monitorAlertCPU", false)
    let monitorAlertCPUTemperature = portable("monitorAlertCPUTemperature", false)
    let monitorAlertBatteryTemperature = portable("monitorAlertBatteryTemperature", false)
    let monitorAlertMemory = portable("monitorAlertMemory", false)
    let monitorAlertDisk = portable("monitorAlertDisk", false)
    let monitorAlertBattery = portable("monitorAlertBattery", false)
    let monitorAlertCPUThreshold = portable("monitorAlertCPUThreshold", 90)
    let monitorAlertCPUTemperatureThreshold = portable("monitorAlertCPUTemperatureThreshold", 90)
    let monitorAlertBatteryTemperatureThreshold = portable("monitorAlertBatteryTemperatureThreshold", 40)
    let monitorAlertDiskFreePercent = portable("monitorAlertDiskFreePercent", 10)
    let monitorAlertBatteryPercent = portable("monitorAlertBatteryPercent", 15)
    let monitorAlertCooldownMinutes = portable("monitorAlertCooldownMinutes", 15)
    // Menu panel layout — the order the major sections appear in and which are
    // collapsed, both comma-joined section ids (see PanelSectionID). Absent keys
    // mean the canonical order and nothing collapsed, so no defaults registration.
    let panelSectionOrder = portable("panelSectionOrder")
    let panelUtilityOrder = portable("panelUtilityOrder")
    let panelControlOrder = portable("panelControlOrder")
    let panelToggleOrder = portable("panelToggleOrder")
    let panelSystemOrder = portable("panelSystemOrder")
    let panelNetworkOrder = portable("panelNetworkOrder")
    let panelDiskOrder = portable("panelDiskOrder")
    let panelPowerOrder = portable("panelPowerOrder")
    // legacy: the panel always navigates by sections since 3.1.8
    let panelNavigationEnabled = portable("panelNavigationEnabled", true)
    let updateLastInstallFailure = local("updateLastInstallFailure") // last installer step that failed (fail-copy etc.)
    // comma-separated action ids hidden from the grid
    let windowLayoutHiddenActions = portable("windowLayoutHiddenActions", "")
    let windowLayoutWindowGap = portable("windowLayoutWindowGap", 0) // px between adjacent snapped windows
    // px between a snapped window and the visible frame edge
    let windowLayoutScreenGap = portable("windowLayoutScreenGap", 0)
    let windowReserveStageManagerSpace = portable("windowReserveStageManagerSpace", false)
    // per-edge percentage for margin maximize
    let windowLayoutMarginPercent = portable("windowLayoutMarginPercent", 5.0)
    // repeated Left/Right cycles half, 2/3, 1/3 on the same display
    let windowLayoutSideRepeatCyclesThirds = portable("windowLayoutSideRepeatCyclesThirds", false)
    // apps that temporarily disable window layout while focused
    let windowLayoutIgnoredApps = portable("windowLayoutIgnoredApps", [String]())
    let panelCollapsedSections = portable("panelCollapsedSections")
    let panelCollapsedResetVersion = portable("panelCollapsedResetVersion")

    // Media utility — local video, GIF, image and OCR tools.
    let mediaLastTool = portable("mediaLastTool", MediaTool.videoCompressor.rawValue)
    let mediaVideoStart = portable("mediaVideoStart", 0.0)
    let mediaVideoEnd = portable("mediaVideoEnd", 0.0)
    let mediaVideoQuality = portable("mediaVideoQuality", 0.68)
    let mediaVideoMaxDimension = portable("mediaVideoMaxDimension", 1280)
    let mediaVideoFPS = portable("mediaVideoFPS", 30.0)
    let mediaVideoKeepAudio = portable("mediaVideoKeepAudio", true)
    let mediaVideoCodec = portable("mediaVideoCodec", MediaVideoCodec.h264.rawValue)
    let mediaVideoSizing = portable("mediaVideoSizing", MediaSizingMode.resolution.rawValue)
    let mediaVideoTargetMegabytes = portable("mediaVideoTargetMegabytes", 20)
    let mediaGIFStart = portable("mediaGIFStart", 0.0)
    let mediaGIFEnd = portable("mediaGIFEnd", 0.0)
    let mediaGIFQuality = portable("mediaGIFQuality", 0.74)
    let mediaGIFWidth = portable("mediaGIFWidth", 720)
    let mediaGIFFPS = portable("mediaGIFFPS", 12.0)
    let mediaGIFLoops = portable("mediaGIFLoops", true)
    let mediaGIFSizing = portable("mediaGIFSizing", MediaSizingMode.resolution.rawValue)
    let mediaGIFTargetMegabytes = portable("mediaGIFTargetMegabytes", 10)
    let mediaImageQuality = portable("mediaImageQuality", 0.72)
    let mediaImageMaxDimension = portable("mediaImageMaxDimension", 1600)
    let mediaImageFormat = portable("mediaImageFormat", MediaImageFormat.jpeg.rawValue)
    let mediaImageStripMetadata = portable("mediaImageStripMetadata", true)
    let mediaImageResizeKind = portable("mediaImageResizeKind", MediaImageResizeKind.maxDimension.rawValue)
    let mediaImageResizeWidth = portable("mediaImageResizeWidth", 1600)
    let mediaImageResizeHeight = portable("mediaImageResizeHeight", 1200)
    let mediaImageExactResizeMode = portable("mediaImageExactResizeMode", MediaImageExactResizeMode.stretch.rawValue)
    let mediaImageWatermarkKind = portable("mediaImageWatermarkKind", MediaImageWatermarkKind.off.rawValue)
    let mediaImageWatermarkText = portable("mediaImageWatermarkText", "")
    // A local watermark file is authority on this Mac, not portable data.
    let mediaImageWatermarkLogoPath = local("mediaImageWatermarkLogoPath", "")
    let mediaImageWatermarkPosition = portable(
        "mediaImageWatermarkPosition", MediaImageWatermarkPosition.bottomRight.rawValue)
    let mediaImageWatermarkOpacity = portable("mediaImageWatermarkOpacity", 0.45)
    let mediaImageWatermarkMargin = portable("mediaImageWatermarkMargin", 32)
    let mediaImageWatermarkScale = portable("mediaImageWatermarkScale", 0.18)
    let mediaImageRenamePattern = portable("mediaImageRenamePattern", "")
    let mediaImageBackground = portable("mediaImageBackground", MediaImageBackground.transparent.rawValue)
    let mediaImagePreserveModificationDate = portable("mediaImagePreserveModificationDate", false)
    let mediaImageSaveInSubfolder = portable("mediaImageSaveInSubfolder", false)
    let mediaImageProfiles = portable("mediaImageProfiles", "[]")
    let mediaImageSelectedProfileID = portable("mediaImageSelectedProfileID", "")
    let mediaTextAccurate = portable("mediaTextAccurate", true)
    let mediaTextLanguageCorrection = portable("mediaTextLanguageCorrection", true)

    // Clipboard history — text only, opt-in and local.
    let clipboardHistoryEnabled = portable("clipboardHistoryEnabled", false)
    let clipboardHistoryEntries = local("clipboardHistoryEntries")
    let clipboardHistoryLimit = portable("clipboardHistoryLimit", 50)
    // 0 keeps items until the limit drops them
    let clipboardHistoryRetentionDays = portable("clipboardHistoryRetentionDays", 0)
    // A separate opt-in from the old, enabled-by-default text heuristic.
    let clipboardHistoryFilterSensitiveText = portable("clipboardHistoryFilterSensitiveText", false)
    // capture copied images and files too
    let clipboardHistoryIncludeImagesFiles = portable("clipboardHistoryIncludeImagesFiles", true)
    // apps whose copies are never saved
    let clipboardHistoryIgnoredApps = portable("clipboardHistoryIgnoredApps", [String]())
    let clipboardHistoryQuickPreview = portable("clipboardHistoryQuickPreview", false)
    // source app icons beside list entries
    let clipboardHistoryShowSourceAppIcons = portable("clipboardHistoryShowSourceAppIcons", false)
    // cards | list, how the history window shows entries
    let clipboardHistoryLayout = portable("clipboardHistoryLayout", ClipboardHistoryLayout.list.rawValue)
    let clipboardHistoryWindowWidth = local("clipboardHistoryWindowWidth", 0.0) // the list window's chosen size
    let clipboardHistoryWindowHeight = local("clipboardHistoryWindowHeight", 0.0)
    let clipboardHistoryWindowX = local("clipboardHistoryWindowX")
    let clipboardHistoryWindowY = local("clipboardHistoryWindowY")
    // show latest copy next to the menu bar icon
    let clipboardHistoryMenuBarPreview = portable("clipboardHistoryMenuBarPreview", false)
    // characters shown before truncating
    let clipboardHistoryMenuBarPreviewLength = portable(
        "clipboardHistoryMenuBarPreviewLength", Defaults.defaultClipboardMenuBarPreviewLength)

    // Auto clear: wipes the system pasteboard on a delay or on sleep and lock.
    // Deliberately outside the clipboardHistory family, since it clears the
    // pasteboard without touching saved entries, and runs with capture off.
    let clipboardAutoClearOnDelay = portable("clipboardAutoClearOnDelay", false)
    // seconds since the last copy
    let clipboardAutoClearDelay = portable("clipboardAutoClearDelaySeconds", Defaults.defaultClipboardAutoClearDelay)
    let clipboardAutoClearOnSleep = portable("clipboardAutoClearOnSleep", false)
    let clipboardAutoClearOnDisplaySleep = portable("clipboardAutoClearOnDisplaySleep", false)
    let clipboardAutoClearOnScreenLock = portable("clipboardAutoClearOnScreenLock", false)

    // pause Dock Preview thumbnail capture while these apps are in front (once shared with the app switcher)
    let windowPreviewExcludedApps = portable("windowPreviewExcludedApps", [String]())
    // pause app switcher thumbnail capture while these apps are in front
    let switcherPreviewExcludedApps = portable("switcherPreviewExcludedApps", [String]())
    // volume names/UUIDs excluded from Eject all disks
    let diskEjectExcludedVolumes = portable("diskEjectExcludedVolumes", [String]())
    // Quick tools: paste as plain text, color picker, screen OCR, mic mute.
    let pastePlainEnabled = portable("pastePlainEnabled", false)
    let pastePlainShortcut = portable("pastePlainShortcut", GlobalShortcut.pastePlainDefault.storageValue)
    let colorPickerShortcutEnabled = portable("colorPickerShortcutEnabled", false)
    let colorPickerShortcut = portable("colorPickerShortcut", GlobalShortcut.colorPickerDefault.storageValue)
    let colorPickerFormat = portable("colorPickerFormat", "hex") // hex | rgb | hsl | swiftui
    let colorPickerBareHex = portable("colorPickerBareHex", false) // copy HEX without the leading #
    let screenOCRShortcutEnabled = portable("screenOCRShortcutEnabled", false)
    let screenOCRShortcut = portable("screenOCRShortcut", GlobalShortcut.screenOCRDefault.storageValue)
    let screenOCRRemoveLineBreaks = portable("screenOCRRemoveLineBreaks", false)
    let screenOCRDetectQRCodes = portable("screenOCRDetectQRCodes", true) // QR content wins over OCR text
    let micMuteShortcutEnabled = portable("micMuteShortcutEnabled", false)
    let micMuteShortcut = portable("micMuteShortcut", GlobalShortcut.micMuteDefault.storageValue)
    let micMuteFollowCallApps = portable("micMuteFollowCallApps", false)
    let quitAppsShortcutEnabled = portable("quitAppsShortcutEnabled", false)
    let quitAppsShortcut = portable("quitAppsShortcut", GlobalShortcut.quitAllDefault.storageValue)
    let quitAppsExceptFrontShortcutEnabled = portable("quitAppsExceptFrontShortcutEnabled", false)
    let quitAppsExceptFrontShortcut = portable(
        "quitAppsExceptFrontShortcut", GlobalShortcut.quitAllExceptFrontDefault.storageValue)
    /// Bundle ids "Quit all apps" leaves running, on top of the mandatory set.
    let quitAppsKeptApps = portable("quitAppsKeptApps", Defaults.mandatoryAutoQuitExceptionBundleIDs)
    let cameraPreviewShortcutEnabled = portable("cameraPreviewShortcutEnabled", false)
    let cameraPreviewShortcut = portable("cameraPreviewShortcut", GlobalShortcut.cameraPreviewDefault.storageValue)
    let wallpaperApplyAllDisplays = portable("wallpaperApplyAllDisplays", true)
    let wallpaperFilter = portable("wallpaperFilter", "all")
    let wallpaperOwnBookmarks = local("wallpaperOwnBookmarks")
    // paths hidden from folder scans (does not delete files)
    let wallpaperExcludedOwnPaths = local("wallpaperExcludedOwnPaths")
    let scratchpadShortcutEnabled = portable("scratchpadShortcutEnabled", false)
    let scratchpadShortcut = portable("scratchpadShortcut", GlobalShortcut.scratchpadDefault.storageValue)
    let commandBarShortcutEnabled = portable("commandBarShortcutEnabled", false)
    let commandBarShortcut = portable("commandBarShortcut", GlobalShortcut.commandBarDefault.storageValue)
    /// Compact mode: an empty field shows nothing but itself. Off by default
    let commandBarCompactMode = portable("commandBarCompactMode", false)
    /// The ASCII layout borrowed while the bar is open, restored on close. Off by default
    let commandBarASCIILayoutEnabled = portable("commandBarASCIILayoutEnabled", false)
    // What one person runs most is habit, not configuration.
    let commandBarUsage = local("commandBarUsage") // per-command run counts, never queries
    let commandBarQueryHabits = local("commandBarQueryHabits") // keyed query digests → selected row ids
    let commandBarQueryHabitKey = local("commandBarQueryHabitKey") // local key for stable digests
    let commandBarDisabledSources = portable("commandBarDisabledSources", "") // kinds of result switched off
    let commandBarAliases = portable("commandBarAliases", "") // {row id: the name the person gave it}
    let commandBarPins = portable("commandBarPins", "") // row keys kept at the top, in order
    let commandBarHidden = portable("commandBarHidden", "") // row keys the person never wants offered
    let commandBarLinks = portable("commandBarLinks") // Data: [CommandBarLink] JSON
    let commandBarRowShortcuts = portable("commandBarRowShortcuts") // {row key: shortcut}
    let commandBarPositionOffset = portable("commandBarPositionOffset", "") // "dx,dy" from the default spot
    let commandBarEmojiSkinTone = portable("commandBarEmojiSkinTone", "") // "" is the yellow default
    // The folders a file search looks in, one per line, written with a tilde
    // so the default list works for every home. An explicitly empty list disables file search.
    // A chosen folder is authority on one Mac, not portable configuration.
    // Restoring it elsewhere could search a different volume or trigger a
    // protected-folder prompt without a fresh choice.
    let commandBarFileScopes = local("commandBarFileScopes", CommandBarFileSearchSupport.defaultScopes)
    let commandBarFileIgnores = portable("commandBarFileIgnores", "") // names a file search never shows
    let panelUtilityCommandBar = portable("panelUtilityCommandBar", true)
    // never | day | week | month
    let scratchpadRetention = portable("scratchpadRetention", ScratchpadRetention.never.rawValue)
    let scratchpadCloseOnClickOutside = portable("scratchpadCloseOnClickOutside", true)
    // opaque fill over the pad material (ScratchpadSupport.backgroundOpacityRange)
    let scratchpadBackgroundOpacity = portable("scratchpadBackgroundOpacity", 0.0)
    let scratchpadDocument = local("scratchpadDocument") // Data: ScratchpadDocument JSON, including named tabs
    // pad-wide point size (ScratchpadSupport.textSizeRange)
    let scratchpadTextSize = portable("scratchpadTextSize", ScratchpadSupport.defaultTextSize)
    let micMuteActive = local("micMuteActive", false) // mic muted by the app (survives relaunch)
    // [device uid: ["selector:element": value]] owed back on unmute
    let micMuteSavedControls = local("micMuteSavedControls")
    // Bento 3.6.8 kept its mute state across these too. Read once at launch, then removed.
    let micMuteReleasePending = local("micMuteReleasePending")
    // Levels and device ids belong to the microphones of one Mac.
    let micMuteSavedVolumes = local("micMuteSavedVolumes")
    let micMuteSavedChannelVolumes = local("micMuteSavedChannelVolumes")
    let micMuteProtectedChannels = local("micMuteProtectedChannels")
    let micMuteManualCheckNeeded = local("micMuteManualCheckNeeded")
    let micMuteMutedDevices = local("micMuteMutedDevices")
    // owner's call: on by default in 3.1.8 (badge only shows while muted)
    let micMuteMenuBarIndicator = portable("micMuteMenuBarIndicator", true) // badge the status icon while muted
    let quickLauncherShortcutEnabled = portable("quickLauncherShortcutEnabled", true)
    let quickLauncherShortcut = portable("quickLauncherShortcut", GlobalShortcut.quickLauncherDefault.storageValue)
    let quickLauncherItemOrder = portable("quickLauncherItemOrder")
    let quickLauncherHiddenItems = portable("quickLauncherHiddenItems", "")
    let panelUtilityQuickLauncher = portable("panelUtilityQuickLauncher", true)
    let panelUtilityColorPicker = portable("panelUtilityColorPicker", true)
    let panelUtilityScreenOCR = portable("panelUtilityScreenOCR", true)
    let panelUtilityCameraPreview = portable("panelUtilityCameraPreview", true)
    let panelUtilityScratchpad = portable("panelUtilityScratchpad", true)
    let clipboardHistoryShortcutEnabled = portable("clipboardHistoryShortcutEnabled", true)
    let clipboardHistoryShortcut = portable("clipboardHistoryShortcut", GlobalShortcut.clipboardDefault.storageValue)
    // Mode chooser visibility for dedicated capture shortcuts.
    let screenshotShowCaptureMenuOnShortcut = portable("screenshotShowCaptureMenuOnShortcut", true)
    let recorderShowCaptureMenuOnShortcut = portable("recorderShowCaptureMenuOnShortcut", true)
    let screenOCRShowCaptureMenuOnShortcut = portable("screenOCRShowCaptureMenuOnShortcut", true)
    let colorPickerShowCaptureMenuOnShortcut = portable("colorPickerShowCaptureMenuOnShortcut", true)
    // Screenshot capture and editor.
    let screenshotShortcutEnabled = portable("screenshotShortcutEnabled", false)
    let screenshotShortcut = portable("screenshotShortcut", GlobalShortcut.screenshotDefault.storageValue)
    let screenshotScrollingAutoScroll = portable("screenshotScrollingAutoScroll", false)
    let screenshotScrollingShortcutEnabled = portable("screenshotScrollingShortcutEnabled", false)
    let screenshotScrollingShortcut = portable(
        "screenshotScrollingShortcut", GlobalShortcut.screenshotScrollingDefault.storageValue)
    let screenshotScrollingShowCaptureMenuOnShortcut = portable("screenshotScrollingShowCaptureMenuOnShortcut", true)
    let unifiedScreenCaptureShortcutMigrated = local("unifiedScreenCaptureShortcutMigrated", false)
    let restoredScreenCaptureShortcutsMigrated = local("restoredScreenCaptureShortcutsMigrated", false)
    let orphanedCaptureShortcutMigrated = local("orphanedCaptureShortcutMigrated")
    let screenshotFullScreenShortcutEnabled = portable("screenshotFullScreenShortcutEnabled", false)
    let screenshotFullScreenShortcut = portable(
        "screenshotFullScreenShortcut", GlobalShortcut.screenshotFullScreenDefault.storageValue)
    let screenshotLastCaptureShortcutEnabled = portable("screenshotLastCaptureShortcutEnabled", false)
    let screenshotLastCaptureShortcut = portable(
        "screenshotLastCaptureShortcut", GlobalShortcut.screenshotLastCaptureDefault.storageValue)
    let recentCapturesShortcutEnabled = portable("recentCapturesShortcutEnabled", false)
    let recentCapturesShortcut = portable("recentCapturesShortcut", GlobalShortcut.recentCapturesDefault.storageValue)
    let screenshotClipboardShortcutEnabled = portable("screenshotClipboardShortcutEnabled", false)
    let screenshotClipboardShortcut = portable(
        "screenshotClipboardShortcut", GlobalShortcut.screenshotClipboardDefault.storageValue)
    let screenshotFreeze = portable("screenshotFreeze", true)
    let screenshotHideBentoWindows = portable("screenshotHideBentoWindows", true)
    let screenshotSaveFolder = local("screenshotSaveFolder", "")
    let screenshotSaveSubfolder = portable("screenshotSaveSubfolder", "")
    let screenshotFileNamePattern = portable("screenshotFileNamePattern", "")
    let screenshotFileNumberStart = portable("screenshotFileNumberStart", 1)
    let screenshotFileNumberNext = portable("screenshotFileNumberNext", 1)
    let screenshotDefaultAction = portable("screenshotDefaultAction", "")
    let screenshotIncludePointer = portable("screenshotIncludePointer", false)
    let screenshotShowLastRegion = portable("screenshotShowLastRegion", true)
    let screenshotHighlightWindows = portable("screenshotHighlightWindows", true)
    let screenshotLoupeStartsOn = portable("screenshotLoupeStartsOn", false)
    let screenshotLoupeRememberZoom = portable("screenshotLoupeRememberZoom", false)
    let screenshotLoupeDefaultZoom = portable("screenshotLoupeDefaultZoom", 1.0)
    // The last magnifier level is session history; its remembered/default
    // policy remains portable, but another Mac need not inherit the value.
    let screenshotLoupeLastZoom = local("screenshotLoupeLastZoom", 1.0)
    let screenshotLoupeSteppedZoomByDefault = portable("screenshotLoupeSteppedZoomByDefault", false)
    let screenshotDownscale = portable("screenshotDownscale", false)
    let screenshotDelay = portable("screenshotDelay", 0)
    let screenshotLastTool = portable("screenshotLastTool", "arrow")
    let screenshotLastColor = portable("screenshotLastColor", "red")
    let screenshotLastStroke = portable("screenshotLastStroke", "medium")
    let screenshotLastTextSize = portable("screenshotLastTextSize", ScreenshotSupport.defaultTextSize)
    let screenshotLastBlurLevel = portable("screenshotLastBlurLevel", ScreenshotSupport.BlurStrength.defaultLevel)
    let screenshotLastBlurStyle = portable("screenshotLastBlurStyle", "pixelate")
    let screenshotLastBlurTextOnly = portable("screenshotLastBlurTextOnly", false)
    let screenshotSpotlightDim = portable("screenshotSpotlightDim", Double(ScreenshotSupport.defaultSpotlightDim))
    let screenshotLastArrowStyle = portable("screenshotLastArrowStyle", "filled")
    let screenshotLastSticker = portable("screenshotLastSticker", "check")
    let screenshotAnnotationShadows = portable("screenshotAnnotationShadows", false)
    let screenshotToolOrder = portable("screenshotToolOrder", ScreenshotSupport.Tool.defaultOrderStorage)
    let screenshotToolShortcuts = portable("screenshotToolShortcuts", "")
    let screenshotToolShortcutsEnabled = portable("screenshotToolShortcutsEnabled", true)
    let screenshotBackdropStyle = portable("screenshotBackdropStyle", "")
    let screenshotBackdropPresets = portable("screenshotBackdropPresets", "[]")
    let screenshotWatermarkStyle = portable("screenshotWatermarkStyle", "")
    let screenshotWatermarkPresets = portable("screenshotWatermarkPresets", "[]")
    let screenshotOpenEditorDirectly = portable("screenshotOpenEditorDirectly", false)
    let screenshotCopyToClipboard = portable("screenshotCopyToClipboard", false)
    let screenshotCopyImageOnly = portable("screenshotCopyImageOnly", false)
    let screenshotAddToShelf = portable("screenshotAddToShelf", false)
    // Bento: screenshot-names
    let screenshotAutoName = portable("screenshotAutoName", false)
    let screenshotAutoNameIncludesDate = portable("screenshotAutoNameIncludesDate", true)
    let screenshotAutoNameIncludesApp = portable("screenshotAutoNameIncludesApp", true)
    let screenshotAutoNameOverPattern = portable("screenshotAutoNameOverPattern", false)
    let screenshotAutoNameExcludedApps = portable("screenshotAutoNameExcludedApps", [String]())
    let screenshotPreviewPosition = portable(
        "screenshotPreviewPosition", ScreenshotSupport.QuickPreviewPosition.automatic.rawValue)
    let screenshotPreviewTakesFocus = portable("screenshotPreviewTakesFocus", true)
    let screenshotPreviewEnabled = portable("screenshotPreviewEnabled", true)
    let screenshotPreviewDuration = portable(
        "screenshotPreviewDuration", ScreenshotSupport.defaultConfirmationPreviewDuration)
    let panelUtilityScreenshot = portable("panelUtilityScreenshot", true)

    // Screen recorder - records the picked area, keeps the untouched master
    // in Application Support until retention sweeps it.
    let recorderShortcutEnabled = portable("recorderShortcutEnabled", false)
    let recorderShortcut = portable("recorderShortcut", GlobalShortcut.screenRecorderDefault.storageValue)
    let recorderCountdown = portable("recorderCountdown", 3)
    let recorderQuality = portable("recorderQuality", RecorderSupport.Quality.balanced.rawValue)
    let recorderFrameRate = portable("recorderFrameRate", 60)
    let recorderSystemAudio = portable("recorderSystemAudio", true)
    let recorderMicrophone = portable("recorderMicrophone", false)
    // Machine state, never exported: whether this Mac's audio system has let
    // a recording hear the Mac's sound through a process tap.
    // Whether the audio system let a recording hear the Mac's sound is a
    // grant this Mac gave, not a setting.
    let recorderSystemAudioTapVerified = local("recorderSystemAudioTapVerified")
    let recorderSaveFolder = local("recorderSaveFolder", "")
    let recorderOpenEditor = portable("recorderOpenEditor", true)
    let recorderAutomaticZoom = portable("recorderAutomaticZoom", true)
    let recorderGIFSize = portable("recorderGIFSize", RecorderSupport.GIFSize.medium.rawValue)
    let recorderGIFFrameRate = portable("recorderGIFFrameRate", 12)
    let recorderEditorPresets = portable("recorderEditorPresets", Data())
    let panelUtilityScreenRecorder = portable("panelUtilityScreenRecorder", true)
    let panelUtilityPortManager = portable("panelUtilityPortManager", true)

    // Window Layout — snapping, global shortcuts and optional pointer gestures.
    let windowLayoutShortcutsEnabled = portable("windowLayoutShortcutsEnabled", false)
    let windowDirectionalEnabled = portable("windowDirectionalEnabled", false)
    let windowDirectionalShortcut = portable(
        "windowDirectionalShortcut", GlobalShortcut.windowDirectionalDefault.storageValue)
    let pointerDisplayEnabled = portable("pointerDisplayEnabled", false)
    let pointerDisplayShortcut = portable(
        "pointerDisplayShortcut", GlobalShortcut.pointerNextDisplayDefault.storageValue)
    let windowEdgeSnapEnabled = portable("windowEdgeSnapEnabled", false)
    let windowEdgeSnapDisabledZones = portable("windowEdgeSnapDisabledZones", "") // comma-separated visual zone ids
    // zone=action entries, + between split areas
    let windowEdgeSnapZoneActions = portable("windowEdgeSnapZoneActions", "")
    // dragging a snapped window away restores its earlier size
    let windowEdgeSnapRestoreOnDrag = portable("windowEdgeSnapRestoreOnDrag", false)
    let windowGestureEnabled = portable("windowGestureEnabled", false)
    let windowGestureModifiers = portable("windowGestureModifiers", WindowGestureSupport.defaultModifierStorageValue)
    let windowGestureRaiseWindow = portable("windowGestureRaiseWindow", false)
    let windowLayoutShortcutLeft = portable(
        "windowLayoutShortcutLeft", GlobalShortcut.windowLayoutLeftDefault.storageValue)
    let windowLayoutShortcutRight = portable(
        "windowLayoutShortcutRight", GlobalShortcut.windowLayoutRightDefault.storageValue)
    let windowLayoutShortcutTop = portable(
        "windowLayoutShortcutTop", GlobalShortcut.windowLayoutTopDefault.storageValue)
    let windowLayoutShortcutBottom = portable(
        "windowLayoutShortcutBottom", GlobalShortcut.windowLayoutBottomDefault.storageValue)
    let windowLayoutShortcutCenterHalf = portable(
        "windowLayoutShortcutCenterHalf", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutTopLeft = portable(
        "windowLayoutShortcutTopLeft", GlobalShortcut.windowLayoutTopLeftDefault.storageValue)
    let windowLayoutShortcutTopRight = portable(
        "windowLayoutShortcutTopRight", GlobalShortcut.windowLayoutTopRightDefault.storageValue)
    let windowLayoutShortcutBottomLeft = portable(
        "windowLayoutShortcutBottomLeft", GlobalShortcut.windowLayoutBottomLeftDefault.storageValue)
    let windowLayoutShortcutBottomRight = portable(
        "windowLayoutShortcutBottomRight", GlobalShortcut.windowLayoutBottomRightDefault.storageValue)
    let windowLayoutShortcutMaximize = portable(
        "windowLayoutShortcutMaximize", GlobalShortcut.windowLayoutMaximizeDefault.storageValue)
    let windowLayoutShortcutMarginMaximize = portable(
        "windowLayoutShortcutMarginMaximize", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutCenter = portable(
        "windowLayoutShortcutCenter", GlobalShortcut.windowLayoutCenterDefault.storageValue)
    let windowLayoutShortcutRestore = portable(
        "windowLayoutShortcutRestore", GlobalShortcut.windowLayoutRestoreDefault.storageValue)
    let windowLayoutShortcutLeftThird = portable(
        "windowLayoutShortcutLeftThird", GlobalShortcut.windowLayoutLeftThirdDefault.storageValue)
    let windowLayoutShortcutCenterThird = portable(
        "windowLayoutShortcutCenterThird", GlobalShortcut.windowLayoutCenterThirdDefault.storageValue)
    let windowLayoutShortcutRightThird = portable(
        "windowLayoutShortcutRightThird", GlobalShortcut.windowLayoutRightThirdDefault.storageValue)
    let windowLayoutShortcutLeftTwoThirds = portable(
        "windowLayoutShortcutLeftTwoThirds", GlobalShortcut.windowLayoutLeftTwoThirdsDefault.storageValue)
    let windowLayoutShortcutRightTwoThirds = portable(
        "windowLayoutShortcutRightTwoThirds", GlobalShortcut.windowLayoutRightTwoThirdsDefault.storageValue)
    let windowLayoutShortcutCenterTwoThirds = portable(
        "windowLayoutShortcutCenterTwoThirds", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutTopThird = portable(
        "windowLayoutShortcutTopThird", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutMiddleThird = portable(
        "windowLayoutShortcutMiddleThird", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutBottomThird = portable(
        "windowLayoutShortcutBottomThird", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutTopTwoThirds = portable(
        "windowLayoutShortcutTopTwoThirds", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutBottomTwoThirds = portable(
        "windowLayoutShortcutBottomTwoThirds", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutTopQuarter = portable(
        "windowLayoutShortcutTopQuarter", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutUpperMiddleQuarter = portable(
        "windowLayoutShortcutUpperMiddleQuarter", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutLowerMiddleQuarter = portable(
        "windowLayoutShortcutLowerMiddleQuarter", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutBottomQuarter = portable(
        "windowLayoutShortcutBottomQuarter", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutLeftQuarter = portable(
        "windowLayoutShortcutLeftQuarter", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutLeftMiddleQuarter = portable(
        "windowLayoutShortcutLeftMiddleQuarter", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutRightMiddleQuarter = portable(
        "windowLayoutShortcutRightMiddleQuarter", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutRightQuarter = portable(
        "windowLayoutShortcutRightQuarter", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutPreviousDisplay = portable(
        "windowLayoutShortcutPreviousDisplay", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutNextDisplay = portable(
        "windowLayoutShortcutNextDisplay", GlobalShortcut.windowLayoutNextDisplayDefault.storageValue)
    let windowLayoutShortcutFullScreen = portable(
        "windowLayoutShortcutFullScreen", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutTopLeftSixth = portable(
        "windowLayoutShortcutTopLeftSixth", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutTopCenterSixth = portable(
        "windowLayoutShortcutTopCenterSixth", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutTopRightSixth = portable(
        "windowLayoutShortcutTopRightSixth", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutBottomLeftSixth = portable(
        "windowLayoutShortcutBottomLeftSixth", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutBottomCenterSixth = portable(
        "windowLayoutShortcutBottomCenterSixth", WindowLayoutAction.clearedShortcutStorageValue)
    let windowLayoutShortcutBottomRightSixth = portable(
        "windowLayoutShortcutBottomRightSixth", WindowLayoutAction.clearedShortcutStorageValue)

    // Text snippets: type a trigger, get the expansion.
    let textSnippetsEnabled = portable("textSnippetsEnabled", false)
    let textSnippets = portable("textSnippets") // Data: [TextSnippet] JSON
    let snippetLibraryEnabled = portable("snippetLibraryEnabled", false)
    let snippetLibraryShortcut = portable("snippetLibraryShortcut", GlobalShortcut.snippetLibraryDefault.storageValue)
    let snippetSoundEnabled = portable("snippetSoundEnabled", false)
    let snippetSoundName = portable("snippetSoundName", Defaults.defaultSnippetSoundName)

    // Optional top-of-screen workspace and activity presentations.
    let notchShowPlayingMusic = portable("notchShowPlayingMusic", true)
    let notchIncludeOtherPlayers = portable("notchIncludeOtherPlayers", true)
    let notchMusicShowVolume = portable("notchMusicShowVolume", false)
    let notchPreferredPlayer = portable("notchPreferredPlayer", "")
    // local first-install marker; never backed up
    let notchInitialExtensionsInstalled = local("notchInitialExtensionsInstalled")
    let notchAgentsOptInMigrated = local("notchAgentsOptInMigrated") // local migration marker; never backed up
    let notchIdleContent = portable("notchIdleContent", NotchIdleContent.music.rawValue)
    let notchHiddenControls = portable("notchHiddenControls", NotchControlItem.defaultHidden)
    // Travels with the controls so old backups migrate and later choices survive.
    let notchScratchpadControlHidden = portable("notchScratchpadControlHidden", false)
    let notchKeyboardLightControlHidden = portable("notchKeyboardLightControlHidden", false)
    let notchControlOrder = portable("notchControlOrder", "")
    let notchSize = portable("notchSize", NotchSize.spacious.rawValue)
    let notchOutlineEnabled = portable("notchOutlineEnabled", false)
    let notchHideMenuBarGap = portable("notchHideMenuBarGap", false)
    let notchCustomWidth = portable("notchCustomWidth", NotchSize.defaultWidth)
    let notchCustomHeight = portable("notchCustomHeight", NotchSize.defaultHeight)
    // Fits the island to one Mac's camera housing; never backed up.
    // A fit measured against one Mac's camera housing would misfit another's.
    let notchCameraFitWidth = local("notchCameraFitWidth", 0.0)
    let notchCameraFitHeight = local("notchCameraFitHeight", 0.0)
    let notchHapticFeedback = portable("notchHapticFeedback", true)
    let notchTranslucentBackground = portable("notchTranslucentBackground", false)
    let notchShelf = portable("notchShelf", true)
    let notchDragReveal = portable("notchDragReveal", true)
    let notchCaptureControls = portable("notchCaptureControls", true)
    let notchQuickPanel = portable("notchQuickPanel", true)
    let notchAppPanel = portable("notchAppPanel", false)
    // the island takes the glyph's place while it is on
    let notchHidesMenuBarIcon = portable("notchHidesMenuBarIcon", false)
    // a running Keep Awake session in the closed island
    let notchKeepAwakeActivity = portable("notchKeepAwakeActivity", false)
    let notchScratchpad = portable("notchScratchpad", true)
    let notchHoverExpands = portable("notchHoverExpands", true)
    let notchGesturesEnabled = portable("notchGesturesEnabled", true)
    let notchKeyboardLight = portable("notchKeyboardLight", true)
    let notchNotificationsEnabled = portable("notchNotificationsEnabled", true)
    let notchDismissNativeNotifications = portable("notchDismissNativeNotifications", false)
    let notchTimerEnabled = portable("notchTimerEnabled", true)
    let notchTimerMode = portable("notchTimerMode", NotchTimerMode.timer.rawValue)
    let notchTimerMinutes = portable("notchTimerMinutes", 15)
    let notchTimerSoundEnabled = portable("notchTimerSoundEnabled", true)
    let notchHideTimerCountdown = portable("notchHideTimerCountdown", false)
    let notchPomodoroFocusMinutes = portable("notchPomodoroFocusMinutes", 25)
    let notchPomodoroShortBreakMinutes = portable("notchPomodoroShortBreakMinutes", 5)
    let notchPomodoroLongBreakMinutes = portable("notchPomodoroLongBreakMinutes", 15)
    let notchPomodoroLongBreakInterval = portable("notchPomodoroLongBreakInterval", 4)
    let notchPomodoroTotalSessions = portable("notchPomodoroTotalSessions", 4)
    let notchCameraEnabled = portable("notchCameraEnabled", true)
    let notchAccessoriesEnabled = portable("notchAccessoriesEnabled", true)
    let notchLyricsEnabled = portable("notchLyricsEnabled", true)
    let notchLyricsOnline = portable("notchLyricsOnline", false)
    let notchBrowserCovers = portable("notchBrowserCovers", false)
    let notchLiveEqualizer = portable("notchLiveEqualizer", false)
    let notchQueueEnabled = portable("notchQueueEnabled", true)
    let notchDownloadsEnabled = portable("notchDownloadsEnabled", true)
    let notchDownloadsFolderBookmark = local("notchDownloadsFolderBookmark")
    // Watch: any part of any window read live in the island.
    let notchWatchEnabled = portable("notchWatchEnabled", true)
    let notchWatchSound = portable("notchWatchSound", true)
    let notchWatchCondition = portable("notchWatchCondition", NotchWatchCondition.changes.rawValue)
    let notchCalendarEnabled = portable("notchCalendarEnabled", true)
    let notchCalendarCountdown = portable("notchCalendarCountdown", false)
    // minutes before a start, chosen events included
    let notchCalendarCountdownLead = portable(
        "notchCalendarCountdownLead", NotchCalendarSupport.defaultCountdownLeadMinutes)
    let notchCalendarTimeLeft = portable("notchCalendarTimeLeft", false) // the event under way counts down to its end
    let notchCalendarWeekNumbers = portable("notchCalendarWeekNumbers", false) // the month grid numbers its weeks
    // [EKCalendar.calendarIdentifier] left out of the island
    let notchCalendarExcluded = portable("notchCalendarExcluded", [String]())
    // [countdown key: event end] chosen from an event's menu; unregistered, so it stays out of backups
    let notchCalendarChosenCountdowns = local("notchCalendarChosenCountdowns")
    // AI agents: what the island reads from Claude Code, Codex, OpenCode and GitHub Copilot, and shows.
    let notchAgentsEnabled = portable("notchAgentsEnabled", false)
    let notchAgentsClaude = portable("notchAgentsClaude", true)
    let notchAgentsClaudeProfile = local("notchAgentsClaudeProfile", "")
    let notchAgentsCodex = portable("notchAgentsCodex", true)
    /// The Codex homes, `CODEX_HOME` folders, that get limits cards of their own.
    // Agent profiles are folders on this Mac whose sign-in the cards use,
    // never settings to bring to another one.
    let notchAgentsCodexProfiles = local("notchAgentsCodexProfiles", "")
    let notchAgentsOpenCode = portable("notchAgentsOpenCode", true)
    let notchAgentsCopilot = portable("notchAgentsCopilot", true)
    let notchAgentsCursor = portable("notchAgentsCursor", true)
    let notchAgentsGemini = portable("notchAgentsGemini", true)
    let notchAgentsCardOrder = portable("notchAgentsCardOrder", "")
    let notchAgentsHiddenCards = portable("notchAgentsHiddenCards", "")
    let notchAgentsPeriod = portable("notchAgentsPeriod", AgentPeriod.today.rawValue)
    let notchAgentsLimitDisplay = portable("notchAgentsLimitDisplay", NotchAgentLimitDisplay.remaining.rawValue)
    let notchAgentsLimitFocus = portable("notchAgentsLimitFocus", NotchAgentLimitFocus.mostUsed.rawValue)
    let notchAgentsLiveActivity = portable("notchAgentsLiveActivity", true)
    let notchAgentsReadout = portable("notchAgentsReadout", NotchAgentReadout.elapsed.rawValue)
    let notchAgentsFinishAlert = portable("notchAgentsFinishAlert", true)
    let notchAgentsFinishMinimum = portable("notchAgentsFinishMinimum", NotchAgentSupport.defaultFinishMinimum)
    let notchAgentsLimitAlert = portable("notchAgentsLimitAlert", true)
    let notchAgentsLimitThreshold = portable("notchAgentsLimitThreshold", NotchAgentSupport.defaultLimitThreshold)
    let notchAgentsDailyBudget = portable("notchAgentsDailyBudget", 0.0)
    let notchAgentsPriceUpdates = portable("notchAgentsPriceUpdates", true)
    // Bento: limit-forecast
    let notchAgentsForecastAlert = portable("notchAgentsForecastAlert", true) // Bento: limit-forecast
    let notchEnabled = portable("notchEnabled", false)
    let notchDisplay = portable("notchDisplay", NotchDisplay.automatic.rawValue)
    // How the island looks on a display without a camera housing.
    let notchSilhouette = portable("notchSilhouette", NotchSilhouette.capsule.rawValue)
    // The capsule's size and place, fitted by hand on such a display.
    let notchCapsuleFitWidth = portable("notchCapsuleFitWidth", 0.0)
    let notchCapsuleFitHeight = portable("notchCapsuleFitHeight", 0.0)
    let notchCapsuleFitDrop = portable("notchCapsuleFitDrop", 0.0)
    let notchOpenOnHover = portable("notchOpenOnHover", false)
    let notchShortcutEnabled = portable("notchShortcutEnabled", false)
    let notchShortcut = portable("notchShortcut", GlobalShortcut.notchDefault.storageValue)
    let notchHideInFullscreen = portable("notchHideInFullscreen", false)
    let notchHoverInFullscreen = portable("notchHoverInFullscreen", false)
    let notchHideUntilHover = portable("notchHideUntilHover", false)
    let notchHiddenShowsActivity = portable("notchHiddenShowsActivity", false)
    let notchCoversMenus = portable("notchCoversMenus", true)
    let notchLowBatteryTint = portable("notchLowBatteryTint", false)
    let notchLowBatteryThreshold = portable("notchLowBatteryThreshold", NotchSupport.defaultLowBatteryThreshold)
    let notchLowBatteryEarly = portable("notchLowBatteryEarly", false)
    let notchLowBatteryEarlyThreshold = portable(
        "notchLowBatteryEarlyThreshold", NotchSupport.defaultEarlyBatteryThreshold)
    let notchLowBatteryMenuBar = portable("notchLowBatteryMenuBar", true)
    let notchHoverDelay = portable("notchHoverDelay", NotchSupport.defaultHoverDelay)
    let notchCloseDelay = portable("notchCloseDelay", NotchSupport.defaultCloseDelay)
    let notchReturnHome = portable("notchReturnHome", false)
    let notchHomeModule = portable("notchHomeModule", NotchModule.controls.rawValue)
    let notchOpensActivity = portable("notchOpensActivity", true)
    let notchHiddenModules = portable("notchHiddenModules", "")
    let notchModuleOrder = portable("notchModuleOrder", "")
    let notchQuickAccessLayout = portable("notchQuickAccessLayout", Data())
    // Legacy island layouts stay restorable; absence selects the new layout.
    let notchQuickAccessSide = portable("notchQuickAccessSide")
    let notchQuickAccessSecond = portable("notchQuickAccessSecond")
    let notchQuickAccessThird = portable("notchQuickAccessThird")
    let notchVolume = portable("notchVolume", true)
    let notchInputSource = portable("notchInputSource", true)
    let notchMicrophone = portable("notchMicrophone", true)
    let notchBrightness = portable("notchBrightness", true)
    let notchBattery = portable("notchBattery", true)
    let notchClipboard = portable("notchClipboard", true)
    let notchClipboardWindow = portable("notchClipboardWindow", true)
    let notchClipboardCardSize = portable("notchClipboardCardSize", NotchClipboardCardSize.comfortable.rawValue)
    let notchCapture = portable("notchCapture", true)
    let notchTrackChange = portable("notchTrackChange", true)
    // Legacy backup key. Resting content is now selected explicitly by notchIdleContent.
    let notchMusicActivity = portable("notchMusicActivity", false)
    let notchShowInCaptures = portable("notchShowInCaptures", true)
    let notchLockScreen = portable("notchLockScreen", false) // music and live activities over the lock screen
    let notchLockSounds = portable("notchLockSounds", false) // padlock sounds as the Mac locks and unlocks
    // Companion: a small friend who rests in the closed island and is the Command Bar's face.
    let notchMascotEnabled = portable("notchMascotEnabled", false)
    let notchMascotVisits = portable("notchMascotVisits", true) // passes through the island now and then
    let notchMascotReactions = portable("notchMascotReactions", true) // comes out to react to what the island sees
    let notchMascotStyle = portable("notchMascotStyle", NotchMascotStyle.minimal.rawValue) // NotchMascotStyle.rawValue
    let notchMascotShape = portable("notchMascotShape", NotchMascotShape.ball.rawValue) // NotchMascotShape.rawValue
    // NotchMascotPalette.rawValue
    let notchMascotPalette = portable("notchMascotPalette", NotchMascotPalette.pearl.rawValue)
    // NotchMascotSide.rawValue, beside the camera
    let notchMascotSide = portable("notchMascotSide", NotchMascotSide.left.rawValue)
    // NotchMascotVisitFrequency.rawValue
    let notchMascotVisitFrequency = portable("notchMascotVisitFrequency", NotchMascotVisitFrequency.normal.rawValue)
    // hops into the island after a quiet while
    let notchMascotHidesWhenIdle = portable("notchMascotHidesWhenIdle", true)
    let notchCommandBar = portable("notchCommandBar", true) // the Command Bar comes out of the island
    // NotchCommandBarStyle.rawValue
    let notchCommandBarStyle = portable("notchCommandBarStyle", NotchCommandBarStyle.droplet.rawValue)
    // Legacy inverse preference; the explicit visibility switch supersedes it.
    let notchHideInCaptures = portable("notchHideInCaptures", false)
    let panelControlNotch = portable("panelControlNotch", true)

    // Radial menu: a wheel of actions on a shortcut.
    let radialMenuEnabled = portable("radialMenuEnabled", false)
    let radialMenuShortcut = portable("radialMenuShortcut", GlobalShortcut.radialMenuDefault.storageValue)
    let radialMenuAtPointer = portable("radialMenuAtPointer", true) // false: screen center
    // RadialMenuMouseTrigger.rawValue
    let radialMenuMouseButton = portable("radialMenuMouseButton", RadialMenuMouseTrigger.off.rawValue)
    // RadialMenuActivationMode.rawValue
    let radialMenuActivationMode = portable("radialMenuActivationMode", RadialMenuActivationMode.pressOrHold.rawValue)
    let radialMenuItems = portable("radialMenuItems") // Data: [RadialMenuItem] JSON
    let radialMenuProfiles = portable("radialMenuProfiles") // Data: [RadialMenuProfile] JSON

    // Dev-build only: force the "update available" UI for local testing.
    let simulateUpdate = local("simulateUpdate")
    let simulateBetaUI = local("simulateBetaUI")

    /// Features hub availability layer, one key per AppFeature raw value.
    /// Registered true: unavailable features vanish from every surface and
    /// hold no resources, without ever touching their own enable keys.
    func featureAvailable(_ id: String) -> String { "featureAvailable.\(id)" }

    // Bento: menubar
    let menuBarManagerEnabled = portable("menuBarManagerEnabled", false)
    let menuBarRevealOnHover = portable("menuBarRevealOnHover", false)
    let menuBarRevealOnScroll = portable("menuBarRevealOnScroll", true)
    let menuBarRevealOnEmptyClick = portable("menuBarRevealOnEmptyClick", true)
    let menuBarAutoRehideSeconds = portable("menuBarAutoRehideSeconds", 10) // Int, 0 = never
    let menuBarNotchStrategy = portable("menuBarNotchStrategy", "automatic") // MenuBarNotchStrategy.rawValue
    let menuBarShowDividers = portable("menuBarShowDividers", true)
    let menuBarRevealShortcut = portable("menuBarRevealShortcut", GlobalShortcut.menuBarRevealDefault.storageValue)
    let menuBarRevealShortcutEnabled = portable("menuBarRevealShortcutEnabled", false)
    let menuBarClockEnabled = portable("menuBarClockEnabled", false)
    let menuBarClockFormat = portable("menuBarClockFormat", ClockCalendarSupport.defaultPattern)
    let menuBarClockShowsWeather = portable("menuBarClockShowsWeather", false)
    let todayShowsWeekNumbers = portable("todayShowsWeekNumbers", true)
    let todayISOWeekNumbers = portable("todayISOWeekNumbers", true)
    let todayWorldClocks = portable("todayWorldClocks", "") // "Label=Area/City" lines
    let todayShowsWeather = portable("todayShowsWeather", true)
    // Bento: reminders
    let todayShowsReminders = portable("todayShowsReminders", true) // Bento: reminders
    let weatherUsesCurrentLocation = portable("weatherUsesCurrentLocation", false)
    let weatherLocation = local("weatherLocation") // Data: WeatherLocation JSON
    let weatherLocationGuessedZone = local("weatherLocationGuessedZone") // time zone whose city stands in; "" = chosen
    let weatherUnit = portable("weatherUnit", "auto") // "auto" | "celsius" | "fahrenheit"
    let weatherCache = local("weatherCache") // Data: WeatherSnapshot JSON (machine state)
    let panelShowToday = portable("panelShowToday", true)
    // Bento: launcher
    // Ask AI: LauncherAIProvider.rawValue, "" = never chosen
    let launcherAIProvider = portable("launcherAIProvider", "")
    // Bento: built-in-ai
    // Bento: built-in-ai. Fix, Summarize, Rewrite…
    let launcherAIWritingProvider = portable("launcherAIWritingProvider", "automatic")
    let launcherOllamaModel = portable("launcherOllamaModel", "") // "" = first installed model
    let launcherAnthropicModel = portable("launcherAnthropicModel", "claude-sonnet-5-5") // claude-sonnet-5-5 by default
    // Bento: launcher — script folders are paths on this Mac.
    let launcherScriptFolders = local("launcherScriptFolders", "") // newline list, tilde paths
    let launcherSearchEngine = portable("launcherSearchEngine", "google") // LauncherSearchEngine.rawValue
    let launcherRememberQuery = portable("launcherRememberQuery", false) // reopen with the last search
    let launcherCurrencyRates = local("launcherCurrencyRates") // Data: cached ECB rates (machine-local cache)
    // Bento: site-search
    let launcherSiteSearchEnabled = portable("launcherSiteSearchEnabled", true)
    let launcherSiteSearches = portable("launcherSiteSearches", "") // LauncherSiteSearchSettings JSON
    // Bento: polish
    /// The Set Up Bento checklist opened once by itself; never again after.
    let setupChecklistOffered = portable("setupChecklistOffered")
    // Bento: refine
    let panelShowOverview = portable("panelShowOverview", true)
    /// Wi-Fi signal glyph pinned in Bento's status item.
    let menuBarWiFi = portable("menuBarWiFi", false)
    // Bento: aiusage — "Open as" for surfaces that open from the menu bar
    // ("dropdown" | "window").
    let agentUsageOpenAs = portable("agentUsage.openAs", "dropdown")
    let fileToolsOpenAs = portable("fileTools.openAs", "dropdown")
    let recallOpenAs = portable("recall.openAs", "dropdown")
    // Bento: fixd
    let shelfRecoveryItems = local("shelfRecoveryItems") // Local snapshot of a damaged Shelf
    // Bento: agent-sessions — island alerts for Claude Code sessions.
    let agentSessionsAlertPermission = portable("agentSessions.alertPermission", true)
    let agentSessionsAlertInput = portable("agentSessions.alertInput", true)
    let agentSessionsAlertFailed = portable("agentSessions.alertFailed", true)
    let agentSessionsSound = portable("agentSessions.sound", false)
    /// Project folders (or names) whose sessions make no alerts.
    // Project names and absolute working directories stay local.
    let agentSessionsMuted = local("agentSessions.muted", [String]())
    /// Whether Claude Code's questions can be answered on the island.
    let agentSessionsAnswer = portable("agentSessions.answer", false)
    // Bento: section-pins — panel tabs pinned as their own menu bar icons,
    // in bar order (`PanelSectionID` raw values).
    let menuBarPinnedSections = portable("menuBarPinnedSections", [String]())
    // Bento: notes — the weather's own menu bar item and panel tab, the
    // weather joined to Today (see `WeatherPlacement`), and the Scratchpad's
    // menu bar icon.
    let menuBarWeatherEnabled = portable("menuBarWeatherEnabled", false)
    let panelShowWeather = portable("panelShowWeather", true)
    let panelTodayShowsWeather = portable("panelTodayShowsWeather", false)
    let scratchpadMenuBarIcon = portable("scratchpadMenuBarIcon", false)
    // Bento: event-alerts
    let eventAlertsEnabled = portable("eventAlertsEnabled", false)
    let eventAlertsLead = portable("eventAlertsLead", 1) // minutes before the start
    // [calendarIdentifier] whose every timed event alerts
    let eventAlertsCalendars = portable("eventAlertsCalendars", [String]())
    // Unregistered, so these two stay out of backups: [TodayEvent.alertKey: event end], and a date.
    let eventAlertsMarked = local("eventAlertsMarked")
    let eventAlertsMutedUntil = local("eventAlertsMutedUntil")
    // Bento: desks
    // the windows of each display setup; places and titles are in a private file
    let desksRemember = portable("desksRemember", false)
    // Bento: dictation
    let dictationShortcut = portable("dictationShortcut", GlobalShortcut.dictationDefault.storageValue)
    let dictationLanguage = portable("dictationLanguage", "") // empty: the Mac's own
    // Bento: dictation. One Mac's microphone, and names that may be private.
    let dictationMicrophone = local("dictationMicrophone", "") // a device ID; empty: the one macOS uses
    let dictationRemovesFillers = portable("dictationRemovesFillers", true)
    let dictationWords = local("dictationWords", "") // one name or term per line

    /// What a new Mac starts with.
    var startingValues: [String: Any] { declared.startingValues.mapValues { $0() } }
    /// The settings a backup carries.
    var portableNames: Set<String> { declared.portableNames }
}

/// Filled while `DefaultsKey` is made and only read after that. The values
/// wait until they are asked for, since some of them read settings by name.
private var declared = (startingValues: [String: () -> Any](), portableNames: Set<String>())

/// A setting that travels in a backup. Without a starting value, absence means
/// "use the built-in behavior".
private func portable(_ name: String) -> String {
    declared.portableNames.insert(name)
    return name
}

private func portable(_ name: String, _ start: @autoclosure @escaping () -> Any) -> String {
    portable(local(name, start()))
}

/// Live state, something placed on one Mac, private content or anything an
/// update flow owns. It never travels.
private func local(_ name: String) -> String { name }

private func local(_ name: String, _ start: @autoclosure @escaping () -> Any) -> String {
    declared.startingValues[name] = start
    return name
}
