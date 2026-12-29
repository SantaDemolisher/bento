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

    // MARK: The service

    private final class Mac {
        var now = EventAlertTests.at("8:00")
        var events: [TodayEvent]? = [EventAlertTests.math, EventAlertTests.art]
        var available = true, away = false, watched = false
        var reads = 0
        var screen: [String] = []
        var notices: [String] = []
        var opened: [URL] = []
        /// Holds answers back while set, as a slow database would.
        var holds = false
        var held: [() -> Void] = []
        let defaults: UserDefaults
        private(set) lazy var service = EventAlertService(outside: .init(
            defaults: defaults, now: { self.now }, isAvailable: { self.available },
            read: { _, answer in
                self.reads += 1
                let events = self.events
                if self.holds { self.held.append { answer(events) } } else { answer(events) }
            },
            isAway: { self.away }, isWatched: { self.watched },
            present: { self.screen = $0.map(\.title) },
            notify: { self.notices.append("\($0): \($1)") }, open: { self.opened.append($0) }))

        init(_ name: String, on: Bool = true) {
            let domain = "com.sachinmitra.bento.tests.event-alerts." + name
            defaults = UserDefaults(suiteName: domain)!
            defaults.removePersistentDomain(forName: domain)
            defaults.set(on, forKey: DefaultsKey.eventAlertsEnabled)
            defaults.set(1, forKey: DefaultsKey.eventAlertsLead)
            defaults.set(["School"], forKey: DefaultsKey.eventAlertsCalendars)
            service.syncWithPreferences()
        }

        func at(_ clock: String) { now = EventAlertTests.at(clock); service.update() }
        func change(_ events: [TodayEvent]?) {
            self.events = events
            NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        }
        func turn(_ on: Bool) { defaults.set(on, forKey: DefaultsKey.eventAlertsEnabled); service.syncWithPreferences() }
        var waitsUntil: String? { service.timer.flatMap { $0.isValid ? EventAlertTests.clock($0.fireDate) : nil } }
        func end() { turn(false) }
    }

    private static func service(_ suite: TestSuite) {
        let off = Mac("off", on: false)
        suite.expect(off.reads == 0 && off.service.timer == nil && off.service.observers.isEmpty,
                     "off reads nothing, waits for nothing and watches nothing")
        off.service.showPreview()
        suite.expect(off.screen == ["Physics"] && off.waitsUntil == "8:02", "a preview works while alerts are off, and ends by itself")
        off.at("8:02")
        suite.expect(off.screen.isEmpty && off.service.timer == nil && off.reads == 0, "and leaves nothing running")

        let mac = Mac("day")
        let first = mac.service.timer
        suite.expect(mac.reads == 1 && mac.waitsUntil == "8:59" && mac.screen.isEmpty, "on, it reads once and waits for the first alert")
        mac.service.update()
        suite.expect(first?.isValid == false && mac.service.timer?.isValid == true, "a new wait replaces the old one")
        mac.at("8:59")
        suite.expect(mac.screen == ["Math"] && mac.waitsUntil == "9:44", "it shows a minute early and waits for the next one")
        mac.service.snooze()
        suite.expect(mac.screen.isEmpty && mac.waitsUntil == "9:00", "Snooze hides it for one minute")
        mac.at("9:00")
        suite.expect(mac.screen == ["Math"], "and it comes back")
        mac.service.dismiss()
        mac.service.update()
        suite.expect(mac.screen.isEmpty && mac.waitsUntil == "9:44", "Dismiss is for good")
        mac.change([event("Math", "9:30", "9:45"), art])
        mac.at("9:30")
        suite.expect(mac.screen == ["Math"], "unless the event moves")
        mac.at("9:44")
        suite.expect(mac.screen == ["Math", "Art"], "the next class joins a card still up")
        mac.at("9:45")
        suite.expect(mac.screen == ["Art"], "and outlives the first one")
        mac.change([])
        suite.expect(mac.screen.isEmpty, "a deleted event takes its alert away")
        suite.expect(mac.waitsUntil == "15:45", "with nothing left it only looks again six hours after the last read")
        mac.at("15:45")
        suite.expect(mac.reads == 4, "and then it does")
        mac.end()
        let reads = mac.reads
        mac.change([math])
        suite.expect(mac.service.timer == nil && mac.service.observers.isEmpty && mac.reads == reads, "turned off, it stops watching")

        let gone = Mac("uninstalled")
        gone.at("8:59")
        gone.available = false
        gone.service.syncWithPreferences()
        suite.expect(gone.screen.isEmpty && gone.service.timer == nil && gone.service.observers.isEmpty,
                     "removing the clock and calendar feature ends it too, card included")

        let slow = Mac("slow")
        slow.holds = true
        slow.change([])
        slow.change([art])
        slow.held.reversed().forEach { $0() }
        suite.expect(slow.waitsUntil == "9:44", "an older answer that comes late is ignored")
        slow.change([math])
        slow.turn(false)
        slow.held.last?()
        suite.expect(slow.service.timer == nil, "and one that comes after turning off starts nothing")

        let denied = Mac("denied")
        denied.change(nil)
        denied.at("8:59")
        suite.expect(denied.screen.isEmpty && denied.service.timer == nil, "without calendar access nothing shows and nothing waits")
        denied.change([math])
        suite.expect(denied.screen == ["Math"], "and it picks up once access is there")
        denied.end()

        let locked = Mac("locked")
        locked.away = true
        locked.at("8:59")
        suite.expect(locked.screen.isEmpty, "nothing covers a lock screen")
        locked.away = false
        locked.at("9:05")
        suite.expect(locked.screen == ["Math"], "unlocking shows the class under way")
        locked.end()

        let watched = Mac("watched")
        watched.watched = true
        watched.at("8:59")
        suite.expect(watched.screen.isEmpty && watched.notices == ["Math: Starts in 1:00"], "mirrored or recording, a small notice comes instead")
        watched.watched = false
        watched.at("9:00")
        suite.expect(watched.screen.isEmpty && watched.notices.count == 1, "once")
        watched.end()

        let muted = Mac("muted")
        muted.at("8:59")
        muted.service.setMuted(true)
        suite.expect(muted.screen.isEmpty && muted.service.mutedUntil == at("9:59"), "Mute hides the card for an hour")
        muted.at("9:44")
        suite.expect(muted.screen.isEmpty && muted.waitsUntil == "9:59", "and keeps the next one away")
        muted.at("9:50")
        muted.service.setMuted(false)
        suite.expect(muted.screen.isEmpty && muted.service.mutedUntil == nil, "unmuting stays quiet about what started meanwhile")
        muted.end()

        let picking = Mac("picking")
        picking.defaults.set([String](), forKey: DefaultsKey.eventAlertsCalendars)
        picking.service.syncWithPreferences()
        picking.at("9:10")
        picking.defaults.set(["School"], forKey: DefaultsKey.eventAlertsCalendars)
        picking.service.syncWithPreferences()
        suite.expect(picking.screen.isEmpty && picking.waitsUntil == "9:44", "choosing a calendar doesn't fill the screen mid-class")
        picking.end()

        let clockBack = Mac("clock")
        clockBack.now = at("7:00")
        clockBack.events = [event("Early", "7:30", "8:00")]
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        suite.expect(clockBack.waitsUntil == "7:29", "a clock set back brings its events back")
        clockBack.at("7:30")
        suite.expect(clockBack.screen == ["Early"], "also after they start")
        clockBack.end()

        let calls = Mac("calls")
        calls.change([event("One", "9:00", "9:45", link: true), math])
        calls.at("8:59")
        calls.service.join(calls.service.showing[1])
        suite.expect(calls.opened == [URL(string: "https://zoom.us/j/1")!] && calls.screen.isEmpty, "Join opens the call and clears the card")
        calls.service.showPreview()
        calls.service.join(calls.service.showing[0])
        suite.expect(calls.opened.count == 1 && calls.screen.isEmpty, "Join in a preview opens nothing")
        calls.end()

        let marks = Mac("marks")
        let lunch = event("Lunch", "12:00", "12:30", in: "Other")
        let holiday = event("Holiday", "0:00", "24:00", in: "Other", allDay: true)
        suite.expect(marks.service.mark(of: lunch, now: marks.now) == false && marks.service.mark(of: math, now: marks.now) == nil
                     && marks.service.mark(of: holiday, now: marks.now) == nil && marks.service.mark(of: lunch, now: at("12:01")) == nil,
                     "Today offers only events to come that don't count already")
        marks.service.setMarked(true, lunch)
        suite.expect(marks.service.willAlert(lunch) && marks.service.mark(of: lunch, now: marks.now) == true, "a marked event counts")
        marks.service.setMarked(false, lunch)
        suite.expect(!marks.service.willAlert(lunch), "until it is unmarked")
        marks.end()
    }

    // MARK: Displays, keys and words

    private static func displays(_ suite: TestSuite) {
        let left = NSRect(x: 0, y: 0, width: 2560, height: 1440), right = NSRect(x: 2560, y: 0, width: 1920, height: 1080)
        func match(_ panels: [NSRect], _ screens: [NSRect]) -> ([NSRect], [NSRect]) { EventAlertPresenter.match(panels, to: screens) }
        suite.expect(match([], [left, right]) == ([], [left, right]), "every display gets a card")
        suite.expect(match([left, right], [left]) == ([left], []), "one unplugged loses only its own")
        suite.expect(match([left], [left, right]) == ([left], [right]), "one plugged in gets one")
        suite.expect(match([left, right], []) == ([], []) && match([], [left]) == ([], [left]), "a moment without displays is survived")

        let wait = EventAlertPresenter.keyWait
        suite.expect(wait(0, 100) == 1 && wait(1, 100) == 0, "the card takes the keyboard after its first second")
        suite.expect(abs(wait(20, 0.2) - 0.8) < 0.001, "but never from someone typing")
        suite.expect(EventAlertPanel.key(for: 53) == .cancel && EventAlertPanel.key(for: 36) == .confirm
                     && EventAlertPanel.key(for: 76) == .confirm && EventAlertPanel.key(for: 0) == nil, "Esc and both Returns answer")
        let call = event("Call", "9:00", "9:45", link: true), other = event("Other", "9:00", "9:45", link: true)
        suite.expect(EventAlertService.usualJoin([math, call]) == call && EventAlertService.usualJoin([math]) == nil
                     && EventAlertService.usualJoin([call, other]) == nil, "Return joins only when there is one call to join")
    }

    private static func words(_ suite: TestSuite) {
        let essay = event("Essay", "9:00", "9:00")
        for (event, time, label, value) in [
            (math, "8:50", "Starts in", "10:00"), (math, "8:59:18", "Starts in", "0:42"), (math, "9:00", "Starts", "Now"),
            (math, "9:00:59", "Starts", "Now"), (math, "9:03", "Started", "3 min ago"), (math, "10:05", "Started", "1 hr 5 min ago"),
            (essay, "8:59:18", "Due in", "0:42"), (essay, "9:00", "Due", "Now"), (essay, "9:02", "Was due", "2 min ago"),
        ] {
            let got = event.countdown(at: at(time))
            suite.expect(got == (label, value), "\(event.title) at \(time): “\(label) \(value)”, got “\(got.label) \(got.value)”")
        }
    }

    private static func connections(_ suite: TestSuite) {
        suite.expect(Defaults.registeredDefaults[DefaultsKey.eventAlertsEnabled] as? Bool == false, "off until someone turns it on")
        let exported = SettingsBackupSupport.exportKeys()
        suite.expect(exported.contains(DefaultsKey.eventAlertsCalendars) && !exported.contains(DefaultsKey.eventAlertsMarked)
                     && !exported.contains(DefaultsKey.eventAlertsMutedUntil), "backups hold the settings, not single events or a mute")
        func titles(_ mac: Mac) -> [String] { EventAlertCommands.entries(area: "", service: mac.service).map(\.title) }
        let mac = Mac("commands", on: false)
        suite.expect(titles(mac) == ["Preview Full-Screen Alert"], "off, the launcher only previews")
        mac.turn(true)
        suite.expect(titles(mac) == ["Preview Full-Screen Alert", "Mute Alerts for 1 Hour"], "on, it also mutes")
        mac.end()
    }
}
