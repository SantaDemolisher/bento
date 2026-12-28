// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct KeepAwakeAutomationStrings {
    let automationSection = "Automation"
    let automationCaption = "Starts when any selected condition is active."
    let automationOff = "Off"
    let externalDisplayToggle = "External display"
    let externalDisplayActive = "Active while an external display is connected"
    let powerToggle = "Power"
    let powerActive = "Active while connected to power"
    let powerDisconnectDelay = "Delay after unplugging power"
    let waitingForPower = "Waiting for power to return…"
    let runningAppsToggle = "Applications"
    let runningAppsActive = "Active while a selected app is running"
    let runningAppsListTitle = "Selected apps"
    let runningAppsAddButton = "Add an app…"
    let runningAppsRemoveButton = "Remove"
    let runningAppsListCaption = "Keep Awake starts while any of these apps is open, even in the background."
    let automationActive = "Active because an automatic condition is met"
    let pauseWhenLockedToggle = "Pause while the Mac is locked"
    let pauseWhenLockedCaption = "Follows normal sleep rules while locked and resumes the remaining session after you unlock."
    let matchAny = "Any"
    let matchAll = "All"
    let automationCaptionAll = "Starts only when every selected condition is active."

    /// The caption under the condition tiles. The Any wording predates the
    /// match mode and would lie about an All setup, so it is chosen here
    /// rather than read straight out of the struct (issue #1587).
    func caption(requireAll: Bool) -> String {
        requireAll ? automationCaptionAll : automationCaption
    }

    func activeStatus(for conditions: Set<KeepAwakeAutomationCondition>, waitingForPower: Bool) -> String {
        if waitingForPower { return self.waitingForPower }
        if conditions == [.externalDisplay] { return externalDisplayActive }
        if conditions == [.power] { return powerActive }
        if conditions == [.runningApps] { return runningAppsActive }
        return automationActive
    }
}

struct KeepAwakeDisplaySleepStrings {
    let allowDisplaySleep: String
    let allowDisplaySleepCaption: String
}

extension FeatureStrings {
    static func keepAwakeAutomation(_ language: AppLanguage) -> KeepAwakeAutomationStrings { .enUS }

    static func keepAwakeDisplaySleep(_ language: AppLanguage) -> KeepAwakeDisplaySleepStrings { .enUS }
}

extension KeepAwakeDisplaySleepStrings {
    static let enUS = KeepAwakeDisplaySleepStrings(
        allowDisplaySleep: "Allow the display to sleep",
        allowDisplaySleepCaption: "Keeps the Mac awake while the display follows its normal sleep timer."
    )

}

extension KeepAwakeAutomationStrings {
    static let enUS = KeepAwakeAutomationStrings()
}
