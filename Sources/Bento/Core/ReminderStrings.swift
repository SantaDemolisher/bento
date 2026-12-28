// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Reminders' words. English only, like every feature Bento adds.
struct ReminderStrings {
    let title = "My Reminders"
    let commandSubtitle = "Reminders"
    let due = "Due"
    let kind = "Reminder"
    let nothingDue = "Nothing due today."
    let pageEmpty = "No open reminders. Type “remind me to …” to add one."
    let add = "Add Reminder"
    let tick = "Mark as Done"
    let untick = "Mark as Not Done"
    let done = "Done"
    let undoHint = "Return brings it back"
    let overdue = "Overdue"
    let noDate = "No date"
    let passed = "Already passed"
    let today = "Today"
    let tomorrow = "Tomorrow"
    let yesterday = "Yesterday"
    let inAnHour = "Remind Me in 1 Hour"
    let tomorrowMorning = "Remind Me Tomorrow Morning"
    let openApp = "Open Reminders"
    let needsAccess = "Bento needs access to Reminders"
    let allowHelp = "See what’s due and add reminders by typing."
    let deniedHelp = "Reminders access is off for Bento."
    let allow = "Allow Reminders"
    let openPrivacy = "Open Privacy Settings"
    let noList = "Reminders has no list to add to."
    let gone = "That reminder is no longer there."
    let placeholder = "Add: Essay draft fri 7pm #School"
    let settingsToggle = "Show reminders that are due, and add them by typing"
    let settingsHelp = "Also in the launcher: “remind me to call mom fri 5pm”, or My Reminders. #School picks a list."
    let permissionExplain = "Shows what is due in Today and the launcher, and adds, moves and ticks off the reminders you choose."

    func added(_ title: String) -> String { "Added “\(title)”" }
    func more(_ count: Int) -> String { "\(count) more" }

    static func language(_: AppLanguage) -> ReminderStrings { ReminderStrings() }
    static var current: ReminderStrings { language(L10n.shared.language) }
}
