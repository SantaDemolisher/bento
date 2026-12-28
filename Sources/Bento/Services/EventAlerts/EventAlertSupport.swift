// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Which events fill the screen, and how early.
struct EventAlertRules: Equatable {
    static let leadChoices = [0, 1, 2, 5, 10]

    var lead: TimeInterval = 60
    /// Calendars whose every timed event counts, such as a class timetable.
    var calendars: Set<String> = []
    /// Calendars turned off for the island. They win over everything else.
    var excluded: Set<String> = []
    /// Single events picked in Today, by `TodayEvent.alertKey`.
    var marked: Set<String> = []

    func covers(_ event: TodayEvent) -> Bool {
        !event.allDay && !excluded.contains(event.calendarID)
            && (event.meeting != nil || calendars.contains(event.calendarID) || marked.contains(event.alertKey))
    }
}

extension EventAlertRules {
    init(_ defaults: UserDefaults) {
        let minutes = defaults.integer(forKey: DefaultsKey.eventAlertsLead)
        lead = Double((Self.leadChoices.contains(minutes) ? minutes : 1) * 60)
        calendars = Set(defaults.stringArray(forKey: DefaultsKey.eventAlertsCalendars) ?? [])
        excluded = NotchCalendarSupport.excludedCalendars(in: defaults)
        marked = Set(Self.marks(in: defaults).keys)
    }

    /// Each marked event with the end it had then.
    static func marks(in defaults: UserDefaults) -> [String: Date] {
        (defaults.dictionary(forKey: DefaultsKey.eventAlertsMarked) ?? [:]).compactMapValues { $0 as? Date }
    }

    static func setMarked(_ marked: Bool, _ event: TodayEvent, now: Date = Date(), in defaults: UserDefaults) {
        // A marked event may be moved, so its mark outlives the old time by a month.
        var marks = marks(in: defaults).filter { $0.value > now.addingTimeInterval(-30 * 86400) }
        marks[event.alertKey] = marked ? event.end : nil
        defaults.set(marks, forKey: DefaultsKey.eventAlertsMarked)
    }
}

/// What the person has done so far.
struct EventAlertState {
    static let muteLength: TimeInterval = 3600
    static let snoozeLength: TimeInterval = 60

    /// Events already under way when alerts were turned on stay quiet.
    var since: Date
    /// So do those that start while muted. Kept after it passes, for that reason.
    var mutedUntil = Date.distantPast
    var closed: Set<String> = []
    var snoozed: [String: Date] = [:]

    /// A mute can't be longer than its length; then the clock was set back.
    func isMuted(at now: Date) -> Bool {
        mutedUntil > now && mutedUntil <= now.addingTimeInterval(Self.muteLength)
    }

    func snooze(of event: TodayEvent, at now: Date) -> Date? {
        snoozed[event.id].flatMap { $0 > now && $0 <= now.addingTimeInterval(Self.snoozeLength) ? $0 : nil }
    }
}

/// What to show now, and when to look again.
struct EventAlertPlan {
    let due: [TodayEvent]
    let next: Date?

    init(events: [TodayEvent], rules: EventAlertRules, state: EventAlertState, now: Date) {
        let muted = state.isMuted(at: now)
        var due: [TodayEvent] = []
        var times: [Date] = muted ? [state.mutedUntil] : []
        for event in events where rules.covers(event) && !state.closed.contains(event.id) {
            let slept = state.mutedUntil > now && !muted ? .distantPast : state.mutedUntil
            guard event.start >= state.since, event.start >= slept, event.alertEnd > now else { continue }
            let first = event.start.addingTimeInterval(-rules.lead)
            let snooze = state.snooze(of: event, at: now)
            times += [first, event.alertEnd] + (snooze.map { [$0] } ?? [])
            if first <= now, snooze == nil, !muted { due.append(event) }
        }
        self.due = due.sorted { ($0.start, $0.title, $0.id) < ($1.start, $1.title, $1.id) }
        next = times.filter { $0 > now }.min()
    }
}

extension TodayEvent {
    /// A deadline is often an event without length. It stays up for five minutes.
    var isDeadline: Bool { end <= start }
    var alertEnd: Date { isDeadline ? start.addingTimeInterval(5 * 60) : end }

    /// "Starts in" and "0:42" before the start, "Started" and "3 min ago" after it.
    func countdown(at now: Date) -> (label: String, value: String) {
        let left = Int(start.timeIntervalSince(now).rounded(.up))
        if left > 0 {
            return (isDeadline ? "Due in" : "Starts in", String(format: "%d:%02d", left / 60, left % 60))
        }
        let minutes = -left / 60
        guard minutes > 0 else { return (isDeadline ? "Due" : "Starts", "Now") }
        let ago = minutes < 60 ? "\(minutes) min ago" : "\(minutes / 60) hr \(minutes % 60) min ago"
        return (isDeadline ? "Was due" : "Started", ago)
    }
}

/// English only, like every feature Bento adds.
struct EventAlertStrings {
    let title = "Full-screen alerts"
    let toggle = "Fill the screen before an event starts"
    let toggleHelp = "A countdown on every display, with Join, Snooze and Dismiss. Events with a call link always count."
    let lead = "Show it"
    let calendars = "All timed events in"
    let calendarsHelp = "For a class timetable, check its calendar. For a single event, right-click it in Today."
    let hiddenCalendars = "Calendars turned off in the Dynamic Island’s settings never alert."
    let quiet = "All-day, canceled and declined events never alert. While displays are mirrored or Bento records the screen, you get a small notice instead. Bento can’t tell when another app shares your screen, so before you present, run “Mute Alerts for 1 Hour” in the launcher."
    let preview = "Preview"
    let needsAccess = "Alerts need your calendar."
    let deniedHelp = "Calendar access is off for Bento."
    let allow = "Allow Calendar Access"
    let openPrivacy = "Open Privacy Settings"
    let unmute = "Unmute"
    let mark = "Alert Me Full Screen"
    let unmark = "Don’t Alert Me Full Screen"
    let willAlert = "Fills the screen before it starts"
    let previewCommand = "Preview Full-Screen Alert"
    let muteCommand = "Mute Alerts for 1 Hour"
    let unmuteCommand = "Unmute Alerts"
    let mutedNotice = "Alerts muted for 1 hour"
    let unmutedNotice = "Alerts are back on"
    let join = "Join"
    let snooze = "Snooze 1 Minute"
    let dismiss = "Dismiss"
    let sampleTitle = "Physics"
    let samplePlace = "Room 204"

    func leadName(_ minutes: Int) -> String {
        minutes == 0 ? "At the start" : minutes == 1 ? "1 minute before" : "\(minutes) minutes before"
    }

    func mutedUntil(_ date: Date) -> String { "Muted until \(date.formatted(date: .omitted, time: .shortened))" }

    static let current = EventAlertStrings()
}

/// Its launcher rows.
enum EventAlertCommands {
    static func entries(area: String, service: EventAlertService = .shared) -> [CommandBarEntry] {
        let text = EventAlertStrings.current
        func entry(_ id: String, _ title: String, _ icon: String, _ work: @escaping () -> Void) -> CommandBarEntry {
            CommandBarEntry(id: "menubar.alerts.\(id)", title: title, subtitle: area,
                            keywords: "event meeting class calendar full screen alert presenting do not disturb",
                            icon: .symbol(icon),
                            run: { _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work) })
        }
        let preview = entry("preview", text.previewCommand, "rectangle.inset.filled") { service.showPreview() }
        guard service.isOn else { return [preview] }
        let muted = service.mutedUntil.map { $0 > Date() } ?? false
        return [preview, entry("mute", muted ? text.unmuteCommand : text.muteCommand, muted ? "bell" : "bell.slash") {
            service.setMuted(!muted)
            QuickToolHUD.show(icon: muted ? "bell" : "bell.slash", message: muted ? text.unmutedNotice : text.mutedNotice)
        }]
    }
}
