// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Bridges the feature catalog to the live singletons. Bindings are closures, so a service only
/// comes to life when its binding runs; unavailable features are skipped at launch. Main thread only.
final class FeatureRuntime: ObservableObject {
    static let shared = FeatureRuntime()

    /// Bumped on every availability change; views observing the runtime
    /// re-read the catalog when it moves.
    @Published private(set) var revision = 0

    /// Every feature that came to life in this process; the hub's restart banner keys off it.
    private var loadedThisSession = Set(AppFeature.allCases.filter(\.isAvailable))

    /// Installed at launch and not reinstalled since; only these can be offered as unused.
    private var offerableThisSession = Set(AppFeature.allCases.filter(\.isAvailable))

    private init() {}

    /// True while something loaded this session is now uninstalled, so a restart would unload it.
    var needsRestartToUnload: Bool {
        loadedThisSession.contains { !$0.isAvailable }
    }

    /// Relaunches in place: a detached helper waits for this process to exit (after pending writes
    /// flush), then reopens the app.
    func relaunchApp() {
        let path = Bundle.main.bundlePath
        // Its own session so it outlives ours; gives up after twenty seconds.
        let script = """
            waited=0
            while kill -0 "$1" 2>/dev/null && [ "$waited" -lt 100 ]; do
                sleep 0.2
                waited=$((waited + 1))
            done
            kill -0 "$1" 2>/dev/null || /usr/bin/open "$2"
            """
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        // Nothing is quit until the helper is running: without it, terminating
        // would close the app instead of restarting it.
        guard (try? DetachedProcess.spawn(
            "/bin/sh", ["-c", script, "bento-relaunch", pid, path])) != nil
        else { return }
        NSApp.terminate(nil)
    }

    func isAvailable(_ feature: AppFeature) -> Bool { feature.isAvailable }

    var availableCount: Int { AppFeature.allCases.filter(\.isAvailable).count }

    /// How many features this Mac can end up with, counting existing installs as installable.
    var installableCount: Int {
        AppFeature.allCases.filter { $0.isHardwareSupported || $0.isAvailable }.count
    }

    /// The one gate every install passes. A feature the Mac cannot run never installs; uninstalls
    /// are never refused and existing installs never revoked, since the hardware check can be wrong.
    private func mayFlip(_ feature: AppFeature, to available: Bool) -> Bool {
        guard feature.isAvailable != available else { return false }
        return !available || feature.isHardwareSupported
    }

    /// Flips availability and runs each binding in order: off tears down, a first install turns on
    /// the main control. Install all leaves enable keys alone so intrusive features stay off.
    func setAvailable(_ features: [AppFeature], _ available: Bool,
                      enablingFirstInstalls: Bool = true) {
        var changed = false
        let firstIslandInstall = available && features.contains(.notch)
            && mayFlip(.notch, to: true)
            && !UserDefaults.standard.bool(forKey: DefaultsKey.notchInitialExtensionsInstalled)
        let requested = firstIslandInstall
            ? features + AppFeature.dynamicIslandInitialExtensions.filter { !features.contains($0) }
            : features
        let savedValues = savedPreferences()
        for feature in requested where mayFlip(feature, to: available) {
            if available && enablingFirstInstalls {
                feature.enableOnFirstInstall(in: .standard, savedValues: savedValues)
            }
            UserDefaults.standard.set(available, forKey: feature.availabilityKey)
            if available {
                loadedThisSession.insert(feature)
                offerableThisSession.remove(feature)
            }
            Self.bindings[feature]?()
            changed = true
        }
        if firstIslandInstall && AppFeature.notch.isAvailable {
            UserDefaults.standard.set(true, forKey: DefaultsKey.notchInitialExtensionsInstalled)
        }
        if changed { finishAvailabilityChange() }
    }

    /// Applies a hub preset: its features install with enable keys on, the rest uninstall (settings kept).
    func apply(_ preset: FeaturePreset) {
        replaceAvailable(with: preset.features, enabling: preset.enableKeys)
    }

    /// Replaces the installed set after the first-run picker, keeping every feature's settings.
    func replaceAvailable(with selected: Set<AppFeature>, enabling keys: [String] = []) {
        for key in keys {
            UserDefaults.standard.set(true, forKey: key)
        }
        let savedValues = savedPreferences()
        for feature in AppFeature.allCases
        where mayFlip(feature, to: selected.contains(feature)) {
            let joins = selected.contains(feature)
            if joins {
                feature.enableOnFirstInstall(in: .standard, savedValues: savedValues)
            }
            UserDefaults.standard.set(joins, forKey: feature.availabilityKey)
            if joins {
                loadedThisSession.insert(feature)
                offerableThisSession.remove(feature)
            }
            Self.bindings[feature]?()
        }
        // Features that stayed installed still need a sync (idempotent); refused ones are skipped.
        for feature in selected where feature.isAvailable {
            Self.bindings[feature]?()
        }
        if selected.contains(.notch) && AppFeature.notch.isAvailable {
            UserDefaults.standard.set(true, forKey: DefaultsKey.notchInitialExtensionsInstalled)
        }
        finishAvailabilityChange()
    }

    /// Installed switches that were never once turned on, for the Features
    /// page to offer as one batch, minus the ones the person chose to keep.
    func neverSwitchedOnFeatures() -> [AppFeature] {
        let saved = savedPreferences()
        let kept = Self.keptFeatures()
        return AppFeature.neverSwitchedOn(isAvailable: \.isAvailable,
                                          boolFor: UserDefaults.standard.bool(forKey:),
                                          isSaved: { saved[$0] != nil })
            .filter { offerableThisSession.contains($0) && !kept.contains($0) }
    }

    /// Stops offering these features as unused. A later one that turns out
    /// never used is still offered, on its own merits.
    func keep(_ features: [AppFeature]) {
        let kept = Self.keptFeatures().union(features)
        UserDefaults.standard.set(kept.map(\.rawValue).sorted().joined(separator: ","),
                                  forKey: DefaultsKey.featureHubKeptFeatures)
    }

    private static func keptFeatures() -> Set<AppFeature> {
        Set((UserDefaults.standard.string(forKey: DefaultsKey.featureHubKeptFeatures) ?? "")
            .split(separator: ",")
            .compactMap { AppFeature(rawValue: String($0)) })
    }

    /// Bulk install or uninstall for the hub's "all" buttons.
    func setAllAvailable(_ available: Bool) {
        setAvailable(AppFeature.allCases, available, enablingFirstInstalls: false)
    }

    private func savedPreferences() -> [String: Any] {
        guard let domain = Bundle.main.bundleIdentifier else { return [:] }
        return UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
    }

    /// Launch path: replaces the old unconditional sync block. Only available
    /// features get their binding run, so nothing else even instantiates.
    func syncAtLaunch() {
        for feature in AppFeature.allCases where feature.isAvailable {
            Self.bindings[feature]?()
        }
    }

    /// Re-syncs a set of features (used by the permission sinks); skips
    /// unavailable ones so their singletons never come to life.
    func sync(_ features: [AppFeature]) {
        for feature in features where feature.isAvailable {
            Self.bindings[feature]?()
        }
    }

    /// One bump for Settings; an installed Command Bar drops rows of features that just left the hub.
    private func finishAvailabilityChange() {
        revision += 1
        if AppFeature.commandBar.isAvailable { CommandBarService.shared.noteHubChange() }
        if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
    }

    /// What each feature re-evaluates when its availability or a permission changes.
    private static let bindings: [AppFeature: () -> Void] = [
        // Bento: menubar
        .menuBarManager: { MenuBarManager.shared.syncWithPreferences() },
        .dictation: { MainActor.assumeIsolated { DictationService.shared.syncWithPreferences() } }, // Bento: dictation
        .menuBarClock: {
            if !AppFeature.menuBarClock.isAvailable { TodayCalendarService.shared.stop() }
            ClockStatusController.shared.syncWithPreferences()
            WeatherStatusController.shared.syncWithPreferences()
            EventAlertService.shared.syncWithPreferences() // Bento: event-alerts
        },
        .switcher: {
            WindowUseTracker.shared.syncWithFeatures()
            AppSwitcher.shared.syncWithPreferences()
        },
        .dockPreview: { DockPreviewService.shared.syncWithPreferences() },
        .dockClick: { DockClickService.shared.syncWithPreferences() },
        .windowMaximizer: { WindowMaximizer.shared.syncWithPreferences() },
        .windowLayout: {
            WindowUseTracker.shared.syncWithFeatures()
            WindowLayoutService.shared.syncWithPreferences()
            PointerDisplayService.shared.syncWithPreferences()
            DeskService.shared.syncWithPreferences() // Bento: desks
        },
        .autoQuit: { AutoQuitService.shared.syncWithPreferences() },
        .spacesOrder: { SpacesOrderHold.shared.syncWithPreferences() },
        .scrollInverter: { ScrollInverter.shared.syncWithPreferences() },
        .scrollHorizontal: { ScrollInverter.shared.syncWithPreferences() },
        .scrollZoom: { ScrollInverter.shared.syncWithPreferences() },
        .focusFollowsMouse: { FocusFollowsMouseService.shared.syncWithPreferences() },
        .smoothScroll: { SmoothScrollService.shared.syncWithPreferences() },
        .linearScroll: { ScrollInverter.shared.syncWithPreferences() },
        .scrollSpeed: { ScrollInverter.shared.syncWithPreferences() },
        .mouseAcceleration: { MouseAccelerationService.shared.syncWithPreferences() },
        .mouseNavigation: { MouseNavigationService.shared.syncWithPreferences() },
        .mouseButtonShortcuts: { MouseButtonShortcutService.shared.syncWithPreferences() },
        .middleClick: { MiddleClickService.shared.syncWithPreferences() },
        .mouseClickDebounce: { MouseClickDebounceService.shared.syncWithPreferences() },
        .keyboardDebounce: { KeyboardDebounceService.shared.syncWithPreferences() },
        .quitWindowProtection: { QuitProtectionService.shared.syncWithPreferences() },
        .superKey: { SuperKeyService.shared.syncWithPreferences() },
        .textSnippets: {
            TextSnippetService.shared.syncWithPreferences()
            SnippetLibraryService.shared.syncWithPreferences()
        },
        .clipboardHistory: {
            ClipboardHistoryService.shared.syncWithPreferences()
            // Auto clear follows the feature's availability, not its capture toggle.
            ClipboardAutoClearService.shared.syncWithPreferences()
        },
        .mediaTools: {
            NotchFileToolsService.shared.syncWithPreferences()
            guard !AppFeature.mediaTools.isAvailable else { return }
            MediaService.shared.cancel()
            ScreenRecorderService.shared.closeEditors(ownedBy: .mediaTools)
        },
        .pastePlain: { PastePlainService.shared.syncWithPreferences() },
        .finderCutPaste: { FinderCutPaste.shared.syncWithPreferences() },
        .finderRename: { FinderRenameService.shared.syncWithPreferences() },
        .shelf: {
            ShelfService.shared.syncWithPreferences()
            NotchFileToolsService.shared.syncWithPreferences()
        },
        .urlCleaner: { URLCleanerService.shared.syncWithPreferences() },
        .fileTools: {
            FileAutomation.shared.syncWithPreferences()
            if !AppFeature.fileTools.isAvailable { FileToolsWindow.shared.disable() }
        },
        .selectionActions: { SelectionActionsService.shared.syncWithPreferences() },
        .browserRouting: {
            if !AppFeature.browserRouting.isAvailable { BrowserRoutingService.shared.dismissPicker() }
        },
        .recall: {
            if !AppFeature.recall.isAvailable { RecallWindow.shared.close() }
        },
        .agentUsage: {
            AgentUsageService.shared.syncWithPreferences()
            AgentUsageDashboard.shared.syncWithPreferences()
        },
        .diskImageInstaller: { DiskImageInstallerService.shared.syncWithPreferences() },
        .mixer: {
            PreciseVolumeRollerService.shared.syncWithPreferences()
            AppVolumeMixer.shared.syncWithPreferences()
            AudioInputDeviceManager.shared.syncWithPreferences()
        },
        .soundOutputSwitcher: {
            AppVolumeMixer.shared.syncWithPreferences()
            SoundOutputSwitcher.shared.syncWithPreferences()
        },
        .audioPriority: {
            // Keep the shared system-device observers alive even without the mixer installed.
            AppVolumeMixer.shared.syncWithPreferences()
            AudioInputDeviceManager.shared.syncWithPreferences()
            AudioPriorityService.shared.syncWithPreferences()
        },
        .micMute: { MicMuteService.shared.syncWithPreferences() },
        .quickToggles: { QuickTogglesService.shared.syncWithPreferences() },
        .quitApps: { QuickTogglesService.shared.syncWithPreferences() },
        .musicBlock: { MusicLaunchBlocker.shared.syncWithPreferences() },
        .keepAwake: {
            KeepAwakeManager.shared.syncWithFeatures()
            HotkeyManager.shared.syncWithPreferences()
        },
        .brightness: { BrightnessService.shared.syncWithPreferences() },
        .homeRoutines: { MainActor.assumeIsolated { HomeRoutineService.shared.syncWithPreferences() } },
        .autoClicker: { MainActor.assumeIsolated { AutoClickerService.shared.syncWithPreferences() } },
        .extraBrightness: { ExtraBrightnessService.shared.syncWithPreferences() },
        .bluetoothPanel: { BluetoothPanelService.shared.syncWithPreferences() },
        .bluetoothSleep: { BluetoothSleepService.shared.syncWithPreferences() },
        .quickLauncher: { QuickLauncherService.shared.syncWithPreferences() },
        .colorPicker: {
            ScreenCaptureService.shared.syncWithPreferences()
        },
        .screenOCR: {
            ScreenCaptureService.shared.syncWithPreferences()
            ScreenTextService.shared.syncWithPreferences()
        },
        .screenshot: {
            ScreenCaptureService.shared.syncWithPreferences()
            ScreenshotService.shared.syncWithPreferences()
            RecentCaptureService.shared.syncWithPreferences()
        },
        .screenRecorder: {
            ScreenCaptureService.shared.syncWithPreferences()
            ScreenRecorderService.shared.syncWithPreferences()
            RecentCaptureService.shared.syncWithPreferences()
        },
        .cameraPreview: { CameraPreviewService.shared.syncWithPreferences() },
        .wallpaper: { WallpaperService.shared.syncWithPreferences() },
        .radialMenu: { RadialMenuService.shared.syncWithPreferences() },
        .notch: { NotchService.shared.syncWithPreferences() },
        .notchGestures: {
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
        },
        .focus: { FocusService.syncAvailability() },
        .notchTimer: {
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
            else { NotchTimerService.shared.stop() }
        },
        .notchAccessories: {
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
            else { NotchAccessoryService.shared.stop() }
        },
        .notchLyrics: {
            if !NotchLyricsSupport.isEnabled() { NotchLyricsService.shared.stop() }
        },
        .notchQueue: { NotchMusicService.shared.syncQueuePreference() },
        .notchLiveEqualizer: { NotchAudioLevelService.shared.syncWithPreferences() },
        .notchNotifications: {
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
            else { NotchNotificationService.shared.stop() }
        },
        .notchDownloads: {
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
            else { NotchDownloadService.shared.stop() }
        },
        .notchCalendar: {
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
            else { NotchCalendarService.shared.stop() }
        },
        .notchAgents: {
            ReviewQueue.shared.start()
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
            else { AgentUsageService.shared.syncWithPreferences() }
        },
        .notchWatch: {
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
            else { NotchWatchService.shared.stop() }
        },
        // Leaving folds the wings it rests in, and coming back greets.
        .notchMascot: {
            if AppFeature.notch.isAvailable { NotchService.shared.syncWithPreferences() }
        },
        .scratchpad: {
            ScratchpadService.shared.syncWithPreferences()
            ScratchpadStatusController.shared.syncWithPreferences() // Bento: notes
        },
        .commandBar: { CommandBarService.shared.syncWithPreferences() },
        .cleaner: {
            CleanerScheduler.shared.syncWithPreferences()
            WhatsAppDownloadScheduler.shared.syncWithPreferences()
            WhatsAppDownloadOrganizer.shared.syncWithPreferences()
            if !AppFeature.cleaner.isAvailable || !WhatsAppDownloadSupport.isEnabled {
                WhatsAppDownloadManager.shared.reset()
                WhatsAppDownloadOrganizer.shared.stop()
            }
        },
        .appUpdates: { AppUpdatesService.shared.syncWithPreferences() },
        .uninstaller: { TrashAppWatcher.shared.syncWithPreferences() },
        .monitorCPU: { FeatureRuntime.syncMonitor() },
        .monitorGPU: { FeatureRuntime.syncMonitor() },
        .monitorMemory: { FeatureRuntime.syncMonitor() },
        .monitorNetwork: { FeatureRuntime.syncMonitor() },
        .monitorDisk: { FeatureRuntime.syncMonitor() },
        .monitorPower: {
            FeatureRuntime.syncMonitor()
            BatteryHistoryStore.shared.syncWithPreferences()
            PowerControlService.syncFeature()
            if !AppFeature.monitorPower.isAvailable, !AppFeature.fanControl.isAvailable,
               !(UserDefaults.standard.string(forKey: DefaultsKey.fanControlHelperVersion) ?? "").isEmpty {
                FanControlService.shared.syncWithPreferences()
            }
        },
        .fanControl: {
            SystemMonitor.shared.planDidChange()
            let defaults = UserDefaults.standard
            let needsRecovery = defaults.bool(forKey: DefaultsKey.fanControlRecoveryNeeded)
            let hasRegisteredHelper = !(defaults.string(forKey: DefaultsKey.fanControlHelperVersion) ?? "").isEmpty
            if needsRecovery || defaults.bool(forKey: DefaultsKey.fanControlUnregisterPending)
                || (!AppFeature.fanControl.isAvailable && hasRegisteredHelper) {
                FanControlService.shared.syncWithPreferences()
            }
        },
    ]

    private static func syncMonitor() {
        SystemMonitor.shared.planDidChange()
        MonitorAlertService.shared.syncWithPreferences()
    }
}

/// Hardware a feature needs and this Mac may not have, with a reason to show for it.
extension AppFeature {
    /// Why this Mac cannot run the feature, ready to show. `nil` when it can,
    /// or when the feature depends on no hardware at all.
    var hardwareUnsupportedReason: String? {
        switch self {
        case .fanControl:
            return FanControlHardware.hasControllableFan
                ? nil : FeatureStrings.fanControl(L10n.shared.language).noFans
        case .dictation: // Bento: dictation
            guard #available(macOS 26.0, *) else { return DictationStrings.current.systemUnsupported }
            return DictationModel.runsHere ? nil : DictationStrings.current.macUnsupported
        default:
            return nil
        }
    }

    var isHardwareSupported: Bool { hardwareUnsupportedReason == nil }

    /// Why a feature list must refuse to install this feature, as a tooltip; nil once installed.
    var installBlockedReason: String? {
        isAvailable ? nil : hardwareUnsupportedReason
    }
}
