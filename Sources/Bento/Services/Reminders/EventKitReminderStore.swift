// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import EventKit

extension EKEventStore {
    /// One connection to the calendar database for events and reminders. Making it asks for nothing.
    static let bento = EKEventStore()
}

/// Apple Reminders. `ReminderService` runs all of it off the main thread.
final class EventKitReminderStore: ReminderStoring {
    var onChange: (() -> Void)?
    private lazy var store: EKEventStore = {
        let store = EKEventStore.bento
        // A sync from the phone posts several of these in a row.
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store,
                                                          queue: .main) { [weak self] _ in
            guard let self, !self.changePending else { return }
            self.changePending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.changePending = false
                self.onChange?()
            }
        }
        return store
    }()
    private var observer: NSObjectProtocol?
    private var changePending = false

    var access: ReminderAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    func requestAccess(_ done: @escaping () -> Void) {
        store.requestFullAccessToReminders { _, _ in done() }
    }

    func lists() -> (all: [ReminderList], usual: ReminderList?) {
        let all = store.calendars(for: .reminder).filter(\.allowsContentModifications)
        return (all.map(Self.list), store.defaultCalendarForNewReminders().map(Self.list))
    }

    func fetchOpen(_ done: @escaping ([ReminderItem]) -> Void) {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: predicate) { found in done((found ?? []).map(Self.item)) }
    }

    func add(_ draft: ReminderDraft) throws {
        let named = draft.list.flatMap { store.calendar(withIdentifier: $0.id) }
        guard let list = named ?? store.defaultCalendarForNewReminders() else {
            throw ReminderError(errorDescription: "Reminders has no list to add to.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = draft.title
        reminder.calendar = list
        Self.setDue(draft.due, hasTime: draft.hasTime, on: reminder)
        try save(reminder)
    }

    func setDone(_ id: String, _ done: Bool) throws {
        let reminder = try find(id)
        reminder.isCompleted = done
        try save(reminder)
    }

    func move(_ id: String, to due: Date) throws {
        let reminder = try find(id)
        Self.setDue(due, hasTime: true, on: reminder)
        try save(reminder)
    }

    /// A refused change must not wait in the store for the next save.
    private func save(_ reminder: EKReminder) throws {
        do { try store.save(reminder, commit: true) } catch {
            reminder.reset()
            throw error
        }
    }

    private func find(_ id: String) throws -> EKReminder {
        guard let found = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw ReminderError(errorDescription: FeatureStrings.reminders.gone)
        }
        return found
    }

    /// EventKit takes only Gregorian parts for a due date.
    private static let gregorian = Calendar(identifier: .gregorian)

    /// The due time alone may stay silent, so a timed reminder also gets an
    /// alarm then. It takes the place of the old time's alarm.
    static func setDue(_ due: Date?, hasTime: Bool, on reminder: EKReminder) {
        for alarm in reminder.alarms ?? [] where alarm.absoluteDate != nil { reminder.removeAlarm(alarm) }
        guard let due else {
            reminder.dueDateComponents = nil
            return
        }
        var calendar = gregorian
        calendar.timeZone = .current
        reminder.dueDateComponents = calendar.dateComponents(
            hasTime ? [.calendar, .timeZone, .year, .month, .day, .hour, .minute] : [.calendar, .year, .month, .day], from: due)
        if hasTime { reminder.addAlarm(EKAlarm(absoluteDate: due)) }
    }

    static func item(_ reminder: EKReminder) -> ReminderItem {
        var parts = reminder.dueDateComponents
        if parts?.calendar == nil { parts?.calendar = gregorian }
        return ReminderItem(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: parts?.date,
                            hasTime: parts?.hour != nil, list: reminder.calendar?.title ?? "",
                            color: reminder.calendar?.cgColor.flatMap { NSColor(cgColor: $0) } ?? .systemBlue,
                            repeats: reminder.hasRecurrenceRules, isDone: reminder.isCompleted)
    }

    private static func list(_ calendar: EKCalendar) -> ReminderList {
        ReminderList(id: calendar.calendarIdentifier, title: calendar.title)
    }
}

struct ReminderError: LocalizedError {
    let errorDescription: String?
}
