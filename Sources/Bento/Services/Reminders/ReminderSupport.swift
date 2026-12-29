// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

enum ReminderAccess: Equatable { case notDetermined, granted, denied }

struct ReminderList: Equatable {
    let id: String
    let title: String
}

/// One reminder as Bento shows it.
struct ReminderItem: Identifiable, Equatable {
    let id: String
    let title: String
    /// The start of its day when `hasTime` is false.
    var due: Date?
    var hasTime = false
    var list = ""
    var color = NSColor.systemBlue
    var repeats = false
    var isDone = false

    /// Moving a repeating one would move every later one with it.
    var canMove: Bool { !isDone && !repeats }

    func isOverdue(at now: Date, calendar: Calendar = .current) -> Bool {
        guard let due, !isDone else { return false }
        return due < (hasTime ? now : calendar.startOfDay(for: now))
    }
}

/// What a typed line asks for.
struct ReminderDraft: Equatable {
    var title: String
    var due: Date?
    var hasTime = false
    /// Nil goes to the list Reminders uses for new ones.
    var list: ReminderList?

    /// "today at 9am" in the afternoon is saved as typed, so the row has to say it won't ring.
    func hasPassed(at now: Date, calendar: Calendar = .current) -> Bool {
        due.map { hasTime ? $0 <= now : $0 < calendar.startOfDay(for: now) } ?? false
    }
}

/// Where reminders are kept. The app uses EventKit; tests use made-up ones.
/// Everything but `onChange` and the two callbacks may take a while, so
/// `ReminderService` calls it off the main thread.
protocol ReminderStoring: AnyObject {
    /// Something changed outside Bento, on this Mac or another device.
    var onChange: (() -> Void)? { get set }
    var access: ReminderAccess { get }
    func requestAccess(_ done: @escaping () -> Void)
    /// The lists that take new reminders, and the one used when none is named.
    func lists() -> (all: [ReminderList], usual: ReminderList?)
    func fetchOpen(_ done: @escaping ([ReminderItem]) -> Void)
    func add(_ draft: ReminderDraft) throws
    func setDone(_ id: String, _ done: Bool) throws
    func move(_ id: String, to due: Date) throws
}

enum ReminderSupport {
    /// Most reminders Today lists before "3 more".
    static let shownInToday = 5

    /// The words after "remind me" or "todo", or nil for any other search.
    static func request(in query: String) -> String? {
        let text = query.trimmingCharacters(in: .whitespaces)
        for prefix in ["remind me", "todo", "to-do"] {
            guard let match = text.range(of: prefix, options: [.anchored, .caseInsensitive]),
                  [nil, " ", ":"].contains(text[match.upperBound...].first) else { continue }
            return text[match.upperBound...].drop { $0 == " " || $0 == ":" }.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    static func draft(_ typed: String, now: Date, calendar: Calendar = .current, monthFirst: Bool = true,
                      twelveHour: Bool = true, lists: [ReminderList]) -> ReminderDraft? {
        var words = (request(in: typed) ?? typed).split(separator: " ").map(String.init)
        var list: ReminderList?
        if let tag = words.firstIndex(where: { $0.hasPrefix("#") && self.list(named: $0, in: lists) != nil }) {
            list = self.list(named: words.remove(at: tag), in: lists)
        }
        guard let read = QuickEventParser.parse(words.joined(separator: " "), now: now, calendar: calendar,
                                                monthFirst: monthFirst, twelveHour: twelveHour, reminder: true) else { return nil }
        // "tomorrow to call mom" leaves "to call mom".
        var title = read.title.split(separator: " ")
        if let first = title.first, ["to", "about", "that"].contains(first.lowercased()) { title.removeFirst() }
        guard !title.isEmpty else { return nil }
        return ReminderDraft(title: title.joined(separator: " "), due: read.undated ? nil : read.start,
                             hasTime: !read.undated && !read.allDay, list: list)
    }

    /// "#homework" is Home Work, and "#sch" is School while nothing else starts that way.
    static func list(named tag: String, in lists: [ReminderList]) -> ReminderList? {
        func plain(_ text: String) -> String {
            String(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber })
        }
        let wanted = plain(tag)
        guard !wanted.isEmpty else { return nil }
        if let exact = lists.first(where: { plain($0.title) == wanted }) { return exact }
        let starting = lists.filter { plain($0.title).hasPrefix(wanted) }
        return starting.count == 1 ? starting[0] : nil
    }

    /// Soonest first, undated last.
    static func sorted(_ items: [ReminderItem]) -> [ReminderItem] {
        items.sorted {
            let first = $0.due ?? .distantFuture, second = $1.due ?? .distantFuture
            return first != second ? first < second : $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    /// Overdue and due today, or everything due on a chosen day.
    static func due(_ items: [ReminderItem], on day: Date?, now: Date, calendar: Calendar = .current) -> [ReminderItem] {
        guard let span = calendar.dateInterval(of: .day, for: day ?? now) else { return [] }
        return items.filter { item in
            guard let due = item.due, due < span.end else { return false }
            return day == nil || due >= span.start
        }
    }

    static func tomorrowMorning(after now: Date, calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    /// The same for what is about to be saved.
    static func when(_ draft: ReminderDraft, now: Date, calendar: Calendar = .current) -> String {
        (draft.hasPassed(at: now, calendar: calendar) ? FeatureStrings.reminders.passed + " · " : "")
            + when(draft.due, hasTime: draft.hasTime, now: now, calendar: calendar)
    }

    /// "Today, 5:00 PM", "Fri, Jan 1" or "No date".
    static func when(_ due: Date?, hasTime: Bool, now: Date, calendar: Calendar = .current) -> String {
        let text = FeatureStrings.reminders
        guard let due else { return text.noDate }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day
        let day: String
        switch days {
        case 0: day = text.today
        case 1: day = text.tomorrow
        case -1: day = text.yesterday
        default:
            // New Year's Day needs no year in December.
            let isNear = abs(days ?? 0) < 180
            let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated)
            day = due.formatted(isNear ? style : style.year())
        }
        guard hasTime else { return day }
        return day + ", " + due.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).hour().minute())
    }
}
