// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var focus: [Entry] {
        [
            Entry("focus-settings-session", width: 620, height: 1325) {
                AnyView(FocusSettings(service: focusFixture(), readsHelperStatus: false))
            },
            Entry("focus-settings-rules", width: 620, height: 1120) {
                AnyView(FocusSettings(service: focusFixture(tab: .rules), readsHelperStatus: false))
            },
            Entry("focus-settings-screen-time", width: 620, height: 875) {
                AnyView(FocusSettings(service: focusFixture(tab: .screenTime), readsHelperStatus: false))
            },
            Entry("focus-weekly-report", width: 590, height: 885) {
                AnyView(ScrollView {
                    FocusUsageView(service: focusFixture(tab: .screenTime), weekly: true)
                        .padding(20)
                })
            },
            Entry("focus-menu-panel", width: 340, height: 304) {
                AnyView(FocusPanel(collapsible: false, service: focusFixture(),
                                  timer: .focusSnapshot()).padding(12)
                    .frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("focus-island-timer", width: 490, height: 118) {
                AnyView(NotchTimerView(size: CGSize(width: 490, height: 118),
                                       service: .focusSnapshot(), focusService: focusFixture())
                    .padding(.horizontal, 18)
                    .padding(.top, 15)
                    .background(Color.black)
                    .environment(\.colorScheme, .dark))
            },
            Entry("focus-mindful-pause", width: 405, height: 245) {
                AnyView(FocusPauseView(interruption: FocusInterruption(
                    name: "video.example", preview: "Review the chemistry problem set",
                    opens: 4, countedUsage: true, readyAt: .now + .seconds(7),
                    pauseSeconds: 10, accessMinutes: 5
                ), allow: {}, dismiss: {}))
            },
            Entry("focus-hard-lock-confirmation", width: 460, height: 290) {
                AnyView(FocusHardBlockConfirmation(domains: ["forum.example", "video.example"],
                                                   minutes: 25, cancel: {}, start: { _, _ in },
                                                   selected: ["video.example"]))
            },
            Entry("focus-eye-break", width: 320, height: 196) {
                AnyView(FocusEyeBreakView(end: .now + .seconds(14), seconds: 20,
                                          strict: false, skip: {}, snooze: {}))
            },
        ]
    }

    @MainActor
    private static func focusFixture(tab: FocusSettingsTab = .session) -> FocusService {
        var configuration = FocusConfiguration()
        configuration.intention = "Review the chemistry problem set"
        configuration.showsAgenda = true
        configuration.eyeBreakMinutes = 20
        configuration.tracksApps = true
        configuration.tracksWebsites = true
        configuration.allowedDomains = ["canvas.school.example"]
        configuration.rules = [
            FocusRule(kind: .website, target: "video.example", name: "", includesSubdomains: true),
            FocusRule(kind: .website, target: "forum.example", name: "", action: .redirect)
        ]
        configuration.schedules = [FocusSchedule(ruleIDs: [configuration.rules[0].id])]
        configuration.dailyLimitMinutes = ["com.apple.MobileSMS": 30]
        let now = Date()
        let calendar = Calendar.current
        var history = FocusHistory()
        let apps = [
            ("test.notes", "Notes", 2_400.0),
            ("test.reading", "Preview", 1_500.0),
            ("test.edit", "TextEdit", 840.0)
        ]
        for offset in 0...6 {
            let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now)) ?? now
            for (target, name, seconds) in apps {
                let key = FocusUsageKey(kind: .app, target: target)
                history.recordTime(key, name: name, from: day,
                                   to: day.addingTimeInterval(seconds * [1, 0.55, 1.1, 0.75, 0.33, 0.9, 0.62][offset]))
                for index in 0...offset + 2 {
                    history.recordOpen(key, name: name, at: day.addingTimeInterval(Double(index * 60)))
                }
            }
        }
        history.recordSession(FocusCompletedSession(startedAt: now.addingTimeInterval(-4500),
                                                    seconds: 1500, completed: true, pomodoro: false))
        let events = [
            NotchCalendarEvent(id: "lab", title: "Chemistry lab", calendar: "Classes",
                               start: now.addingTimeInterval(2700), end: now.addingTimeInterval(6300),
                               allDay: false, location: ""),
            NotchCalendarEvent(id: "group", title: "Study group", calendar: "Classes",
                               start: now.addingTimeInterval(8100), end: now.addingTimeInterval(11700),
                               allDay: false, location: "", color: .init(red: 0.55, green: 0.44, blue: 0.92))
        ]
        return FocusService.snapshot(configuration: configuration, history: history, events: events, tab: tab)
    }
}
#endif
