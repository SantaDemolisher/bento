// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the Kill Process feature.
struct KillProcessFeatureStrings {
    let pageTitle = "Kill Process"
    let hubDescription = "Search running processes and force quit, restart, or kill process trees"
    let searchPlaceholder = "Filter by name"
    let commandBarToggle = "Show in Command Bar"
    let commandBarCaption = "Adds running processes to the Command Bar, so you can find and kill them without opening Settings."
    let pidLabelFormat = "PID %d"
    let processCountFormat = "Processes: %d"
    let killButton = "Kill"
    let forceKillButton = "Force Kill"
    let killAllFormat = "Kill All “%@”"
    let killTreeButton = "Kill Process Tree"
    let restartButton = "Restart"
    let copyPID = "Copy PID"
    let copyPath = "Copy Path"
    let confirmKillFormat = "Kill %@?"
    let confirmForceKillFormat = "Force Kill %@?"
    let confirmKillAllFormat = "Kill all “%@” processes?"
    let confirmKillTreeFormat = "Kill %@ and all its child processes?"
    let adminPromptFormat = "Bento needs administrator access to end “%@”."
}
