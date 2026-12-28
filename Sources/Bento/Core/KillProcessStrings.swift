// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the Kill Process feature. Same contract as the other
/// FeatureStrings structs: memberwise init in declaration order, one static
/// per language, all in this file.
struct KillProcessFeatureStrings {
    let pageTitle = "Kill Process"
    let browseSubtitle = "Browse & Kill"
    let hubDescription = "Search running processes and force quit, restart, or kill process trees"
    let searchPlaceholder = "Filter by name"
    let columnProcess = "Process"
    let columnCPU = "CPU"
    let columnMemory = "Memory"
    let columnPID = "PID"
    let groupToggle = "Group related processes"
    let groupCaption = "Groups helper processes under the app responsible for them."
    let commandBarToggle = "Show in Command Bar"
    let commandBarCaption = "Adds running processes to the Command Bar, so you can find and kill them without opening Settings."
    let refreshTooltip = "Refresh"
    let pidLabelFormat = "PID %d"
    let processCountFormat = "Processes: %d"
    let killButton = "Kill"
    let forceKillButton = "Force Kill"
    let killAllFormat = "Kill All “%@”"
    let killTreeButton = "Kill Process Tree"
    let restartButton = "Restart"
    let copyPID = "Copy PID"
    let copyPath = "Copy Path"
    let emptyStateTitle = "No Processes Found"
    let confirmKillFormat = "Kill %@?"
    let confirmForceKillFormat = "Force Kill %@?"
    let confirmKillAllFormat = "Kill all “%@” processes?"
    let confirmKillTreeFormat = "Kill %@ and all its child processes?"
    let killFailedTitle = "Couldn’t Kill Process"
    let killFailedMessage = "The process may have already exited or require additional privileges."
    let adminPromptFormat = "Bento needs administrator access to end “%@”."
}

extension FeatureStrings {
    static func killProcess(_ language: AppLanguage) -> KillProcessFeatureStrings { .enUS }
}

extension KillProcessFeatureStrings {
    static let enUS = KillProcessFeatureStrings()
}
