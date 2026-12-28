// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchEditorStrings {
    var centerDisplay: String { "Center display" }
    let layout = "Layout"
    let content = "Content"
    let activity = "Activity"
    let behavior = "Behavior"
    let layoutHint = "Click + to add a button. Drag buttons around the island. Click a button to edit it."
    let addButton = "Add button"
    let editButton = "Edit button"
    let removeButton = "Remove button"
    let buttonName = "Name"
    let position = "Position"
    let bottom = "Bottom"
    let sectionActions = "Open a section"
    let quickActions = "Quick actions"
    let findAction = "Find an action"
    let reorderHint = "Drag to reorder. Click the checkmark to show or hide."
    let opening = "Opening"
    let clickOpen = "Click to open"
    let hoverPreview = "Preview on hover"
    let hoverExpand = "Expand on hover"
    let hiddenUntilHover = "Hidden until hover"
    let hiddenShowsActivity = "Show activity and indicators"
    let hiddenShowsActivityHint = "Comes into view while an activity runs or an indicator shows, then hides again."
    let resting = "At rest"
    let destinations = "Where things open"
    let separate = "Separate window"
    let feedback = "Indicators"
    let privacy = "Privacy"
    let reopening = "When reopening"
    let lastPage = "Last page"
    let openActivity = "Open the visible activity"
    let openActivityHint = "When the closed island shows music, a timer or another activity, it opens on that page instead."
    let activationTime = "Activation time"
    let activationTimeHint = "Keep the pointer over the island for this long to open it."
    let activationTimeFormat = "%.2f s"
    let closeTime = "Closing time"
    let closeTimeHint = "Wait this long after the pointer leaves the island before closing it."
    let enableFeatureFormat = "Enable “%@” in Features."
    let enableSettingFormat = "Enable “%@” in its settings."
    let showPageFormat = "Show “%@” on the Content tab."
    let keyboardLightUnavailable = "Keyboard backlight control is unavailable on this Mac."
    let appPanelHint = "Choose where clicking the Bento menu bar icon opens the app panel, on any display."
    let hideMenuBarIcon = "Hide the menu bar icon"
    let hideMenuBarIconHint = "Settings and the app panel open from Dynamic Island. The icon returns when the island is off or hidden in full screen, or when an update is ready or the microphone is muted."
    let sections = "Sections"
    let sectionsHint = "Drag to reorder. Uncheck a section to hide it from the island."
    let preview = "Preview"
    let hiddenInIsland = "Hidden from the island"
    let openFeatures = "Open Features"
    let cameraPreview = "The camera turns on only in the island."
    let noOptions = "This section has no options."
    let controlsSummary = "Playback, volume, brightness and your shortcuts."
    let mixerSummary = "The volume of each app, and where sound plays."
    let musicSummary = "The song playing now, with its controls."
    let clipboardSummary = "What you copied recently, ready to paste again."
    let capturesSummary = "Your latest screenshots and recordings."
    let filesSummary = "A shelf for the files you drop on the island."
    let systemSummary = "CPU, memory, disk, network and battery at a glance."
    let toolsSummary = "Tools and utilities, one click away."
    let calendarSummary = "Today’s events and the month ahead."
    let notificationsSummary = "Your Mac’s notifications, kept in the island."
    let timerSummary = "Timer, Pomodoro and stopwatch."
    let cameraSummary = "A mirror to check yourself before a call."
    let downloadsSummary = "Downloads in progress and just finished."
    let scratchpadSummary = "Quick notes that save by themselves."
    var agentsSummary: String { "Local agent usage, plan limits and active sessions." }
    let watchSummary = "Any part of a window, read live, with an alert when it changes."

    func enableFeature(_ title: String) -> String { String(format: enableFeatureFormat, title) }
    func enableSetting(_ title: String) -> String { String(format: enableSettingFormat, title) }
    func showPage(_ title: String) -> String { String(format: showPageFormat, title) }

    /// One line on what a section of the island shows.
    func summary(_ module: NotchModule) -> String {
        switch module {
        case .controls: return controlsSummary
        case .mixer: return mixerSummary
        case .music: return musicSummary
        case .clipboard: return clipboardSummary
        case .captures: return capturesSummary
        case .files: return filesSummary
        case .system: return systemSummary
        case .tools: return toolsSummary
        case .calendar: return calendarSummary
        case .notifications: return notificationsSummary
        case .timer: return timerSummary
        case .camera: return cameraSummary
        case .downloads: return downloadsSummary
        case .scratchpad: return scratchpadSummary
        case .agents: return agentsSummary
        case .watch: return watchSummary
        }
    }
}

extension FeatureStrings {
    static func notchEditor(_ language: AppLanguage) -> NotchEditorStrings { NotchEditorStrings() }
}
