// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import EventKit
import Foundation

/// Made-up reminders only: nothing here asks for access or reads the real ones.
enum ReminderTests {
    private final class Store: ReminderStoring {
        var onChange: (() -> Void)?
        var access = ReminderAccess.granted
        var answer = ReminderAccess.granted
        var asked = 0, fetches = 0
        var open: [ReminderItem] = []
        var added: [ReminderDraft] = []
        var problem: Error?
        /// Holds answers back while set, as a slow database would.
        var holds = false
        var held: [() -> Void] = []

        func requestAccess(_ done: @escaping () -> Void) { asked += 1; access = answer; done() }
        func lists() -> (all: [ReminderList], usual: ReminderList?) { (ReminderTests.lists, ReminderTests.lists[1]) }
        func fetchOpen(_ done: @escaping ([ReminderItem]) -> Void) {
            fetches += 1
            let found = open
            if holds { held.append { done(found) } } else { done(found) }
        }
        func add(_ draft: ReminderDraft) throws { if let problem { throw problem }; added.append(draft) }
        func setDone(_ id: String, _ done: Bool) throws {
            if let problem { throw problem }
            guard let index = open.firstIndex(where: { $0.id == id }) else {
                if !done { open.append(ReminderItem(id: id, title: id)) }
                return
            }
            if open[index].repeats { open[index].due = ReminderTests.at(1, 9) } else { open.remove(at: index) }
        }
        func move(_ id: String, to due: Date) throws {
            if let problem { throw problem }
            open = open.map { var item = $0; if item.id == id { item.due = due }; return item }
        }
    }

    private static let lists = [ReminderList(id: "s", title: "School"), ReminderList(id: "h", title: "Home Work"),
                                ReminderList(id: "g", title: "Groceries")]
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()
    /// Friday 1 January 2027, 9:41.
    private static let now = at(0, 9, 41)
    private static func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: 1 + day, hour: hour, minute: minute))!
    }

    static func run(_ suite: TestSuite) {
        words(suite)
        launcher(suite)
        due(suite)
        service(suite)
        eventKit(suite)
        ReminderPhraseTests.run(suite)
    }

    private static func words(_ suite: TestSuite) {
        func read(_ text: String) -> ReminderDraft? { ReminderSupport.draft(text, now: now, calendar: calendar, lists: lists) }
        let cases: [(String, String, Date?, Bool)] = [
            ("remind me to submit the form fri 5pm", "submit the form", at(0, 17), true),
            ("remind me to stretch fri 8am", "stretch", at(7, 8), true),
            ("essay draft friday", "essay draft", at(0), false),
            ("essay draft next friday", "essay draft", at(7), false),
            ("essay draft sat 7pm", "essay draft", at(1, 19), true),
            ("remind me tomorrow at 5pm to call mom", "call mom", at(1, 17), true),
            ("call mom 9:15", "call mom", at(0, 21, 15), true),
            ("call mom in 20 minutes", "call mom", at(0, 10, 1), true),
            ("call mom in half an hour", "call mom", at(0, 10, 11), true),
            ("call mom in 1 hour and 5 min", "call mom", at(0, 10, 46), true),
            ("renew passport in 2 weeks", "renew passport", at(14), false),
            ("todo: buy stamps", "buy stamps", nil, false),
            ("email sam@example.com", "email sam@example.com", nil, false),
            ("meet Ana @ Luna", "meet Ana @ Luna", nil, false),
            ("study for 2 hours", "study for 2 hours", nil, false),
        ]
        for (typed, title, due, timed) in cases {
            let draft = read(typed)
            suite.expect(draft?.title == title && draft?.due == due && draft?.hasTime == timed, "“\(typed)” reads as \(String(describing: draft))")
        }
        for empty in ["remind me", "remind me to", "remind me tomorrow", "remind me in 20 minutes", "x 25pm"] {
            suite.expect(read(empty) == nil, "“\(empty)” has nothing to add")
        }
        suite.expect(read("essay #School fri")?.list == lists[0] && read("essay #School fri")?.title == "essay", "#School picks its list")
        suite.expect(read("essay #homework")?.list == lists[1] && read("milk #gro")?.list == lists[2], "a list goes by its letters, or how it starts")
        suite.expect(read("fix #42 leak")?.title == "fix #42 leak" && read("fix #42 leak")?.list == nil, "a tag that is no list stays in the title")
        suite.expect(QuickEventParser.parse("Gym fri 6pm", now: now, calendar: calendar)?.start == at(7, 18)
                        && QuickEventParser.parse("Gym @ Luna", now: now, calendar: calendar)?.location == "Luna",
                     "events still read as they did")
    }

    private static func launcher(_ suite: TestSuite) {
        func row(_ typed: String, _ access: ReminderAccess = .granted) -> CommandBarEntry? {
            ReminderCommands.addEntry(for: typed, access: access, lists: lists, usual: lists[1], now: now, calendar: calendar)
        }
        let form = row("remind me to submit the form fri 5pm #school")
        let when = ReminderSupport.when(at(0, 17), hasTime: true, now: now, calendar: calendar)
        suite.expect(form?.title == "submit the form" && form?.subtitle == "Reminder · \(when) · School" && when.hasPrefix("Today, "),
                     "the row says what Return will save: \(form?.subtitle ?? "nil")")
        suite.expect(!ReminderSupport.when(at(-40), hasTime: false, now: now, calendar: calendar).contains("2026")
                        && ReminderSupport.when(at(-200), hasTime: false, now: now, calendar: calendar).contains("2026"), "only a far date names its year")
        suite.expect(row("todo buy stamps")?.subtitle == "Reminder · No date · Home Work", "without a date it says so, and names the usual list")
        for search in ["dentist tue 3pm", "reminders", "todoist", "todo", "remind", "remind mechanic", "essay friday"] {
            suite.expect(row(search) == nil, "“\(search)” stays a search")
        }
        suite.expect(row("remind me in 20 minutes") == nil && row("remind me in 90 seconds") == nil, "a reminder of nothing is still a timer")
        suite.expect(row("remind me to go in 5 minutes")?.title == "go" && row("remind me to go in 5 minutes", .denied) == nil,
                     "something to do makes it a reminder, once Bento may add one")
        suite.expect(row("remind me to call", .notDetermined)?.launcher?.primaryActionTitle == FeatureStrings.reminders.allow
                        && row("remind me to call", .denied)?.launcher?.primaryActionTitle == FeatureStrings.reminders.openPrivacy
                        && row("todo list", .denied) == nil, "without access only “remind me” offers to allow it")
        suite.expect(form.map { !CommandBarPreferences.acceptsPin(rowID: $0.id) && CommandBarPreferences.source(ofRowID: $0.id) == .calendar } == true,
                     "a reminder's row belongs to Calendar and can't be pinned")
    }

    private static func due(_ suite: TestSuite) {
        let items = [ReminderItem(id: "undated", title: "a"), ReminderItem(id: "tomorrow", title: "b", due: at(1)),
                     ReminderItem(id: "tonight", title: "c", due: at(0, 20), hasTime: true), ReminderItem(id: "today", title: "d", due: at(0)),
                     ReminderItem(id: "late", title: "e", due: at(-3, 8), hasTime: true)]
        let sorted = ReminderSupport.sorted(items)
        suite.expect(sorted.map(\.id) == ["late", "today", "tonight", "tomorrow", "undated"], "soonest first, undated last")
        suite.expect(ReminderSupport.due(sorted, on: nil, now: now, calendar: calendar).map(\.id) == ["late", "today", "tonight"],
                     "today lists what is overdue and what is due by midnight")
        suite.expect(ReminderSupport.due(sorted, on: at(1), now: now, calendar: calendar).map(\.id) == ["tomorrow"], "a chosen day lists only its own")
        suite.expect(sorted.filter { $0.isOverdue(at: now, calendar: calendar) }.map(\.id) == ["late"],
                     "a reminder for the whole day isn't overdue until the day is over")
        suite.expect(ReminderSupport.tomorrowMorning(after: at(0, 23, 50), calendar: calendar) == at(1, 9), "tomorrow morning is nine")
    }

    private static func service(_ suite: TestSuite) {
        let store = Store()
        var on = true
        var waits = false
        var waiting: [() -> Void] = []
        let service = ReminderService(store: store, isOn: { on }, inBackground: { if waits { waiting.append($0) } else { $0() } },
                                      onMain: { $0() })
        let viewer = UUID()
        store.open = [ReminderItem(id: "a", title: "a", due: at(0)), ReminderItem(id: "r", title: "r", due: at(0), repeats: true)]
        func item(_ id: String) -> ReminderItem? { service.items.first { $0.id == id } }

        store.onChange?()
        service.prepare()
        suite.expect(store.fetches == 0 && service.lists == lists, "nothing reads the reminders while nothing shows them")
        service.setVisible(true, viewer: viewer)
        suite.expect(service.loaded && service.items.map(\.id) == ["a", "r"], "opening reads them")
        store.open.append(ReminderItem(id: "phone", title: "p"))
        store.onChange?()
        suite.expect(item("phone") != nil, "a change made on the phone appears by itself")

        var problem: String?
        service.toggle(item("a")!) { problem = $0 }
        suite.expect(problem == nil && item("a")?.isDone == true && !store.open.contains { $0.id == "a" }, "a ticked one is saved and stays in sight")
        service.toggle(item("a")!) { problem = $0 }
        suite.expect(item("a")?.isDone == false && store.open.contains { $0.id == "a" }, "a second click brings it back")
        service.toggle(item("r")!) { problem = $0 }
        suite.expect(item("r")?.isDone == false && item("r")?.due == at(1, 9), "ticking a repeating one shows its next time")

        store.holds = true
        store.onChange?()
        store.holds = false
        waits = true
        service.toggle(item("a")!) { problem = $0 }
        store.held.forEach { $0() }
        suite.expect(item("a")?.isDone == true, "an answer from before the tick doesn't undo it")
        waits = false
        waiting.forEach { $0() }
        suite.expect(item("a")?.isDone == true, "it stays ticked once saved")
        service.setVisible(false, viewer: viewer)
        service.setVisible(true, viewer: viewer)
        suite.expect(item("a") == nil, "ticked ones are gone at the next opening")

        store.problem = ReminderError(errorDescription: "Read-only list")
        service.toggle(item("phone")!) { problem = $0 }
        suite.expect(problem == "Read-only list" && item("phone")?.isDone == false, "a refused tick is undone and says why")
        problem = nil
        service.add(ReminderDraft(title: "x")) { problem = $0 }
        suite.expect(problem == "Read-only list" && store.added.isEmpty, "a refused save says why")
        store.problem = nil
        service.move(item("phone")!, to: at(2, 9)) { problem = $0 }
        suite.expect(problem == nil && item("phone")?.due == at(2, 9), "a moved one shows its new time")

        service.setVisible(false, viewer: viewer)
        let before = store.fetches
        store.onChange?()
        on = false
        service.setVisible(true, viewer: viewer)
        store.onChange?()
        suite.expect(store.fetches == before && service.items.isEmpty, "closed or switched off, nothing is read")

        let asking = Store()
        asking.access = .notDetermined
        asking.open = store.open
        let fresh = ReminderService(store: asking, isOn: { true }, inBackground: { $0() }, onMain: { $0() })
        fresh.setVisible(true, viewer: viewer)
        fresh.prepare()
        suite.expect(asking.asked == 0 && asking.fetches == 0 && !fresh.loaded, "opening never asks for access")
        fresh.requestAccess()
        suite.expect(asking.asked == 1 && fresh.access == .granted && !fresh.items.isEmpty, "the Allow button asks, and the reminders follow")
    }

    /// Made in memory and never saved.
    private static func eventKit(_ suite: TestSuite) {
        let reminder = EKReminder(eventStore: EKEventStore())
        reminder.title = "Essay"
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        EventKitReminderStore.setDue(time, hasTime: true, on: reminder)
        suite.expect(reminder.alarms?.map(\.absoluteDate) == [time] && EventKitReminderStore.item(reminder).due == time
                        && EventKitReminderStore.item(reminder).hasTime, "a timed reminder is due then and has an alarm then")
        reminder.addAlarm(EKAlarm(relativeOffset: -600))
        EventKitReminderStore.setDue(time.addingTimeInterval(3600), hasTime: true, on: reminder)
        suite.expect(reminder.alarms?.compactMap(\.absoluteDate) == [time.addingTimeInterval(3600)] && reminder.alarms?.count == 2,
                     "moving it moves its alarm and leaves other alarms alone")
        let day = Calendar.current.startOfDay(for: time)
        EventKitReminderStore.setDue(day, hasTime: false, on: reminder)
        let item = EventKitReminderStore.item(reminder)
        suite.expect(item.due == day && !item.hasTime && reminder.alarms?.contains { $0.absoluteDate != nil } != true,
                     "a day without a time stays a day")
    }
}
