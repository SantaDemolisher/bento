// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Made-up events only: nothing here reads a calendar or puts a window on screen.
enum EventAlertTests {
    private static let zone = TimeZone(identifier: "America/New_York")!
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }()

    /// "9:00" or "8:59:30" on Monday 11 January 2027; hours past 24 fall on Tuesday.
    private static func at(_ clock: String) -> Date {
        let parts = clock.split(separator: ":").map { Int($0)! }
        let day = calendar.date(from: DateComponents(year: 2027, month: 1, day: 11))!
        return day.addingTimeInterval(Double(parts[0] * 3600 + parts[1] * 60 + (parts.count > 2 ? parts[2] : 0)))
    }

    private static func clock(_ date: Date) -> String {
        let seconds = Int(date.timeIntervalSince(at("0:00")).rounded())
        let text = String(format: "%d:%02d", seconds / 3600, seconds / 60 % 60)
        return seconds % 60 == 0 ? text : text + String(format: ":%02d", seconds % 60)
    }

    /// `calendar` "School" is the timetable the person chose; "Other" is not.
    private static func event(_ title: String, _ start: String, _ end: String, in calendar: String = "School",
                              allDay: Bool = false, link: Bool = false) -> TodayEvent {
        event(title, at(start), at(end), in: calendar, allDay: allDay, link: link)
    }

    private static func event(_ title: String, _ start: Date, _ end: Date, in calendar: String = "School",
                              allDay: Bool = false, link: Bool = false) -> TodayEvent {
        TodayEvent(id: "\(title)@\(start.timeIntervalSinceReferenceDate)", title: title, start: start, end: end,
                   allDay: allDay, location: "Room 204", calendarTitle: calendar, color: .systemBlue,
                   meeting: link ? .init(service: .zoom, url: URL(string: "https://zoom.us/j/1")!) : nil,
                   calendarItemIdentifier: title, calendarID: calendar, alertKey: title)
    }

    static func run(_ suite: TestSuite) {
        schedules(suite)
        clockChangeDays(suite)
        service(suite)
        displays(suite)
        words(suite)
        connections(suite)
    }

    // MARK: The table

    /// What happens to a Mac that is on, and what its screen should show from when. "–" is nothing.
    private struct Row {
        let name: String
        let events: [TodayEvent]
        var lead = 1
        var on = "8:00"
        var muted: String?
        var slept: (String, String)?
        var excluded: Set<String> = []
        var marked: Set<String> = []
        /// At a time, the calendar changes to these events.
        var edit: (String, [TodayEvent])?
        let expected: String
    }

    // Written before the scheduler, from the brief.
    private static let math = event("Math", "9:00", "9:45")
    private static let art = event("Art", "9:45", "10:30")
    private static let table: [Row] = [
        Row(name: "one class", events: [math], expected: "8:59 Math, 9:45 –"),
        Row(name: "back to back", events: [math, art], expected: "8:59 Math, 9:44 Math+Art, 9:45 Art, 10:30 –"),
        Row(name: "overlapping", events: [event("Math", "9:00", "10:00"), event("Lab", "9:30", "11:00")],
            expected: "8:59 Math, 9:29 Math+Lab, 10:00 Lab, 11:00 –"),
        Row(name: "same start, different ends", events: [math, event("Lab", "9:00", "11:00")],
            expected: "8:59 Lab+Math, 9:45 Lab, 11:00 –"),
        Row(name: "at the start", events: [math], lead: 0, expected: "9:00 Math, 9:45 –"),
        Row(name: "ten minutes early", events: [math, art], lead: 10,
            expected: "8:50 Math, 9:35 Math+Art, 9:45 Art, 10:30 –"),
        Row(name: "all day", events: [event("Holiday", "0:00", "24:00", allDay: true, link: true)],
            marked: ["Holiday"], expected: ""),
        Row(name: "a deadline without length", events: [event("Essay", "23:59", "23:59")],
            expected: "23:58 Essay, 24:04 –"),
        Row(name: "past midnight", events: [event("Call", "24:00", "24:30")], expected: "23:59 Call, 24:30 –"),
        Row(name: "turned on under a minute before", events: [math], on: "8:59:30", expected: "8:59:30 Math, 9:45 –"),
        Row(name: "turned on in the middle", events: [math, art], on: "9:10", expected: "9:44 Art, 10:30 –"),
        Row(name: "asleep through the start", events: [math], slept: ("8:30", "9:10"), expected: "9:10 Math, 9:45 –"),
        Row(name: "asleep through all of it", events: [math], slept: ("8:30", "9:50"), expected: ""),
        Row(name: "asleep into the next class", events: [math, art], slept: ("8:30", "9:44:30"),
            expected: "9:44:30 Math+Art, 9:45 Art, 10:30 –"),
        Row(name: "muted over the start", events: [math, art], muted: "9:30", expected: "9:44 Art, 10:30 –"),
        Row(name: "mute ends just before the start", events: [math], muted: "8:59:30", expected: "8:59:30 Math, 9:45 –"),
        Row(name: "an excluded calendar", events: [event("Math", "9:00", "9:45", link: true)],
            excluded: ["School"], marked: ["Math"], expected: ""),
        Row(name: "a calendar not chosen", events: [event("Lunch", "9:00", "9:45", in: "Other")], expected: ""),
        Row(name: "a call in a calendar not chosen", events: [event("Call", "9:00", "9:45", in: "Other", link: true)],
            expected: "8:59 Call, 9:45 –"),
        Row(name: "marked by hand", events: [event("Lunch", "9:00", "9:45", in: "Other")], marked: ["Lunch"],
            expected: "8:59 Lunch, 9:45 –"),
        // Canceled and declined events leave the list the same way deleted ones do.
        Row(name: "deleted, canceled or declined while waiting", events: [math], edit: ("8:30", []), expected: ""),
        Row(name: "deleted while showing", events: [math, art], edit: ("9:02", [art]),
            expected: "8:59 Math, 9:02 –, 9:44 Art, 10:30 –"),
        Row(name: "moved while waiting", events: [math], edit: ("8:30", [event("Math", "11:00", "11:45")]),
            expected: "10:59 Math, 11:45 –"),
        Row(name: "moved later while showing", events: [math], edit: ("9:02", [event("Math", "11:00", "11:45")]),
            expected: "8:59 Math, 9:02 –, 10:59 Math, 11:45 –"),
        Row(name: "made shorter while showing", events: [math], edit: ("9:02", [event("Math", "9:00", "9:20")]),
            expected: "8:59 Math, 9:20 –"),
        // An event without a time zone starts at the same clock time, three hours later, after flying west.
        Row(name: "time zone change", events: [math, event("Call", "10:00", "10:30", link: true)],
            edit: ("8:30", [event("Math", "12:00", "12:45"), event("Call", "10:00", "10:30", link: true)]),
            expected: "9:59 Call, 10:30 –, 11:59 Math, 12:45 –"),
    ]

    private static func schedules(_ suite: TestSuite) {
        for row in table {
            let rules = EventAlertRules(lead: Double(row.lead * 60), calendars: ["School"],
                                        excluded: row.excluded, marked: row.marked)
            let state = EventAlertState(since: at(row.on), mutedUntil: row.muted.map(at) ?? .distantPast)
            var events = row.events
            var edit = row.edit
            var now = at(row.on)
            var shown = ""
            var steps: [String] = []
            // Like the one timer: look, then wait for the time it asks for.
            for _ in 0..<30 {
                if let change = edit, now >= at(change.0) { events = change.1; edit = nil }
                let plan = EventAlertPlan(events: events, rules: rules, state: state, now: now)
                let titles = plan.due.map(\.title).joined(separator: "+")
                if titles != shown { steps.append("\(clock(now)) \(titles.isEmpty ? "–" : titles)"); shown = titles }
                guard var next = [plan.next, edit.map { at($0.0) }].compactMap({ $0 }).min() else { break }
                suite.expect(next > now, "\(row.name): the timer always waits for a later time")
                if let slept = row.slept, next > at(slept.0), next < at(slept.1) { next = at(slept.1) }
                now = next
            }
            let got = steps.joined(separator: ", ")
            suite.expect(got == row.expected, "\(row.name): expected “\(row.expected)”, got “\(got)”")
        }
    }

    private static func clockChangeDays(_ suite: TestSuite) {
        // 14 March 2027: 1:59 EST is followed by 3:00 EDT. 7 November: 1:00 to 1:59 comes twice.
        for (month, day, hour, elapsed) in [(3, 14, 3, 2), (11, 7, 2, 3)] {
            let midnight = calendar.date(from: DateComponents(year: 2027, month: month, day: day))!
            let start = calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
            let shift = event("Shift", start, start.addingTimeInterval(3600))
            let plan = EventAlertPlan(events: [shift], rules: EventAlertRules(calendars: ["School"]),
                                      state: EventAlertState(since: midnight), now: midnight)
            suite.expect(plan.next == midnight.addingTimeInterval(Double(elapsed * 3600 - 60)),
                         "on the clock change of \(month)/\(day) the alert is one real minute early")
        }
    }
}
