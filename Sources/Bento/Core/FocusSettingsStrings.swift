// SPDX-License-Identifier: GPL-3.0-or-later

struct FocusSettingsStrings {
    let title: String
    let intention: String
    let session: String
    let hardLock: String
    let agenda: String
    let doNotDisturb: String
    let eyeBreaks: String
    let sessionHistory: String
    let blockList: String
    let alwaysAllow: String
    let mindfulPause: String
    let schedules: String
    let browserAccess: String
    let screenTime: String
    let retention: String
    let appLimits: String

    static func localized(_ language: AppLanguage) -> FocusSettingsStrings {
        switch language {
        case .enUS:
            return .init(title: "Focus", intention: "One thing", session: "Session", hardLock: "Hard lock",
                         agenda: "Today’s agenda", doNotDisturb: "Do Not Disturb", eyeBreaks: "Eye breaks",
                         sessionHistory: "Session history", blockList: "Block list", alwaysAllow: "Always allow",
                         mindfulPause: "Mindful pause", schedules: "Schedules", browserAccess: "Browser access",
                         screenTime: "Screen time", retention: "Recording & retention", appLimits: "Daily app limits")
        }
    }
}
