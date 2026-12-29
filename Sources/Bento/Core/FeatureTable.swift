// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// What Bento knows about one feature that never changes while it runs.
struct FeatureEntry {
    let symbolName: String
    /// The name people already see across the app.
    let name: String
    /// One line about it on the Features page.
    let about: String
    let group: FeatureGroup
    /// Whether a Mac that never chose this feature has it installed. Most
    /// people updating never saved an availability, so these answers ARE their
    /// install: changing one to false uninstalls the feature for all of them,
    /// which is why a test pins them. There is no default on purpose, so every
    /// new feature is placed by decision. New features belong on the opt-in
    /// side: an update should never grow the panel and Settings on its own,
    /// and the Features page and release notes are where they get installed. A
    /// feature split out of an existing one needs a migration that copies its
    /// parent's availability instead.
    let installed: Bool
    let settings: FeatureSettingsDestination
    let switches: [String]
    let permissions: [AppPermission]
    let energy: FeatureEnergyProfile

    init(_ symbolName: String, name: String, about: String, _ group: FeatureGroup, installed: Bool,
         settings: FeatureSettingsDestination, switches: [String] = [], permissions: [AppPermission] = [],
         energy: FeatureEnergyProfile = .idle) {
        (self.symbolName, self.name, self.about, self.group) = (symbolName, name, about, group)
        (self.installed, self.settings, self.switches) = (installed, settings, switches)
        (self.permissions, self.energy) = (permissions, energy)
    }
}

extension AppFeature {
    private static let entries = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.written) })
    private var entry: FeatureEntry { Self.entries[self]! }

    var name: String { entry.name }
    var group: FeatureGroup { entry.group }
    var installedByDefault: Bool { entry.installed }
    /// The nearest configuration surface; the Features page itself for a feature without one.
    var settingsDestination: FeatureSettingsDestination { entry.settings }

    /// The feature's own enable keys; any one being true means the feature is
    /// engaged. Empty means the feature works on demand (a panel tile, a
    /// context-menu action), so being available already counts as engaged for
    /// the permissions portal.
    var enabledKeys: [String] { entry.switches }

    /// Which permissions the feature can use at all. Whether it is using them
    /// RIGHT NOW is answered by `activeFeatures(using:)`, which also applies
    /// the dynamic rules (simple-mode switcher needs no screen recording, the
    /// monitor only notifies when an alert is on, and so on).
    var permissions: [AppPermission] { entry.permissions }

    var symbolName: String {
        guard self == .superKey else { return entry.symbolName }
        return SuperKeySource.sanitized(UserDefaults.standard.string(forKey: DefaultsKey.superKeySource)).systemImage
    }

    var about: String {
        guard self == .cleaner, WhatsAppDownloadSupport.isEnabled else { return entry.about }
        return entry.about + " · " + FeatureStrings.whatsAppDownloads.hubDescription
    }

    /// What the feature keeps running with the settings it has now.
    var energyProfile: FeatureEnergyProfile {
        let defaults = UserDefaults.standard
        func on(_ key: String) -> Bool { defaults.bool(forKey: key) }
        switch self {
        case .selectionActions: return on(DefaultsKey.selectionActionsEnabled) ? .inputs : .idle
        case .fileTools:
            return on(DefaultsKey.fileToolsWatchAirDrop) || on(DefaultsKey.fileToolsOptimizeClipboard)
                ? .periodic : .idle
        case .windowLayout:
            let trigger = defaults.string(forKey: DefaultsKey.windowDirectionalShortcut)
                .flatMap(WindowDirectionalTrigger.init(storageValue:))
            if on(DefaultsKey.windowDirectionalEnabled), case .modifiers? = trigger { return .inputs }
            let zones = WindowEdgeSnapZone.enabledZones(
                from: defaults.string(forKey: DefaultsKey.windowEdgeSnapDisabledZones))
            return on(DefaultsKey.windowGestureEnabled) || (on(DefaultsKey.windowEdgeSnapEnabled) && !zones.isEmpty)
                ? .pointer : .idle
        case .radialMenu:
            // A side button or the trackpad tap on any wheel keeps an input
            // tap running; shortcut-only costs nothing at rest.
            return RadialMenuSupport.opensFromMouseOrTrackpad(defaults.data(forKey: DefaultsKey.radialMenuProfiles))
                ? .mouse : .idle
        case .focus:
            let config = FocusConfiguration.decode(defaults.string(forKey: DefaultsKey.focusConfiguration))
            return config.tracksApps || config.tracksWebsites || config.showsAgenda || config.eyeBreakMinutes != nil
                || !config.schedules.isEmpty ? .periodic : .idle
        case .mixer: return on(DefaultsKey.preciseVolumeRollerEnabled) ? .keyboard : .idle
        case .brightness:
            // Following the pointer, the overlay and a finer step answer the
            // brightness keys from a tap. Like Accessibility, the island's own
            // notices are counted under the island.
            let step = BrightnessSupport.KeyStep.sanitized(defaults.string(forKey: DefaultsKey.brightnessKeyStep))
            return on(DefaultsKey.brightnessKeysEnabled) || on(DefaultsKey.brightnessOSDEnabled)
                || (on(DefaultsKey.displayVolumeEnabled) && on(DefaultsKey.displayVolumeKeysEnabled))
                || step != .standard ? .keyboard : .idle
        case .menuBarManager: return on(DefaultsKey.menuBarManagerEnabled) ? .pointer : .idle
        case .appUpdates:
            // The list is on demand; only a background schedule keeps a timer.
            let frequency = defaults.string(forKey: DefaultsKey.appUpdatesCheckFrequency)
            return AppUpdatesSupport.CheckFrequency.sanitized(frequency) == .off ? .idle : .periodic
        default: return entry.energy
        }
    }

    /// Exhaustive by design: a new feature needs an entry before the project compiles.
    private var written: FeatureEntry {
        let s = L10n.s, hub = FeatureStrings.hub
        return switch self {
        // Windows and Dock
        // The tap also takes clicks and scrolls.
        case .switcher: FeatureEntry(
            "rectangle.on.rectangle", name: s.switcherSection, about: "Switch apps and windows with previews",
            .windowsDock, installed: true, settings: .init(.switcher, sectionAnchor: .switcher),
            switches: [DefaultsKey.switcherEnabled], permissions: [.accessibility, .screenRecording], energy: .inputs)
        case .dockPreview: FeatureEntry(
            "dock.rectangle", name: s.dockPreviewName, about: "Window previews when hovering the Dock", .windowsDock,
            installed: true, settings: .init(.dock, sectionAnchor: .dock), switches: [DefaultsKey.dockPreviewEnabled],
            permissions: [.accessibility, .screenRecording], energy: .mouse)
        case .dockClick: FeatureEntry(
            "dock.arrow.down.rectangle", name: hub.titleDockClick,
            about: "Click a Dock icon to minimize or cycle windows", .windowsDock, installed: true,
            settings: .init(.dock, sectionAnchor: .dockClick),
            switches: [DefaultsKey.dockClickMinimize, DefaultsKey.dockClickHide, DefaultsKey.dockClickCycleWindows],
            permissions: [.accessibility], energy: .mouse)
        case .windowMaximizer: FeatureEntry(
            "arrow.up.left.and.arrow.down.right", name: s.windowMaximizeName,
            about: "The green button maximizes instead of full screen", .windowsDock, installed: true,
            settings: .init(.windowLayout, sectionAnchor: .windowMaximizer),
            switches: [DefaultsKey.windowMaximizeEnabled], permissions: [.accessibility], energy: .mouse)
        case .windowLayout: FeatureEntry(
            "rectangle.3.group", name: FeatureStrings.windowLayout.title,
            about: "Arrange windows with shortcuts or edge snapping, then adjust them by dragging", .windowsDock,
            installed: true, settings: .init(.windowLayout), permissions: [.accessibility])
        case .autoQuit: FeatureEntry(
            "xmark.rectangle", name: s.autoQuitName, about: "Quit apps when their last window closes", .windowsDock,
            installed: true, settings: .init(.autoQuit), switches: [DefaultsKey.autoQuitEnabled],
            permissions: [.accessibility], energy: .inputs)
        case .spacesOrder: FeatureEntry(
            "rectangle.split.3x1", name: s.spacesOrderName, about: s.spacesOrderCaption, .windowsDock,
            installed: false, settings: .init(.dock, sectionAnchor: .spacesOrder),
            switches: [DefaultsKey.spacesOrderEnabled])
        // Mouse and keyboard
        case .scrollInverter: FeatureEntry(
            "arrow.up.arrow.down", name: s.invertMouseScroll, about: "Invert the mouse wheel direction", .mouseKeyboard,
            installed: true, settings: .init(.mouse, sectionAnchor: .scrollDirection),
            switches: [DefaultsKey.scrollInverterEnabled, DefaultsKey.scrollInverterHorizontalEnabled],
            permissions: [.accessibility], energy: .mouse)
        case .scrollHorizontal: FeatureEntry(
            "arrow.triangle.swap", name: s.scrollHorizontalName, about: s.scrollHorizontalCaption, .mouseKeyboard,
            installed: false, settings: .init(.mouse, sectionAnchor: .scrollDirection),
            switches: [DefaultsKey.scrollHorizontalEnabled], permissions: [.accessibility], energy: .mouse)
        case .scrollZoom: FeatureEntry(
            "plus.magnifyingglass", name: s.zoomSection, about: s.pinchZoom, .mouseKeyboard, installed: false,
            settings: .init(.mouse, sectionAnchor: .scrollZoom), switches: [DefaultsKey.pinchZoomEnabled],
            permissions: [.accessibility], energy: .mouse)
        case .focusFollowsMouse: FeatureEntry(
            "cursorarrow.and.square.on.square.dashed", name: s.focusFollowsMouseName,
            about: s.focusFollowsMouseCaption, .mouseKeyboard, installed: false,
            settings: .init(.mouse, sectionAnchor: .focusFollowsMouse),
            switches: [DefaultsKey.focusFollowsMouseEnabled], permissions: [.accessibility], energy: .mouse)
        case .smoothScroll: FeatureEntry(
            "cursorarrow.motionlines", name: s.smoothScrollName, about: "Smooth, animated mouse scrolling",
            .mouseKeyboard, installed: true, settings: .init(.mouse, sectionAnchor: .smoothScroll),
            switches: [DefaultsKey.smoothScrollEnabled], permissions: [.accessibility], energy: .mouse)
        case .linearScroll: FeatureEntry(
            "arrow.up.and.down.text.horizontal", name: s.linearScrollName, about: s.linearScrollCaption,
            .mouseKeyboard, installed: false, settings: .init(.mouse, sectionAnchor: .linearScroll),
            switches: [DefaultsKey.linearScrollEnabled], permissions: [.accessibility], energy: .mouse)
        case .scrollSpeed: FeatureEntry(
            "gauge.with.dots.needle.67percent", name: s.scrollSpeedName, about: s.scrollSpeedCaption,
            .mouseKeyboard, installed: false, settings: .init(.mouse, sectionAnchor: .scrollSpeed),
            switches: [DefaultsKey.scrollSpeedEnabled], permissions: [.accessibility], energy: .mouse)
        case .mouseAcceleration: FeatureEntry(
            "cursorarrow.rays", name: s.mouseAccelerationName, about: s.mouseAccelerationCaption, .mouseKeyboard,
            installed: true, settings: .init(.mouse, sectionAnchor: .mouseAcceleration),
            switches: [DefaultsKey.mouseAccelerationDisabled])
        case .mouseNavigation: FeatureEntry(
            "arrow.left.arrow.right", name: "Side buttons", about: "Side mouse buttons go back and forward",
            .mouseKeyboard, installed: true, settings: .init(.mouse, sectionAnchor: .mouseNavigation),
            switches: [DefaultsKey.mouseNavigationEnabled], permissions: [.accessibility], energy: .mouse)
        case .mouseButtonShortcuts: FeatureEntry(
            "button.programmable", name: FeatureStrings.mouseButtons.pageTitle,
            about: FeatureStrings.mouseButtons.hubDescription, .mouseKeyboard, installed: true,
            settings: .init(.mouse, sectionAnchor: .mouseButtonShortcuts),
            switches: [DefaultsKey.mouseButtonShortcutsEnabled, DefaultsKey.mouseSpacesGestureEnabled],
            permissions: [.accessibility], energy: .mouse)
        case .middleClick: FeatureEntry(
            "hand.tap", name: s.middleClickSection, about: "Three finger click acts as a middle click", .mouseKeyboard,
            installed: true, settings: .init(.mouse, sectionAnchor: .middleClick),
            switches: [DefaultsKey.middleClickEnabled], permissions: [.accessibility], energy: .mouse)
        case .mouseClickDebounce: FeatureEntry(
            "cursorarrow.click", name: FeatureStrings.mouseClickDebounce.title,
            about: FeatureStrings.mouseClickDebounce.caption, .mouseKeyboard, installed: true,
            settings: .init(.mouse, sectionAnchor: .mouseClickDebounce),
            switches: [DefaultsKey.mouseClickDebounceEnabled], permissions: [.accessibility], energy: .mouse)
        case .keyboardDebounce: FeatureEntry(
            "keyboard", name: s.keyDebounceName, about: "Ignore accidental double key presses", .mouseKeyboard,
            installed: true, settings: .init(.keyDebounce), switches: [DefaultsKey.keyboardDebounceEnabled],
            permissions: [.accessibility], energy: .keyboard)
        case .textSnippets: FeatureEntry(
            "text.append", name: FeatureStrings.snippets.pageTitle, about: FeatureStrings.snippets.hubDescription,
            .mouseKeyboard, installed: true, settings: .init(.textSnippets),
            switches: [DefaultsKey.textSnippetsEnabled, DefaultsKey.snippetLibraryEnabled],
            permissions: [.accessibility], energy: .inputs)
        // It stamps its modifiers on mouse presses from a second tap.
        case .superKey: FeatureEntry(
            "", name: FeatureStrings.superKey.pageTitle, about: FeatureStrings.superKey.hubDescription, .mouseKeyboard,
            installed: true, settings: .init(.superKey), switches: [DefaultsKey.superKeyEnabled],
            permissions: [.accessibility], energy: .inputs)
        case .quitWindowProtection: FeatureEntry(
            "shield.lefthalf.filled", name: FeatureStrings.quitProtection.name,
            about: FeatureStrings.quitProtection.description, .mouseKeyboard, installed: true,
            settings: .init(.quitProtection),
            switches: [DefaultsKey.quitProtectionQuitEnabled, DefaultsKey.quitProtectionCloseEnabled],
            permissions: [.accessibility], energy: .keyboard)
        case .autoClicker: FeatureEntry(
            "cursorarrow.click.2", name: "Auto Clicker",
            about: "Repeat mouse clicks on demand with interval, position and stop limits.", .mouseKeyboard,
            installed: false, settings: .init(.mouse, sectionAnchor: .autoClicker), permissions: [.accessibility])
        // Clipboard and files
        case .clipboardHistory: FeatureEntry(
            "doc.on.clipboard", name: FeatureStrings.clipboard.title, about: "Keep a local history of what you copy",
            .clipboardFiles, installed: true, settings: .init(.clipboard, sectionAnchor: .clipboardHistory),
            switches: [DefaultsKey.clipboardHistoryEnabled], energy: .periodic)
        case .pastePlain: FeatureEntry(
            "doc.plaintext", name: s.pastePlainName, about: "Paste text without formatting", .clipboardFiles,
            installed: true, settings: .init(.clipboard, sectionAnchor: .pastePlain),
            switches: [DefaultsKey.pastePlainEnabled], permissions: [.accessibility])
        case .finderCutPaste: FeatureEntry(
            "scissors", name: "Cut & paste", about: "Cut and paste files in Finder", .clipboardFiles, installed: true,
            settings: .init(.cutPaste, sectionAnchor: .finderCutPaste),
            switches: [DefaultsKey.finderCutPasteEnabled, DefaultsKey.finderPasteImageAsFile],
            permissions: [.accessibility, .automationFinder], energy: .keyboard)
        case .finderRename: FeatureEntry(
            "pencil", name: FeatureStrings.finderRename.hubTitle, about: FeatureStrings.finderRename.hubDescription,
            .clipboardFiles, installed: true, settings: .init(.cutPaste, sectionAnchor: .finderRename),
            switches: [DefaultsKey.finderRenameEnabled], permissions: [.accessibility], energy: .keyboard)
        case .shelf: FeatureEntry(
            "tray.full", name: s.shelfName, about: "Drop files on the menu bar to hold them", .clipboardFiles,
            installed: true, settings: .init(.shelf), switches: [DefaultsKey.shelfEnabled], energy: .mouse)
        case .urlCleaner: FeatureEntry(
            "link", name: s.urlCleanerName, about: "Copied links lose their tracking junk", .clipboardFiles,
            installed: true, settings: .init(.urlCleaner), switches: [DefaultsKey.urlCleanerEnabled], energy: .periodic)
        case .diskImageInstaller: FeatureEntry(
            "externaldrive.badge.plus", name: FeatureStrings.diskImageInstaller.title,
            about: FeatureStrings.diskImageInstaller.hubDescription, .clipboardFiles, installed: false,
            settings: .init(.features), permissions: [.appManagement])
        case .fileTools: FeatureEntry(
            "doc.badge.gearshape", name: "File Tools",
            about: "Convert files, preview and extract archives, and optimize media.", .clipboardFiles,
            installed: false, settings: .init(.fileTools), permissions: [.filesAndFolders])
        case .selectionActions: FeatureEntry(
            "text.cursor", name: "Selection Actions", about: "Show a toolbar for text you select in other apps.",
            .clipboardFiles, installed: false, settings: .init(.selectionActions),
            switches: [DefaultsKey.selectionActionsEnabled], permissions: [.accessibility])
        case .browserRouting: FeatureEntry(
            "safari", name: "Browser Routing", about: "Choose a browser based on a link’s domain and source app.",
            .clipboardFiles, installed: false, settings: .init(.browserRouting))
        // Sound
        case .mixer: FeatureEntry(
            "speaker.wave.2", name: s.mixerSection, about: "Per-app volume, pinning and custom order", .sound,
            installed: true, settings: .init(.general, sectionAnchor: .mixer),
            permissions: [.audioCapture, .accessibility])
        case .soundOutputSwitcher: FeatureEntry(
            "hifispeaker", name: s.soundOutputSwitcherTitle, about: "Cycle sound outputs with a shortcut", .sound,
            installed: true, settings: .init(.general, sectionAnchor: .soundOutputSwitcher),
            switches: [DefaultsKey.soundOutputSwitcherEnabled])
        case .audioPriority: FeatureEntry(
            "list.number", name: "Audio device priority", about: "Automatically use your preferred audio devices",
            .sound, installed: false, settings: .init(.general, sectionAnchor: .audioPriority),
            switches: [DefaultsKey.audioPriorityOutputEnabled, DefaultsKey.audioPriorityInputEnabled])
        case .micMute: FeatureEntry(
            "mic.slash", name: s.micMuteName, about: "Mute the microphone from anywhere", .sound, installed: true,
            settings: .init(.quickTools, sectionAnchor: .micMute))
        case .musicBlock: FeatureEntry(
            "music.note", name: "Music app blocker", about: "Block music launches from detected media keys", .sound,
            installed: true, settings: .init(.general, sectionAnchor: .musicBlocking),
            switches: [DefaultsKey.musicBlockEnabled], permissions: [.accessibility], energy: .keyboard)
        // Energy and display
        case .keepAwake: FeatureEntry(
            "moon.zzz.fill", name: s.keepAwakeTitle, about: "Keep the Mac awake on demand", .energyDisplay, installed: true,
            settings: .init(.energy, sectionAnchor: .keepAwake), permissions: [.accessibility])
        case .brightness: FeatureEntry(
            "display.2", name: FeatureStrings.brightness.pageTitle, about: FeatureStrings.brightness.hubDescription,
            .energyDisplay, installed: true, settings: .init(.energy, sectionAnchor: .brightness),
            switches: [DefaultsKey.brightnessControlEnabled], permissions: [.accessibility])
        case .extraBrightness: FeatureEntry(
            "sun.max.fill", name: s.extraBrightnessName, about: "Extra brightness on XDR displays", .energyDisplay,
            installed: true, settings: .init(.energy, sectionAnchor: .extraBrightness),
            switches: [DefaultsKey.extraBrightnessEnabled], energy: .periodic)
        case .bluetoothSleep: FeatureEntry(
            "wave.3.right.circle", name: FeatureStrings.bluetoothSleep.pageTitle,
            about: FeatureStrings.bluetoothSleep.hubDescription, .energyDisplay, installed: true,
            settings: .init(.energy, sectionAnchor: .bluetoothSleep), switches: [DefaultsKey.bluetoothSleepEnabled])
        case .homeRoutines: FeatureEntry(
            "house.and.flag", name: "Home & Routines",
            about: "Control Hue lights and schedule changes to your room and Mac.", .energyDisplay, installed: false,
            settings: .init(.energy, sectionAnchor: .homeRoutines))
        // Tools
        case .quickLauncher: FeatureEntry(
            "wand.and.rays", name: s.launcherName, about: "A floating panel with your favorite tools", .tools,
            installed: true, settings: .init(.quickTools, sectionAnchor: .quickLauncher))
        // Only emptying the Trash asks the Finder; every other quick toggle (dark mode included) works without a
        // permission.
        case .quickToggles: FeatureEntry(
            "togglepower", name: FeatureStrings.quickToggles.pageTitle,
            about: FeatureStrings.quickToggles.hubDescription, .tools, installed: true,
            settings: .init(.quickTools, sectionAnchor: .quickToggles), permissions: [.automationFinder])
        // Each app gets the ordinary quit request it would from its own menu.
        case .quitApps: FeatureEntry(
            "xmark.app", name: s.quitAppsName, about: s.quitAppsCaption, .tools, installed: false,
            settings: .init(.quickTools, sectionAnchor: .quitApps))
        case .colorPicker: FeatureEntry(
            "eyedropper", name: s.colorPickerName, about: "Pick any color on screen", .tools, installed: true,
            settings: .init(.screenshot, sectionAnchor: .colorPicker))
        case .screenOCR: FeatureEntry(
            "text.viewfinder", name: s.ocrName, about: "Copy text or QR codes from anything on screen", .tools,
            installed: true, settings: .init(.screenshot, sectionAnchor: .screenOCR), permissions: [.screenRecording])
        case .cleaningMode: FeatureEntry(
            "bubbles.and.sparkles", name: s.cleaningMenuItem, about: "Lock keyboard and screen for cleaning", .tools,
            installed: true, settings: .init(.quickTools, sectionAnchor: .cleaningMode), permissions: [.accessibility])
        case .mediaTools: FeatureEntry(
            "photo.on.rectangle.angled", name: s.mediaName, about: "Compress videos, images and GIFs", .tools,
            installed: true, settings: .init(.media))
        case .cleaner: FeatureEntry(
            "sparkles", name: s.cleanerName, about: "Clear caches and junk files", .tools, installed: true,
            settings: .init(.cleaner), permissions: [.fullDiskAccess, .filesAndFolders, .notifications])
        case .uninstaller: FeatureEntry(
            "trash", name: s.uninstallerName, about: "Remove apps and their leftovers", .tools, installed: true,
            settings: .init(.uninstaller), permissions: [.fullDiskAccess, .automationFinder])
        case .homebrew: FeatureEntry(
            "shippingbox", name: s.homebrewName, about: "Keep Homebrew packages up to date", .tools, installed: true,
            settings: .init(.homebrew), permissions: [.appManagement])
        case .appUpdates: FeatureEntry(
            "arrow.down.app", name: FeatureStrings.appUpdates.pageTitle,
            about: FeatureStrings.appUpdates.hubDescription, .tools, installed: true, settings: .init(.appUpdates),
            permissions: [.notifications, .appManagement])
        case .screenshot: FeatureEntry(
            "camera.viewfinder", name: FeatureStrings.screenshot.pageTitle,
            about: FeatureStrings.screenshot.hubDescription, .tools, installed: true,
            settings: .init(.screenshot, sectionAnchor: .screenshot), permissions: [.screenRecording])
        case .cameraPreview: FeatureEntry(
            "web.camera", name: FeatureStrings.cameraPreview.pageTitle,
            about: FeatureStrings.cameraPreview.hubDescription, .tools, installed: true,
            settings: .init(.quickTools, sectionAnchor: .cameraPreview), permissions: [.camera])
        case .radialMenu: FeatureEntry(
            "circle.grid.cross", name: FeatureStrings.radialMenu.pageTitle,
            about: FeatureStrings.radialMenu.hubDescription, .tools, installed: true, settings: .init(.radialMenu),
            switches: [DefaultsKey.radialMenuEnabled], permissions: [.accessibility])
        case .scratchpad: FeatureEntry(
            "note.text", name: FeatureStrings.scratchpad.pageTitle, about: FeatureStrings.scratchpad.hubDescription,
            .tools, installed: true, settings: .init(.quickTools, sectionAnchor: .scratchpad))
        // The bar reads other apps' menus and windows and types at the caret, all of it through Accessibility.
        case .commandBar: FeatureEntry(
            "command", name: FeatureStrings.commandBar.pageTitle, about: FeatureStrings.commandBar.hubDescription,
            .tools, installed: true, settings: .init(.commandBar), permissions: [.accessibility])
        // The sound of the Mac is read through an audio grant of its own. Microphone access stays contextual, and
        // Accessibility only keeps typing timing.
        case .screenRecorder: FeatureEntry(
            "record.circle", name: FeatureStrings.recorder.pageTitle, about: FeatureStrings.recorder.hubDescription,
            .tools, installed: true, settings: .init(.screenshot, sectionAnchor: .screenRecorder),
            permissions: [.screenRecording, .accessibility, .audioCapture, .microphone])
        case .wallpaper: FeatureEntry(
            "photo.on.rectangle", name: FeatureStrings.wallpaper.pageTitle,
            about: FeatureStrings.wallpaper.hubDescription, .tools, installed: false,
            settings: .init(.quickTools, sectionAnchor: .wallpaper))
        case .killProcess: FeatureEntry(
            "xmark.octagon", name: FeatureStrings.killProcess.pageTitle,
            about: FeatureStrings.killProcess.hubDescription, .tools, installed: false, settings: .init(.killProcess))
        case .portManager: FeatureEntry(
            "network", name: FeatureStrings.portManager.title, about: FeatureStrings.portManager.hubDescription, .tools,
            installed: false, settings: .init(.portManager))
        case .focus: FeatureEntry(
            "scope", name: FeatureStrings.focusSettings.title,
            about: "Start focus sessions, limit distractions, and see where your time goes.", .tools, installed: false,
            settings: .init(.focus), permissions: [.accessibility, .calendar, .notifications])
        case .recall: FeatureEntry(
            "clock.arrow.circlepath", name: "Recall",
            about: "Search local screen history and revisit recorded moments.", .tools, installed: false,
            settings: .init(.recall))
        case .agentUsage: FeatureEntry(
            "gauge.with.dots.needle.50percent", name: "AI Usage",
            about: "See coding-agent quotas, reset times, provider status, and local token usage.", .tools,
            installed: false, settings: .init(.agentUsage), energy: .periodic)
        // Dynamic Island, then its extensions
        case .notch: FeatureEntry(
            "macbook", name: FeatureStrings.notch.title, about: FeatureStrings.notch.description, .dynamicIsland,
            installed: true, settings: .init(.notch), switches: [DefaultsKey.notchEnabled],
            permissions: [.accessibility, .automationPlayback], energy: .periodic)
        case .notchCalendar: FeatureEntry(
            "calendar", name: FeatureStrings.notchCalendar.title, about: FeatureStrings.notchCalendar.description,
            .dynamicIsland, installed: true, settings: .init(notch: .module(.calendar)),
            switches: [DefaultsKey.notchCalendarEnabled], permissions: [.calendar], energy: .periodic)
        case .notchNotifications: FeatureEntry(
            "bell", name: FeatureStrings.notchNotifications.title, about: FeatureStrings.notchNotifications.description,
            .dynamicIsland, installed: true, settings: .init(notch: .module(.notifications)),
            switches: [DefaultsKey.notchNotificationsEnabled], permissions: [.accessibility])
        case .notchGestures: FeatureEntry(
            "hand.draw", name: FeatureStrings.notchGestures.title, about: FeatureStrings.notchGestures.description,
            .dynamicIsland, installed: true, settings: .init(notch: .behavior),
            switches: [DefaultsKey.notchGesturesEnabled])
        // Its end becomes a notification where the island is hidden.
        case .notchTimer: FeatureEntry(
            "timer", name: FeatureStrings.notchActivities.timer,
            about: "Timers, a stopwatch and focused work sessions in the Dynamic Island.", .dynamicIsland,
            installed: true, settings: .init(notch: .module(.timer)), switches: [DefaultsKey.notchTimerEnabled],
            permissions: [.notifications])
        case .notchAccessories: FeatureEntry(
            "battery.25percent", name: FeatureStrings.notchActivities.accessories,
            about: FeatureStrings.notchActivities.accessoryDescription, .dynamicIsland, installed: true,
            settings: .init(notch: .activity), switches: [DefaultsKey.notchAccessoriesEnabled], energy: .periodic)
        case .notchLyrics: FeatureEntry(
            "quote.bubble", name: FeatureStrings.notchMusicExtras.lyrics,
            about: "Follow the lyrics of the current song in the Dynamic Island.", .dynamicIsland, installed: true,
            settings: .init(notch: .module(.music)), switches: [DefaultsKey.notchLyricsEnabled], energy: .periodic)
        case .notchQueue: FeatureEntry(
            "list.bullet", name: FeatureStrings.notchMusicExtras.queue,
            about: FeatureStrings.notchMusicExtras.queueDescription, .dynamicIsland, installed: true,
            settings: .init(notch: .module(.music)), switches: [DefaultsKey.notchQueueEnabled])
        // The bars read the player's own audio output, which macOS gates behind the same permission the mixer and the
        // recorder ask for.
        case .notchLiveEqualizer: FeatureEntry(
            "waveform", name: FeatureStrings.notchMusicExtras.liveEqualizer,
            about: "Move the Dynamic Island bars with the sound your player makes.", .dynamicIsland, installed: true,
            settings: .init(notch: .module(.music)), switches: [DefaultsKey.notchLiveEqualizer],
            permissions: [.audioCapture], energy: .periodic)
        case .notchDownloads: FeatureEntry(
            "arrow.down.circle", name: FeatureStrings.notchFiles.downloadsTitle,
            about: FeatureStrings.notchFiles.downloadsDescription, .dynamicIsland, installed: true,
            settings: .init(notch: .module(.downloads)), switches: [DefaultsKey.notchDownloadsEnabled],
            permissions: [.filesAndFolders])
        // Session logs and the saved limits sit in the home folder, outside every protected location, and no sign-in
        // or keychain item is used. Log changes arrive as file events; a timer keeps countdowns and limits current
        // while the section is on.
        case .notchAgents: FeatureEntry(
            "sparkles", name: FeatureStrings.notchAgents.title, about: FeatureStrings.notchAgents.hubDescription,
            .dynamicIsland, installed: true, settings: .init(notch: .module(.agents)),
            switches: [DefaultsKey.notchAgentsEnabled], energy: .periodic)
        // The chosen area is read with the screen capture other tools use, and the alert becomes a notification where
        // the island is hidden. It reads only while something is being watched, and stops on its own.
        case .notchWatch: FeatureEntry(
            "eye", name: FeatureStrings.notchWatch.title, about: FeatureStrings.notchWatch.description, .dynamicIsland,
            installed: true, settings: .init(notch: .module(.watch)), switches: [DefaultsKey.notchWatchEnabled],
            permissions: [.screenRecording, .notifications])
        // It only draws, and hears of what happens from the island itself: a blink every few seconds and a visit every
        // few minutes, both drawn by Core Animation, with one timer waiting for the next visit.
        case .notchMascot: FeatureEntry(
            "face.smiling", name: FeatureStrings.notchMascot.title, about: FeatureStrings.notchMascot.hubDescription,
            .dynamicIsland, installed: false, settings: .init(.notchMascot), switches: [DefaultsKey.notchMascotEnabled],
            energy: .periodic)
        // System monitor
        case .wifiPanel: FeatureEntry(
            "wifi", name: FeatureStrings.connectionPanels.wifi,
            about: "See your Wi-Fi connection, join nearby networks and run diagnostics from the menu bar.", .monitor,
            installed: false, settings: .init(.general, sectionAnchor: .wifiPanel))
        case .bluetoothPanel: FeatureEntry(
            "wave.3.right", name: FeatureStrings.connectionPanels.bluetooth,
            about: "Connect paired devices, see battery levels and assign device shortcuts from the menu bar.",
            .monitor, installed: false, settings: .init(.general, sectionAnchor: .bluetoothPanel))
        case .monitorCPU: FeatureEntry(
            "cpu", name: s.monitorShowCPU, about: "Processor usage and temperature", .monitor, installed: true,
            settings: .init(.monitor), permissions: [.notifications], energy: .periodic)
        case .monitorGPU: FeatureEntry(
            "rectangle.connected.to.line.below", name: s.monitorShowGPU, about: "Graphics usage and temperature",
            .monitor, installed: true, settings: .init(.monitor), energy: .periodic)
        case .monitorMemory: FeatureEntry(
            "memorychip", name: s.monitorShowMemory, about: "Memory use and pressure", .monitor, installed: true,
            settings: .init(.monitor), permissions: [.notifications], energy: .periodic)
        case .monitorNetwork: FeatureEntry(
            "network", name: s.monitorShowNetwork, about: "Network speed and usage", .monitor, installed: true,
            settings: .init(.monitor), energy: .periodic)
        case .monitorDisk: FeatureEntry(
            "internaldrive", name: s.diskSection, about: "Disk space and activity", .monitor, installed: true,
            settings: .init(.monitor), permissions: [.notifications], energy: .periodic)
        case .monitorPower: FeatureEntry(
            "bolt.fill", name: s.powerSection, about: "Battery, power and charging", .monitor, installed: true,
            settings: .init(.monitor, sectionAnchor: .charging), permissions: [.notifications], energy: .periodic)
        case .connectedDevices: FeatureEntry(
            "cable.connector", name: FeatureStrings.connectedDevices.title,
            about: FeatureStrings.connectedDevices.hubDescription, .monitor, installed: true, settings: .init(.monitor),
            energy: .periodic)
        case .fanControl: FeatureEntry(
            "fanblades.fill", name: FeatureStrings.fanControl.title, about: FeatureStrings.fanControl.hubDescription,
            .monitor, installed: false, settings: .init(.monitor, sectionAnchor: .fanControl))
        // Tools
        // Installed, but hiding starts off. Accessibility only to open and move other apps' items; hiding works
        // without it.
        case .menuBarManager: FeatureEntry(
            "menubar.rectangle", name: "Menu Bar Manager", about: FeatureStrings.menuBar.managerDescription(), .tools,
            installed: true, settings: .init(.menuBar), switches: [DefaultsKey.menuBarManagerEnabled],
            permissions: [.accessibility])
        // Installed, but the clock item starts off; the Today tab costs nothing until opened. Calendar for its agenda.
        case .menuBarClock: FeatureEntry(
            "calendar.badge.clock", name: "Clock, Today & Weather",
            about: "A custom menu bar clock with a month calendar, agenda with join buttons and world clocks, and the weather as its own menu bar item and tab.",
            .tools, installed: true, settings: .init(.menuBar), permissions: [.calendar, .reminders])
        case .dictation: FeatureEntry(
            "waveform.and.mic", name: DictationStrings.current.title, about: DictationStrings.current.hub, .tools,
            installed: false, settings: .init(.quickTools, sectionAnchor: .dictation),
            permissions: [.microphone, .accessibility])
        }
    }
}
