// SPDX-License-Identifier: GPL-3.0-or-later

struct FocusSettingsStrings {
    let title = "Focus"
    let intention = "One thing"
    let session = "Session"
    let hardLock = "Hard lock"
    let agenda = "Today’s agenda"
    let doNotDisturb = "Do Not Disturb"
    let eyeBreaks = "Eye breaks"
    let sessionHistory = "Session history"
    let blockList = "Block list"
    let alwaysAllow = "Always allow"
    let mindfulPause = "Mindful pause"
    let schedules = "Schedules"
    let browserAccess = "Browser access"
    let screenTime = "Screen time"
    let retention = "Recording & retention"
    let appLimits = "Daily app limits"

    static func localized(_ language: AppLanguage) -> FocusSettingsStrings { .init() }
}
