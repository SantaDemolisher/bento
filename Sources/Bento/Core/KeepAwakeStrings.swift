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

    // Bento: agents-awake
    let agentsToggle = "AI agents"
    let agentsCommand = "Keep awake while agents work"
    let agentsCommandOff = "Stop keeping awake while agents work"
    let agentsLid = "Close the lid and Claude or Codex keeps going, then the Mac sleeps."
    let agentsLidOff = "Closing the lid still puts the Mac to sleep. With closed-lid mode, Claude or Codex keeps going and the Mac sleeps after."
    let agentsLidSetUp = "Allow Closed Lid…"
    let agentsLocked = "Pause while the Mac is locked is on, so this stops when closing the lid locks the Mac."
    let agentsGrace = "Stay awake after the last turn"
    let agentsLimits = "A silent session counts for up to 10 minutes, or 45 while Claude runs a command. A question waiting for you does not count, or counts as silence where Bento can’t see it. Some agent apps also keep the Mac awake themselves."
    let agentsNone = "No Claude or Codex sessions on this Mac yet."
    let agentsHidden = "Claude and Codex are both off in the AI settings, so there is nothing to follow."
    let agentsWaiting = "Agents are done. Staying awake a little longer."
    let heatTitle = "Keep Awake ended: the Mac got too hot"
    let heatBody = "It was too hot to keep running with the lid closed. Turn Keep Awake on again once it has cooled."

    /// Names the work rather than counting minutes, so it stays true unredrawn.
    func agentsActive(_ agents: [AgentWork]) -> String {
        guard let first = agents.min(by: { $0.since < $1.since }) else { return automationActive }
        let more = agents.count > 1 ? " and \(agents.count - 1) more" : ""
        return "Awake for \(first.project): \(first.provider.displayName)\(more), since \(first.since.formatted(date: .omitted, time: .shortened))"
    }

    func activeStatus(for conditions: Set<KeepAwakeAutomationCondition>, waitingForPower: Bool,
                      waitingForAgents: Bool = false, agents: [AgentWork] = []) -> String {
        if waitingForPower { return self.waitingForPower }
        if waitingForAgents { return agentsWaiting }
        if conditions.contains(.agents) { return agentsActive(agents) }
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
