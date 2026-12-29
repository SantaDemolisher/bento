// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The services that start, pause and stop with the island.
enum NotchNeighbour {
    case accessories, agentSessions, agentUsage, brightness, calendar, camera, commandBar, downloads, fileTools
    case levels, lockScreen, lyrics, monitor, music, notifications, shelf, timer, volumeKeys, watch

    enum Order {
        case sync, start, stop, suspend, pause
        case session(NotchSessionState), sound(Bool), visible(Bool), needs(SystemMonitorPanelNeeds)
    }

    /// Replaced in tests, which must never start the real ones.
    static var tell: (NotchNeighbour, Order) -> Void = { $0.obey($1) }

    /// One line per order: Tests/generate_sources.py reads them, as it does NotchPort's.
    private func obey(_ order: Order) {
        switch (self, order) {
        case (.accessories, .sync): NotchAccessoryService.shared.syncWithPreferences()
        case (.accessories, .stop): NotchAccessoryService.shared.stop()
        case (.accessories, .suspend): NotchAccessoryService.shared.suspend()
        case (.agentSessions, .sync): AgentSessionCenter.shared.syncWithPreferences()
        case (.agentSessions, .suspend): AgentSessionCenter.shared.releaseQuestions()
        case (.agentUsage, .sync): AgentUsageService.shared.syncWithPreferences()
        case (.agentUsage, .stop): AgentUsageService.shared.stop()
        case (.agentUsage, .pause): AgentUsageService.shared.pauseForNotch()
        case (.brightness, .sync): BrightnessService.shared.syncWithPreferences()
        case (.calendar, .sync): NotchCalendarService.shared.syncWithPreferences()
        case (.calendar, .stop): NotchCalendarService.shared.stop()
        case (.camera, .stop): CameraPreviewService.shared.hideEmbedded()
        case (.commandBar, .stop): CommandBarService.shared.islandDidClose()
        case (.downloads, .sync): NotchDownloadService.shared.syncWithPreferences()
        case (.downloads, .stop): NotchDownloadService.shared.stop()
        case (.fileTools, .sync): NotchFileToolsService.shared.syncWithPreferences()
        case (.fileTools, .stop): NotchFileToolsService.shared.stop()
        case (.levels, .sync): NotchAudioLevelService.shared.syncWithPreferences()
        case (.levels, .stop): NotchAudioLevelService.shared.stop()
        case (.lockScreen, .stop): NotchLockScreenService.shared.close()
        case let (.lockScreen, .session(session)): NotchLockScreenService.shared.sync(session)
        case let (.lockScreen, .sound(locking)): NotchLockScreenService.shared.playSound(locking: locking)
        case (.lyrics, .stop): NotchLyricsService.shared.stop()
        case let (.monitor, .visible(visible)): SystemMonitor.shared.setNotchVisible(visible)
        case let (.monitor, .needs(needs)): SystemMonitor.shared.setNotchDetailNeeds(needs)
        case (.music, .start): NotchMusicService.shared.start()
        case (.music, .stop): NotchMusicService.shared.stop()
        case (.notifications, .sync): NotchNotificationService.shared.syncWithPreferences()
        case (.notifications, .stop): NotchNotificationService.shared.stop()
        case (.shelf, .sync): ShelfService.shared.syncWithPreferences()
        case (.timer, .sync): NotchTimerService.shared.syncWithPreferences()
        case (.timer, .stop): NotchTimerService.shared.stop()
        case (.timer, .suspend): NotchTimerService.shared.suspend()
        case (.volumeKeys, .sync): PreciseVolumeRollerService.shared.syncWithPreferences()
        case (.watch, .sync): NotchWatchService.shared.syncWithPreferences()
        case (.watch, .stop): NotchWatchService.shared.stop()
        default: assertionFailure("The island never asks \(self) to \(order)")
        }
    }
}
