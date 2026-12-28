// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import EventKit
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var eventAlerts: [Entry] {
        let now = Calendar.current.date(bySettingHour: 8, minute: 59, second: 18, of: Date())!
        func event(_ title: String, _ place: String, _ color: NSColor, _ start: Double, _ length: Double,
                   _ calendar: String = "School", link: Bool = false) -> TodayEvent {
            let begins = now.addingTimeInterval(start)
            return TodayEvent(id: title, title: title, start: begins, end: begins.addingTimeInterval(length * 60), allDay: false,
                              location: place, calendarTitle: calendar, color: color,
                              meeting: link ? .init(service: .meet, url: URL(string: "https://meet.google.com/a")!) : nil,
                              calendarItemIdentifier: "", calendarID: "s", alertKey: title)
        }
        func alert(_ name: String, _ events: [TodayEvent], at time: Date) -> Entry {
            Entry("alert-" + name, width: 1000, height: 640) {
                let model = EventAlertModel()
                model.events = events
                return AnyView(EventAlertView(model: model, nowOverride: time))
            }
        }
        let physics = event("AP Physics", "Room 204", .systemBlue, 42, 45)
        let call = event("College counseling", "", .systemGreen, 42, 30, "Personal", link: true)
        let math = event("Calculus", "Room 118", .systemOrange, -2658, 45)
        func settings(_ name: String, _ access: EKAuthorizationStatus) -> Entry {
            Entry("settings-" + name, width: 640, height: 560) {
                UserDefaults.standard.set(true, forKey: DefaultsKey.eventAlertsEnabled)
                let choices = [("a", "Bell Schedule", "School"), ("b", "Clubs", "School"), ("c", "Home", "iCloud")].map {
                    NotchCalendarChoice(id: $0.0, title: $0.1, sourceID: $0.2, source: $0.2, color: .fallback)
                }
                return AnyView(Form { EventAlertSettings(sample: (access, choices)) }.formStyle(.grouped))
            }
        }
        return [
            alert("class", [physics], at: now), alert("call", [call], at: now),
            alert("started", [physics], at: now.addingTimeInterval(42 + 200)),
            alert("long", [event("Introduction to the Philosophy of Science and Mathematics seminar with guest speaker",
                                 "Memorial Library, Third Floor, East Wing, Reading Room B, 128 High Street", .systemPink, 42, 90)], at: now),
            alert("two", [math, physics], at: now),
            alert("calls", [call, event("Physics review with a very long title here", "", .systemBlue, 42, 30, link: true), physics], at: now),
            alert("six", [math, physics, call, event("Essay", "", .systemRed, 42, 0), event("E", "", .systemRed, 42, 9), event("F", "", .systemRed, 42, 9)], at: now),
            settings("granted", .fullAccess), settings("ask", .notDetermined), settings("denied", .denied),
        ]
    }
}
#endif
