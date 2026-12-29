// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum LocalizationTests {
    /// The texts with something to fill in, and what the code fills them with. `String(format:)`
    /// crashes or prints nonsense when a text asks for anything else.
    static let formats = [
        "@": """
            agentSessions.commandJump app.cleanerAutoNotificationFormat app.cleanerCleanSizeFormat
            app.cleanerScheduleLastFormat app.cleanerScheduleNextFormat app.cleanerScheduleRanFormat
            app.homebrewConfirmInstallBodyFormat app.homebrewConfirmUninstallBodyFormat
            app.homebrewConfirmUpgradeBodyFormat app.homebrewOperationElapsedFormat
            app.homebrewOperationFailedFormat app.homebrewOperationInstallFormat
            app.homebrewOperationInstalledFormat app.homebrewOperationUninstallFormat
            app.homebrewOperationUninstalledFormat app.homebrewOperationUpgradeFormat
            app.homebrewOperationUpgradedFormat app.homebrewTrustCaption app.mediaResultSavedFormat
            app.mixerInputErrorFormat app.mixerSystemOutputErrorFormat app.powerAdapterMaxFormat
            app.secureInputHeldFormat app.secureInputRevealFormat app.secureInputSwitcherHeldFormat
            app.shortcutConflictFormat app.shortcutTakeOverOffer app.switcherIconRowMode
            app.switcherUsageHintFormat app.switcherWindowlessAppsLockedFormat app.uninstallerFreedFormat
            app.uninstallerHomebrewPackageFormat app.uninstallerRefusedLinkFormat
            app.uninstallerRefusedNestedFormat app.uninstallerRefusedSelfFormat
            app.uninstallerRefusedSharedFormat app.uninstallerRefusedSystemFormat
            app.uninstallerRefusedUnidentifiedFormat app.uninstallerStillOpenFormat app.urlCleanerRemovedFormat
            appUpdates.lastCheckFormat appUpdates.nextCheckFormat appUpdates.notificationBodyFormat
            appUpdates.skipVersionFormat appUpdates.skippedVersionFormat backup.configFileConfirmFormat
            commandBar.aliasTakenFormat commandBar.forceQuitAppConfirmFormat commandBar.forceQuitAppFormat
            commandBar.keepAwakeForFormat commandBar.needsSetupFormat commandBar.quitConfirmFormat
            commandBar.quitFormat commandBar.restartAppFormat commandBar.turnOffFormat commandBar.turnOnFormat
            commandBar.uninstallAppFormat diskImageInstaller.alreadyInstalledBodyFormat
            diskImageInstaller.installingFormat hub.neverUsedMessageFormat hub.notchUninstallMessageFormat
            hub.presetConfirmFormat hub.usedByFormat killProcess.adminPromptFormat
            killProcess.confirmForceKillFormat killProcess.confirmKillAllFormat killProcess.confirmKillFormat
            killProcess.confirmKillTreeFormat killProcess.killAllFormat launcher.aiRetryFormat
            launcher.aiRetryRemoteFormat launcher.allowTabsFormat launcher.askAIFormat
            launcher.bookmarkCaptionFormat launcher.fallbackHeadingFormat launcher.historyCaptionFormat
            launcher.searchScreenHistoryFormat launcher.settingsAIRewriteFormat
            launcher.settingsAIUseForAllFormat launcher.startTimerFormat launcher.tabCaptionFormat
            mediaImageConverter.grewBytesFormat mediaImageConverter.savedBytesFormat
            monitorAlerts.batteryTemperatureBodyFormat monitorAlerts.cpuTemperatureBodyFormat
            notchAgents.cachedFormat notchAgents.claudeLimitsCurrentFormat notchAgents.claudeLimitsStaleFormat
            notchAgents.finishedFormat notchAgents.leftFormat notchAgents.pricesFromFormat
            notchAgents.resetsExpiryFormat notchAgents.savedFormat notchAgents.tokensFormat
            notchAgents.updatedFormat notchAgents.usedFormat notchAgents.writtenFormat
            notchEditor.enableFeatureFormat notchEditor.enableSettingFormat notchEditor.showPageFormat
            notchMusicExtras.openNamedPlayer notchWatch.reachedFormat notchWatch.showsFormat
            notchWatch.sinceFormat onboarding.doneLauncherFormat onboarding.keepShortcutFormat
            portManager.terminateFormat quickToggles.quitAppsQuitAllExcept quickToggles.quitAppsQuitOne
            quitProtection.doubleCloseHUDFormat quitProtection.doubleQuitHUDFormat
            quitProtection.extraCloseHUDFormat quitProtection.extraQuitHUDFormat
            quitProtection.holdCloseHUDFormat quitProtection.holdQuitHUDFormat
            radialMenu.deleteProfileConfirmFormat radialMenu.mediaOpenAppFormat recorder.savedHUDFormat
            scratchpad.deletePadMessageFormat screenshot.savedAndCopiedHUDFormat screenshot.savedHUDFormat
            screenshotNaming.renamedFormat shortcuts.superKeyAlternativeFormat siteSearch.openFormat
            siteSearch.searchFormat superKey.rightKeyFormat whatsAppDownloads.nextRunFormat
            """,
        "d": """
            app.cleanerScreenshotsAfterFormat app.cleanerScreenshotsCaptionFormat app.cutMovedPluralFormat
            app.homebrewDependencyUpdatesFormat app.shelfSelectedFormat app.uninstallerFailedMoreFormat
            app.urlCleanerRulesCountPluralFormat appUpdates.updateSelectedFormat
            clipboard.clearRecentConfirmFormat clipboard.copySelectedFormat clipboard.deleteSelectedFormat
            clipboard.fileCountFormat clipboard.pasteSelectedFormat clipboardRetention.daysFormat
            commandBar.rowShortcutsLimitFormat connectedDevices.devicesConnectedFormat cpuCores.coreFormat
            fanControl.currentRPMFormat fanControl.fanNameFormat fanControl.rpmFormat fanControl.targetRPMFormat
            killProcess.pidLabelFormat killProcess.processCountFormat mediaImageConverter.batchSavedFormat
            mediaImageConverter.filesSelectedFormat mediaImageConverter.profileDefaultNameFormat
            monitorAlerts.batteryBodyFormat monitorAlerts.cpuBodyFormat mouseButtons.otherButtonFormat
            notchCalendar.weekNumber portManager.openFormat recorder.countdownSecondsFormat
            recorder.frameRateFormat recorder.gifTooLongFormat scratchpad.padLimitFormat
            screenshot.delaySecondsFormat screenshot.fileNumberNextFormat whatsAppDownloads.daysFormat
            whatsAppDownloads.firstMessageFormat whatsAppOrganizer.minutesFormat
            """,
        "@ @": """
            app.homebrewPopularityFormat app.mediaResultSizeFormat app.menuBarIconManagerHintFormat
            commandBar.answerMemoryFormat commandBar.answerStorageFormat diskImageInstaller.installedBodyFormat
            diskImageInstaller.installedKeepingDownloadBodyFormat
            diskImageInstaller.installedKeepingMountBodyFormat
            diskImageInstaller.installedKeptDownloadBodyFormat diskImageInstaller.promptBodyFormat
            launcher.searchWebFormat launcher.settingsAISplitFormat launcher.timeZoneCaptionFormat
            mediaImageConverter.batchSummaryItemFormat monitorAlerts.diskBodyFormat
            notchAgents.planMultipleFormat siteSearch.keywordHintFormat superKey.panelCaptionFormat
            """,
        "d d": """
            app.cutMovingCountFormat app.uninstallerSelectedFormat commandBar.argumentRangeFormat
            commandBar.selectionCountFormat hub.activeCountFormat launcher.formStepFormat
            mediaImageConverter.batchPartialFormat mediaImageConverter.batchSummaryHeaderFormat
            notchActivities.sessionProgress portManager.terminateMessageFormat
            """,
        "d d d": """
            whatsAppOrganizer.notificationFormat whatsAppOrganizer.resultFormat
            """,
        "d @": """
            whatsAppDownloads.cleanSelectedFormat whatsAppDownloads.resultsFormat
            """,
        "f": """
            notchEditor.activationTimeFormat
            """,
        "@ d d d": """
            whatsAppOrganizer.lastRunFormat
            """,
        "@ d @ d": """
            whatsAppDownloads.lastRunFormat
            """,
        "d @ d": """
            whatsAppDownloads.notificationFormat
            """,
    ]
    /// Written with percent signs that people read, not that Bento fills in.
    static let showsPatterns = ["screenshot.subfolderCaption", "screenshot.fileNamePatternCaption"]

    static func texts(in value: Any, _ name: String) -> [(name: String, text: String)] {
        Mirror(reflecting: value).children.flatMap { child -> [(name: String, text: String)] in
            let name = child.label.map { name + "." + $0 } ?? name
            return (child.value as? String).map { [(name, $0)] } ?? texts(in: child.value, name)
        }
    }

    static func check(_ catalogs: [(String, Any)], formats: [String: String], suite: TestSuite) {
        var found: [String: Set<String>] = [:]
        for (name, catalog) in catalogs {
            let texts = texts(in: catalog, name)
            suite.expect(!texts.isEmpty, "\(name) has texts")
            for (name, text) in texts {
                suite.expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(name) says something")
                suite.expect(!text.contains("\u{2014}"), "\(name) has no em dash")
                let format = TestFormat.parse(text)
                suite.expect(format != nil || !name.hasSuffix("Format"), "\(name) is a format that can be filled in")
                guard let arguments = format?.arguments, !arguments.isEmpty, !showsPatterns.contains(name) else { continue }
                found[arguments.sorted { $0.key < $1.key }.map(\.value).joined(separator: " "), default: []].insert(name)
            }
        }
        for kind in Set(found.keys).union(formats.keys).sorted() {
            let wanted = Set((formats[kind] ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
            suite.expect(found[kind] ?? [] == wanted,
                         "these texts are filled with \(kind): \(wanted.symmetricDifference(found[kind] ?? []).sorted())")
        }
    }

    static func run(_ suite: TestSuite) {
        check(catalogs + [("app", L10n.s), ("dictation", DictationStrings.current),
                          ("eventAlerts", EventAlertStrings.current)], formats: formats, suite: suite)

        // Texts read in one place are written there, so the source is read for them.
        let known: Set = ["PanelOverviewSupport", "BentoBarView", "SetupChecklistSettings", "NotchLyricsSupport"]
        let files = FileManager.default.enumerator(at: URL(fileURLWithPath: "Sources/Bento"),
                                                   includingPropertiesForKeys: nil)
        for case let file as URL in files ?? .init() where file.pathExtension == "swift" {
            let name = file.deletingPathExtension().lastPathComponent
            guard !known.contains(name), let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let line = source.split(separator: "\n").first {
                $0.contains("\u{2014}") && $0.drop(while: \.isWhitespace).prefix(2) != "//"
                    && $0.split(separator: "\"", omittingEmptySubsequences: false).enumerated().contains { part in
                        part.offset % 2 == 1 && part.element.contains("\u{2014}")
                            && part.element.contains(where: \.isLetter)
                    }
            }
            suite.expect(line == nil, "\(name) writes no em dash in a text: \(line ?? "")")
        }

        let disk = [L10n.s.diskMenuBarStyleLabel, L10n.s.diskMenuBarUsedPercentage,
                    L10n.s.diskMenuBarAvailableSpace, L10n.s.diskMenuBarUsedSpace]
        suite.expect(disk == ["Disk display", "Used percentage", "Available space", "Used space"],
                     "disk picker uses a dedicated label and complete option names")
        suite.expect(!disk.contains(FeatureStrings.menuBarAppearance.label),
                     "disk picker label is distinct from usage display")

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let late = utc.date(from: DateComponents(year: 2026, month: 9, day: 23, hour: 23, minute: 5))!
        for system in ["en_BR", "en_US@hours=h23"] {
            var clock = Date.FormatStyle.dateTime.hour().minute()
                .locale(.interface(system: Locale(identifier: system)))
            clock.timeZone = utc.timeZone
            suite.expect(late.formatted(clock) == "23:05",
                         "English follows a 24-hour region or clock setting instead of its own 12-hour default")
        }
        suite.expect(Locale.interface(system: Locale(identifier: "de_DE")).firstDayOfWeek == .monday,
                     "the first day of the week follows the region")
    }
}

/// Compare argument identities, not sorted conversion letters: swapping %1$d
/// and %2$@ is unsafe even though the old sorted list looked unchanged.
struct TestFormat {
    let arguments: [Int: String]
    let conversions: [String]
    private static let token = try! NSRegularExpression(
        pattern: #"%(?:([1-9][0-9]*)\$)?[-+ #0']*[0-9]*(?:\.[0-9]+)?(hh|ll|[hljztLq])?([@diuoxXfFeEgGaAcCsSp])"#)

    static func parse(_ text: String) -> TestFormat? {
        let string = text as NSString
        var cursor = 0
        var nextArgument = 1
        var arguments: [Int: String] = [:]
        var conversions: [String] = []
        var usesPositions: Bool?
        while cursor < string.length {
            guard string.character(at: cursor) == 37 else { cursor += 1; continue }
            if cursor + 1 < string.length, string.character(at: cursor + 1) == 37 {
                cursor += 2
                continue
            }
            guard let match = token.firstMatch(in: text, options: .anchored,
                range: NSRange(location: cursor, length: string.length - cursor)) else { return nil }
            func capture(_ index: Int) -> String {
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : string.substring(with: range)
            }
            let position = Int(capture(1))
            if !capture(1).isEmpty && position == nil { return nil }
            if let usesPositions, usesPositions != (position != nil) { return nil }
            usesPositions = position != nil
            let index = position ?? nextArgument
            let conversion = capture(2) + capture(3)
            if let previous = arguments[index], previous != conversion { return nil }
            arguments[index] = conversion
            conversions.append(conversion)
            nextArgument += 1
            cursor = NSMaxRange(match.range)
        }
        return TestFormat(arguments: arguments, conversions: conversions)
    }
}
