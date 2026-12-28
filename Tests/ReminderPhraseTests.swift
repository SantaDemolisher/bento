// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// How people say when. Each phrase is read on Monday 28 December 2026 at 15:20, 8:30 and 23:30.
enum ReminderPhraseTests {
    /// Phrase, title, then what each of the three times gives; one answer stands for all three.
    /// "Tue 29" is a day without a time and "-" is no date.
    private static let table: [(typed: String, title: String, afternoon: String, morning: String, night: String)] = [
        ("call mom tonight", "call mom", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 00:00"),
        ("call mom tonight at 8", "call mom", "Mon 28 20:00", "", ""),
        ("call mom tonight at 9", "call mom", "Mon 28 21:00", "", ""),
        ("call mom tonight at 10:30", "call mom", "Mon 28 22:30", "", ""),
        ("call mom at 7:30 tonight", "call mom", "Mon 28 19:30", "", ""),
        ("call mom tonight at midnight", "call mom", "Tue 29 00:00", "", ""),
        ("call mom tonight at 12", "call mom", "Tue 29 00:00", "", ""),
        ("call mom tonight at 1", "call mom", "Tue 29 01:00", "", ""),
        ("call mom tonight at 1am", "call mom", "Tue 29 01:00", "", ""),
        ("call mom tonight 8-10", "call mom", "Mon 28 20:00", "", ""),
        ("call mom tonight at 7pm", "call mom", "Mon 28 19:00", "", ""),
        ("call mom today at 9", "call mom", "Mon 28 21:00", "Mon 28 09:00", "Mon 28 21:00"),
        ("call mom today at 9am", "call mom", "Mon 28 09:00", "", ""),
        ("call mom today at 5:30", "call mom", "Mon 28 17:30", "", ""),
        ("call mom today at noon", "call mom", "Mon 28 12:00", "", ""),
        ("call mom today at midnight", "call mom", "Tue 29 00:00", "", ""),
        ("call mom tomorrow morning at 8", "call mom", "Tue 29 08:00", "", ""),
        ("call mom tomorrow morning at 8am", "call mom", "Tue 29 08:00", "", ""),
        ("call mom tomorrow morning at 6", "call mom", "Tue 29 06:00", "", ""),
        ("call mom tomorrow evening at 7pm", "call mom", "Tue 29 19:00", "", ""),
        ("call mom tomorrow evening", "call mom", "Tue 29 18:00", "", ""),
        ("call mom friday morning at 10", "call mom", "Fri 01 10:00", "", ""),
        ("call mom friday evening 7-9", "call mom", "Fri 01 19:00", "", ""),
        ("call mom this afternoon at 4", "call mom", "Mon 28 16:00", "", ""),
        ("call mom this afternoon at 2", "call mom", "Mon 28 14:00", "", ""),
        ("call mom this afternoon", "call mom", "Mon 28 16:00", "Mon 28 14:00", "Mon 28 14:00"),
        ("call mom this evening", "call mom", "Mon 28 18:00", "Mon 28 18:00", "Tue 29 00:00"),
        ("call mom this evening at 8", "call mom", "Mon 28 20:00", "", ""),
        ("call mom this morning", "call mom", "Mon 28 09:00", "", ""),
        ("call mom at 8 in the morning", "call mom", "Tue 29 08:00", "", ""),
        ("call mom in the morning", "call mom", "Tue 29 09:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("in the morning to call mom", "call mom", "Tue 29 09:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("call mom tomorrow night", "call mom", "Tue 29 20:00", "", ""),
        ("call mom tomorrow night at 8", "call mom", "Tue 29 20:00", "", ""),
        ("call mom friday night at midnight", "call mom", "Sat 02 00:00", "", ""),
        ("call mom at 8 at night", "call mom", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 20:00"),
        ("call mom at 5", "call mom", "Mon 28 17:00", "Mon 28 17:00", "Tue 29 05:00"),
        ("call mom at 5:30", "call mom", "Mon 28 17:30", "Mon 28 17:30", "Tue 29 05:30"),
        ("call mom at 3:15", "call mom", "Tue 29 15:15", "Mon 28 15:15", "Tue 29 15:15"),
        ("wake up at 6:30", "wake up", "Mon 28 18:30", "Mon 28 18:30", "Tue 29 06:30"),
        ("call mom at 9", "call mom", "Mon 28 21:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("call mom at 9:15", "call mom", "Mon 28 21:15", "Mon 28 09:15", "Tue 29 09:15"),
        ("call mom at 05:30", "call mom", "Tue 29 05:30", "", ""),
        ("call mom at 17:30", "call mom", "Mon 28 17:30", "Mon 28 17:30", "Tue 29 17:30"),
        ("call mom at 12", "call mom", "Tue 29 12:00", "Mon 28 12:00", "Tue 29 12:00"),
        ("call mom at noon", "call mom", "Tue 29 12:00", "Mon 28 12:00", "Tue 29 12:00"),
        ("call mom at 12 noon", "call mom", "Tue 29 12:00", "Mon 28 12:00", "Tue 29 12:00"),
        ("call mom at midnight", "call mom", "Tue 29 00:00", "", ""),
        ("call mom at 3", "call mom", "Tue 29 15:00", "Mon 28 15:00", "Tue 29 15:00"),
        ("call mom at 8 o'clock", "call mom", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 08:00"),
        ("call mom tomorrow at 6:30", "call mom", "Tue 29 06:30", "", ""),
        ("call mom tomorrow at 5", "call mom", "Tue 29 17:00", "", ""),
        ("call mom at 5 p.m.", "call mom", "Mon 28 17:00", "Mon 28 17:00", "Tue 29 17:00"),
        ("call mom 9 a.m. tomorrow", "call mom", "Tue 29 09:00", "", ""),
        ("call mom in an hour", "call mom", "Mon 28 16:20", "Mon 28 09:30", "Tue 29 00:30"),
        ("call mom in an hour and a half", "call mom", "Mon 28 16:50", "Mon 28 10:00", "Tue 29 01:00"),
        ("call mom in two hours", "call mom", "Mon 28 17:20", "Mon 28 10:30", "Tue 29 01:30"),
        ("call mom in ten minutes", "call mom", "Mon 28 15:30", "Mon 28 08:40", "Mon 28 23:40"),
        ("in ten minutes to call mom", "call mom", "Mon 28 15:30", "Mon 28 08:40", "Mon 28 23:40"),
        ("call mom in 1h30m", "call mom", "Mon 28 16:50", "Mon 28 10:00", "Tue 29 01:00"),
        ("call mom in 2 and a half hours", "call mom", "Mon 28 17:50", "Mon 28 11:00", "Tue 29 02:00"),
        ("call mom in half hour", "call mom", "Mon 28 15:50", "Mon 28 09:00", "Tue 29 00:00"),
        ("call mom in half an hour", "call mom", "Mon 28 15:50", "Mon 28 09:00", "Tue 29 00:00"),
        ("call mom in 1 hour and 5 min", "call mom", "Mon 28 16:25", "Mon 28 09:35", "Tue 29 00:35"),
        ("call mom in 5 min 30 sec", "call mom", "Mon 28 15:25", "Mon 28 08:35", "Mon 28 23:35"),
        ("call mom in 30 seconds", "call mom", "Mon 28 15:20", "Mon 28 08:30", "Mon 28 23:30"),
        ("call mom two hours from now", "call mom", "Mon 28 17:20", "Mon 28 10:30", "Tue 29 01:30"),
        ("call mom in a week", "call mom", "Mon 04", "", ""),
        ("call mom in two weeks", "call mom", "Mon 11", "", ""),
        ("call mom in 3 days at 4", "call mom", "Thu 31 16:00", "", ""),
        ("call mom in a month", "call mom", "Thu 28", "", ""),
        ("call mom day after tomorrow", "call mom", "Wed 30", "", ""),
        ("call mom the day after tomorrow at 5pm", "call mom", "Wed 30 17:00", "", ""),
        ("call mom this friday", "call mom", "Fri 01", "", ""),
        ("submit the form this friday at 5pm", "submit the form", "Fri 01 17:00", "", ""),
        ("submit the form by friday", "submit the form", "Fri 01", "", ""),
        ("call mom next monday at 9", "call mom", "Mon 04 09:00", "", ""),
        ("call mom monday", "call mom", "Mon 28", "", ""),
        ("call mom monday at 9am", "call mom", "Mon 04 09:00", "Mon 28 09:00", "Mon 04 09:00"),
        ("call mom monday at 5pm", "call mom", "Mon 28 17:00", "Mon 28 17:00", "Mon 04 17:00"),
        ("take the trash out every monday", "take the trash out every monday", "Mon 28", "", ""),
        ("take the trash out every monday at 7pm", "take the trash out every monday", "Mon 28 19:00", "Mon 28 19:00", "Mon 04 19:00"),
        ("take pills every morning", "take pills every morning", "Tue 29 09:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("take pills every morning at 8", "take pills every morning", "Tue 29 08:00", "", ""),
        ("take pills every night at 9", "take pills every night", "Mon 28 21:00", "Mon 28 21:00", "Tue 29 21:00"),
        ("take pills every day at 9", "take pills every day", "Mon 28 21:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("take evening meds at 8", "take evening meds", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 20:00"),
        ("buy evening dress at 5pm", "buy evening dress", "Mon 28 17:00", "Mon 28 17:00", "Tue 29 17:00"),
        ("buy evening dress", "buy dress", "Mon 28 18:00", "Mon 28 18:00", "Tue 29 18:00"),
        ("watch the tonight show", "watch the tonight show", "-", "", ""),
        ("read morning brew", "read brew", "Tue 29 09:00", "Mon 28 09:00", "Tue 29 09:00"),
        ("read chapters 3-5", "read chapters 3-5", "-", "", ""),
        ("do problems 1-9 tue", "do problems 1-9", "Tue 29", "", ""),
        ("pages 10 to 20 friday", "pages 10 to 20", "Fri 01", "", ""),
        ("ch 4-6 homework wed", "ch 4-6 homework", "Wed 30", "", ""),
        ("gym 5-6 fri", "gym 5-6", "Fri 01", "", ""),
        ("gym from 5-6 fri", "gym", "Fri 01 17:00", "", ""),
        ("gym at 5-6pm fri", "gym", "Fri 01 17:00", "", ""),
        ("gym 5pm-6pm", "gym", "Mon 28 17:00", "Mon 28 17:00", "Tue 29 17:00"),
        ("take 1 a day", "take 1 a day", "-", "", ""),
        ("buy 1/2 gallon of milk", "buy 1/2 gallon of milk", "-", "", ""),
        ("pay 3/4 of the bill", "pay 3/4 of the bill", "-", "", ""),
        ("pay rent 1/2", "pay rent", "Sat 02", "", ""),
        ("study for the SAT", "study for the SAT", "-", "", ""),
        ("study for the sat", "study for the sat", "-", "", ""),
        ("sign up for SAT", "sign up for SAT", "-", "", ""),
        ("SAT prep on sunday", "SAT prep", "Sun 03", "", ""),
        ("study for the SAT on saturday at 9am", "study for the SAT", "Sat 02 09:00", "", ""),
        ("register for sat test", "register for sat test", "-", "", ""),
        ("call mom SAT at 5pm", "call mom", "Sat 02 17:00", "", ""),
        ("call mom sat about the trip", "call mom about the trip", "Sat 02", "", ""),
        ("print friday's quiz", "print friday's quiz", "-", "", ""),
        ("review tomorrow's slides tonight", "review tomorrow's slides", "Mon 28 20:00", "Mon 28 20:00", "Tue 29 00:00"),
        ("movie night friday", "movie night", "Fri 01", "", ""),
        ("renew passport 12/5", "renew passport", "Sun 05", "", ""),
        ("flight 2027-01-04 07:15", "flight", "Mon 04 07:15", "", ""),
        ("flight 2026-12-20 07:15", "flight", "Sun 20 07:15", "", ""),
        ("dinner dec 31 7:30pm", "dinner", "Thu 31 19:30", "", ""),
        ("email sam@example.com tomorrow at noon", "email sam@example.com", "Tue 29 12:00", "", ""),
    ]

    /// Calendar events, which end too. The second half read this way before reminders came.
    private static let events: [(typed: String, title: String, when: String)] = [
        ("Dinner tonight at 8", "Dinner", "Mon 28 20:00 to Mon 28 21:00"),
        ("Party tonight 10-1am", "Party", "Mon 28 22:00 to Tue 29 01:00"),
        ("Dinner tomorrow evening at 7pm", "Dinner", "Tue 29 19:00 to Tue 29 20:00"),
        ("Drinks friday evening 7-9", "Drinks", "Fri 01 19:00 to Fri 01 21:00"),
        ("Coffee this afternoon at 4", "Coffee", "Mon 28 16:00 to Mon 28 17:00"),
        ("Lunch day after tomorrow at noon", "Lunch", "Wed 30 12:00 to Wed 30 13:00"),
        ("Call at 5 p.m.", "Call", "Mon 28 17:00 to Mon 28 18:00"),
        ("Standup every monday 9am", "Standup every monday", "Mon 04 09:00 to Mon 04 10:00"),
        ("Dinner tonight", "Dinner", "Mon 28 20:00 to Mon 28 21:00"),
        ("Dinner tonight 7-9pm", "Dinner", "Mon 28 19:00 to Mon 28 21:00"),
        ("Class 3-5 tue", "Class", "Tue 29 03:00 to Tue 29 05:00"),
        ("Call at 5:30", "Call", "Tue 29 05:30 to Tue 29 06:30"),
        ("Call at 5", "Call", "Mon 28 17:00 to Mon 28 18:00"),
        ("Call at 9", "Call", "Tue 29 09:00 to Tue 29 10:00"),
        ("Gym monday 6pm", "Gym", "Mon 04 18:00 to Mon 04 19:00"),
        ("Class dec 30 10-11am", "Class", "Wed 30 10:00 to Wed 30 11:00"),
        ("Morning run", "run", "Tue 29 09:00 to Tue 29 10:00"),
        ("Party sat 10pm-1am", "Party", "Sat 02 22:00 to Sun 03 01:00"),
    ]

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    static func at(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: hour, minute: minute))!
    }

    private static func text(_ date: Date?, _ pattern: String = "EEE dd HH:mm") -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone
        format.dateFormat = pattern
        return date.map(format.string) ?? "-"
    }

    static func read(_ typed: String, _ now: Date, twelveHour: Bool = true) -> ReminderDraft? {
        ReminderSupport.draft(typed, now: now, calendar: calendar, twelveHour: twelveHour, lists: [])
    }

    static func run(_ suite: TestSuite) {
        for row in table {
            let same = row.morning.isEmpty
            for (now, wanted) in [(at(15, 20), row.afternoon), (at(8, 30), same ? row.afternoon : row.morning),
                                  (at(23, 30), same ? row.afternoon : row.night)] {
                let draft = read(row.typed, now)
                let got = text(draft?.due, draft?.hasTime == false ? "EEE dd" : "EEE dd HH:mm")
                suite.expect(draft?.title == row.title && got == wanted,
                             "“\(row.typed)” at \(text(now, "HH:mm")): \(draft?.title ?? "nothing"), \(got), not \(row.title), \(wanted)")
            }
        }
        for row in events {
            let event = QuickEventParser.parse(row.typed, now: at(15, 20), calendar: calendar)
            let got = text(event?.start) + " to " + text(event?.end)
            suite.expect(event?.title == row.title && got == row.when,
                         "event “\(row.typed)”: \(event?.title ?? "nothing"), \(got), not \(row.title), \(row.when)")
        }
        suite.expect(QuickEventParser.parse("Party tonight 10-1am", now: at(23, 30), calendar: calendar)?.start == at(22, 0),
                     "a party that began tonight stays tonight")
        suite.expect(text(read("call mom at 5:30", at(15, 20), twelveHour: false)?.due) == "Tue 29 05:30"
                        && text(read("call mom at 9", at(15, 20), twelveHour: false)?.due) == "Tue 29 09:00",
                     "on a 24-hour clock 5:30 and 9 are the morning")
        rows(suite)
    }

    private static func rows(_ suite: TestSuite) {
        func row(_ typed: String, _ now: Date = at(15, 20)) -> CommandBarEntry? {
            ReminderCommands.addEntry(for: typed, access: .granted, lists: [], usual: nil, now: now, calendar: calendar)
        }
        let passed = ReminderStrings.current.passed
        for (typed, now) in [("remind me to call mom today at 9am", at(15, 20)), ("remind me to call mom this morning", at(15, 20)),
                             ("remind me to call mom tonight at 8", at(23, 30)), ("remind me to call mom 2026-12-20", at(15, 20))] {
            suite.expect(row(typed, now)?.subtitle.contains(passed) == true, "“\(typed)” is over, and the row says so")
        }
        for typed in ["remind me to call mom today", "remind me to call mom tonight at 8", "todo call mom"] {
            suite.expect(row(typed)?.subtitle.contains(passed) == false, "“\(typed)” is still ahead")
        }
        // Each starts a timer without Reminders; with it, the reminder has to ring at the same moment.
        for (typed, seconds) in [("remind me to check back in two hours", 7200), ("remind me to go in twenty minutes", 1200),
                                 ("remind me to move in 30 seconds", 30), ("remind me to get up in 5 min 30 sec", 330),
                                 ("remind me to check back in an hour and a half", 5400)] {
            suite.expect(LauncherTimerQuery.seconds(in: typed) == seconds
                            && read(typed, at(15, 20))?.due == at(15, 20).addingTimeInterval(Double(seconds)) && row(typed) != nil,
                         "“\(typed)” rings when its timer would")
        }
        suite.expect(LauncherTimerQuery.seconds(in: "remind me to go for 20 minutes") == 1200 && row("remind me to go for 20 minutes") == nil,
                     "a length the reminder can't place stays a timer")

        let once = ReminderItem(id: "a", title: "a", due: at(9, 0)), daily = ReminderItem(id: "b", title: "b", due: at(9, 0), repeats: true)
        suite.expect(ReminderCommands.actions(for: once).map(\.id) == ["tick", "hour", "tomorrow", "openApp"]
                        && ReminderCommands.actions(for: daily).map(\.id) == ["tick", "openApp"] && once.canMove && !daily.canMove,
                     "a repeating reminder can't be moved, which would move every later one")
    }
}
