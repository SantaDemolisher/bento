// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchCalendarStrings {
    let title = "Calendar"
    let description = "Browse the month and your upcoming appointments in the Dynamic Island."
    let permission = "Read your calendars to show upcoming appointments. Events stay on this Mac."
    let allow = "Allow Calendar Access"
    let denied = "Allow calendar access in System Settings to see your appointments."
    let settings = "Open System Settings"
    let empty = "No upcoming appointments"
    let next = "Up next"
    let ongoing = "Happening now"
    let allDay = "All day"
    let untitled = "Untitled event"
    let openCalendar = "Open Calendar"
    let week = "Next 7 days"
    let today = "Today"
    let requestFailed = "Could not request calendar access. Please try again."
    let previousMonth = "Previous month"
    let nextMonth = "Next month"
    let previousWeek = "Previous week"
    let nextWeek = "Next week"
    /// The month grid, offered from the week strip of a short island.
    let month = "Month"
    let emptyDay = "No appointments on this day"
    let hasEvents = "Has appointments"
    let countdown = "Event countdown"
    let countdownHint = "Show every timed event in the closed island before it starts. To count down to only some, turn this off and right-click them on the island’s Calendar page. Titles may appear in screen captures."
    /// How long before a start the countdown appears, chosen events included.
    let countdownLead = "Time before event"
    /// An event's menu in the island, to count down to that event alone.
    let addCountdown = "Add Countdown"
    let removeCountdown = "Remove Countdown"
    /// Counts the event under way down to its end.
    let timeLeft = "Time left in current event"
    let timeLeftHint = "Show a timed event in progress in the closed island during the hour before it ends. Its title may appear in screen captures."
    /// Numbers each week of the month grid, as Calendar can.
    let weekNumbers = "Week numbers"
    /// Read out for each of those numbers, which the grid shows bare.
    let weekNumber = "Week %d"
    /// Heads the per-calendar checkboxes in Settings.
    let calendars = "Calendars shown"
}

extension FeatureStrings {
    static func notchCalendar(_ language: AppLanguage) -> NotchCalendarStrings { NotchCalendarStrings() }
}
