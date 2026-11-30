// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/menubar views for `--render-snapshots`. Only ws/menubar edits this file.
extension SnapshotCatalog {
    @MainActor static var menubar: [Entry] {
        let eligible = DuplicateMenuBarReview.Icon.allCases
        var confirmed = DuplicateMenuBarReview(eligible: eligible)
        confirmed.update(Dictionary(uniqueKeysWithValues: eligible.map { ($0, .showing) }))
        var disappeared = confirmed
        disappeared.update([.wifi: .absent, .bluetooth: .unknown, .sound: .showing, .battery: .showing])
        var none = DuplicateMenuBarReview(eligible: eligible)
        none.update(Dictionary(uniqueKeysWithValues: eligible.map { ($0, .absent) }))
        let unchecked = DuplicateMenuBarReview(eligible: eligible)
        return [
            Entry("menubar-today-dropdown", width: 344, height: 860) {
                AnyView(MenubarSnapshotFixtures.today(context: .dropdown, access: .granted).padding(12))
            },
            Entry("menubar-today-empty", width: 332, height: 560) {
                AnyView(MenubarSnapshotFixtures.today(context: .panel, access: .notDetermined, weather: false).padding(12))
            },
            Entry("menubar-bentobar-strip", width: 420, height: 90) {
                AnyView(BentoBarView(model: MenubarSnapshotFixtures.barModel(search: false), onClose: {}).padding(10))
            },
            Entry("menubar-bentobar-search", width: 380, height: 360) {
                AnyView(BentoBarView(model: MenubarSnapshotFixtures.barModel(search: true), onClose: {}).padding(10))
            },
            Entry("menubar-settings", width: 640, height: 1700) {
                AnyView(MenuBarSettings())
            },
            Entry("menubar-panel", width: 340, height: 820) {
                AnyView(MenuPanelView())
            },
            Entry("menubar-review-done", width: 540, height: 600) {
                AnyView(OnboardingView(previewStep: .done, reviewFixture: disappeared))
            },
        ] + [
            ("confirmed", confirmed, nil),
            ("access-off", unchecked, nil),
            ("disappeared", disappeared, nil),
            ("open-failed", unchecked, "Open System Settings › Control Center."),
            ("none", none, nil),
        ].map { name, review, fallback in
            Entry("menubar-review-\(name)", width: 540, height: 365) {
                AnyView(Form {
                    Section("Menu bar") {
                        SetupChecklistSettings.menuBarTips(fixture: review, fallback: fallback)
                    }
                }.formStyle(.grouped))
            }
        }
    }
}

@MainActor
enum MenubarSnapshotFixtures {
    static var calendar: Calendar { .current }

    static var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 41)) ?? Date()
    }

    static func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }

    static var events: [TodayEvent] {
        [
            TodayEvent(id: "1", title: "Design review", start: at(0, 9, 30), end: at(0, 10, 15), allDay: false,
                       location: "", calendarTitle: "Work", color: .systemBlue,
                       meeting: ClockCalendarSupport.meetingLink(url: "https://meet.google.com/abc-defg-hij",
                                                                 location: nil, notes: nil),
                       calendarItemIdentifier: "1"),
            TodayEvent(id: "2", title: "Lunch with Sam", start: at(0, 12, 30), end: at(0, 13, 30), allDay: false,
                       location: "Cafe Luna", calendarTitle: "Home", color: .systemOrange, meeting: nil,
                       calendarItemIdentifier: "2"),
            TodayEvent(id: "3", title: "1:1 with Priya", start: at(0, 15), end: at(0, 15, 30), allDay: false,
                       location: "https://us02web.zoom.us/j/123456789", calendarTitle: "Work", color: .systemBlue,
                       meeting: ClockCalendarSupport.meetingLink(url: nil, location: "https://us02web.zoom.us/j/123456789",
                                                                 notes: nil),
                       calendarItemIdentifier: "3"),
            TodayEvent(id: "4", title: "Thanksgiving dinner", start: at(0, 18), end: at(0, 21), allDay: false,
                       location: "Mom's", calendarTitle: "Family", color: .systemPurple, meeting: nil,
                       calendarItemIdentifier: "4"),
            TodayEvent(id: "5", title: "Flight to SFO", start: at(3, 7, 15), end: at(3, 13), allDay: false,
                       location: "EWR", calendarTitle: "Travel", color: .systemTeal, meeting: nil,
                       calendarItemIdentifier: "5"),
            TodayEvent(id: "6", title: "Holiday", start: at(1, 0), end: at(2, 0), allDay: true,
                       location: "", calendarTitle: "Holidays", color: .systemGreen, meeting: nil,
                       calendarItemIdentifier: "6"),
        ]
    }

    static var weather: WeatherSnapshot {
        let codes = [2, 2, 3, 61, 61, 3, 2, 1, 0, 0, 1, 2]
        let hours = codes.enumerated().map { index, code in
            WeatherSnapshot.Hour(time: now.addingTimeInterval(Double(index) * 3600), temperature: 39 + Double(index) * 1.1,
                                 weatherCode: code, precipitationProbability: code == 61 ? 70 : 5, isDay: index < 8)
        }
        let days = [(61, 48.0, 36.0), (0, 52.0, 37.0), (3, 45.0, 30.0), (71, 36.0, 25.0), (2, 43.0, 32.0)].enumerated().map { index, day in
            WeatherSnapshot.Day(date: at(index, 0), weatherCode: day.0, high: day.1, low: day.2,
                                precipitationProbability: nil, sunrise: nil, sunset: nil)
        }
        return WeatherSnapshot(location: WeatherLocation(name: "Newark", latitude: 40.73, longitude: -74.17, timeZone: nil),
                               fetchedAt: now,
                               current: .init(temperature: 40, apparentTemperature: 34, weatherCode: 2, isDay: true,
                                              windSpeed: 12, humidity: 60),
                               hours: hours, days: days, usesFahrenheit: true)
    }

    static func today(context: TodayView.Context, access: TodayCalendarService.Access, weather: Bool = true) -> some View {
        UserDefaults.standard.set("Tokyo=Asia/Tokyo\nLondon=Europe/London\nSan Francisco=America/Los_Angeles\nBengaluru=Asia/Kolkata",
                                  forKey: DefaultsKey.todayWorldClocks)
        return TodayView(width: context == .dropdown ? 320 : 308, context: context, nowOverride: now,
                         eventsOverride: access == .granted ? events : [],
                         weatherOverride: weather ? self.weather : nil, accessOverride: access)
    }

    static func item(_ name: String, owner: String, module: Bool = false, section: MenuBarLayoutSupport.Section,
                     notch: Bool = false, position: Double) -> MenuBarItemInfo {
        let pid = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == owner }?.processIdentifier
        return MenuBarItemInfo(key: "status:\(owner)::Item-0", name: name, owner: owner, itemName: "Item-0",
                               isSystemModule: module, position: position, section: section, underNotch: notch,
                               pid: pid, isBento: false)
    }

    static func barModel(search: Bool) -> BentoBarModel {
        let model = BentoBarModel()
        model.items = [
            item("Tailscale", owner: "io.tailscale.ipn.macsys", section: .hidden, position: 300),
            item("Google Drive", owner: "com.google.drivefs", section: .hidden, position: 330),
            item("DisplayLink Manager", owner: "com.displaylink.DisplayLinkUserAgent", section: .hidden, position: 360),
            item("Wi-Fi", owner: "WiFi", module: true, section: .visible, notch: true, position: 250),
            item("Now Playing", owner: "NowPlaying", module: true, section: .alwaysHidden, position: 600),
            item("Malwarebytes", owner: "com.malwarebytes.mbam.frontend.agent", section: .hidden, position: 390),
        ]
        model.searchMode = search
        model.query = search ? "" : ""
        model.accessibility = false
        return model
    }
}
#endif
