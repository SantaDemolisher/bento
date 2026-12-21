// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The weather and the calendar have places of their own that can be joined:
/// what shows where, that nothing shows twice, and what an update keeps.
enum WeatherPlacementTests {
    static func run(_ suite: TestSuite) {
        placement(suite)
        migration(suite)
        panel(suite)
        readings(suite)
    }

    private static func withDefaults(_ body: (UserDefaults) -> Void) {
        let domain = "com.sachinmitra.bento.tests.weather-placement.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        body(defaults)
    }

    private static func placement(_ suite: TestSuite) {
        for ownItem in [false, true] {
            for clock in [false, true] {
                for joined in [false, true] {
                    let result = WeatherPlacement.menuBar(ownItem: ownItem, clock: clock, joined: joined)
                    suite.expect(result == (ownItem ? .ownItem : clock && joined ? .withClock : .off),
                                 "item \(ownItem), clock \(clock), joined \(joined) shows the weather once at most")
                }
            }
        }
        withDefaults { defaults in
            defaults.set(true, forKey: DefaultsKey.menuBarClockEnabled)
            WeatherPlacement.setMenuBar(.withClock, in: defaults)
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .withClock, "the weather joins the clock")
            let store = MenuBarPinSupport.Store(defaults: defaults, metricKey: { _ in nil })
            suite.expect(!store.isPinned(.weather), "joined to the clock, the weather is not pinned by itself")
            store.set(.weather, pinned: true)
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .ownItem && !defaults.bool(forKey: DefaultsKey.menuBarClockShowsWeather)
                         && store.isPinned(.clock), "pinning the weather takes it out of the clock, which stays")
            store.set(.weather, pinned: false)
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .off, "unpinning it doesn't put it back in the clock")
            WeatherPlacement.setMenuBar(.withClock, in: defaults)
            store.set(.weather, pinned: false)
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .withClock, "unpinning an item that isn't there leaves the clock alone")
            store.set(.clock, pinned: false)
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .off, "a clock that is off shows no weather")

            // A restored settings file can hold both.
            store.set(.clock, pinned: true)
            defaults.set(true, forKey: DefaultsKey.menuBarWeatherEnabled)
            defaults.set(true, forKey: DefaultsKey.menuBarClockShowsWeather)
            defaults.set(true, forKey: DefaultsKey.todayShowsWeather)
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .ownItem
                         && !WeatherPlacement.clockDropdownShowsForecast(in: defaults),
                         "with both saved on, only the weather's own item shows it")
            WeatherPlacement.setMenuBar(.off, in: defaults)
            suite.expect(WeatherPlacement.clockDropdownShowsForecast(in: defaults),
                         "without an item of its own, the clock's dropdown keeps the forecast")
        }
        withDefaults { defaults in
            for choice in WeatherPlacement.Panel.allCases {
                WeatherPlacement.setPanel(choice, in: defaults)
                suite.expect(WeatherPlacement.panel(in: defaults) == choice, "the panel keeps \(choice.rawValue)")
            }
            suite.expect(WeatherPlacement.panel(ownTab: true, joined: true) == .ownTab, "in the panel its own tab wins too")
        }
    }

    private static func migration(_ suite: TestSuite) {
        func migrated(_ saved: [String: Any], _ body: @escaping (UserDefaults) -> Void) {
            withDefaults { defaults in
                saved.forEach { defaults.set($0.value, forKey: $0.key) }
                WeatherPlacement.migrate(in: defaults)
                body(defaults)
            }
        }
        migrated([:]) { defaults in
            suite.expect(WeatherPlacement.panel(in: defaults) == .ownTab && WeatherPlacement.menuBar(in: defaults) == .off,
                         "the weather gets its own tab, and nothing new in the menu bar")
            defaults.set(true, forKey: DefaultsKey.menuBarClockEnabled)
            WeatherPlacement.migrate(in: defaults)
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .off, "a clock turned on later starts without the weather")
        }
        migrated([DefaultsKey.menuBarClockEnabled: true]) { defaults in
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .withClock, "a clock already in use keeps the weather it had by default")
        }
        migrated([DefaultsKey.menuBarClockEnabled: true, DefaultsKey.menuBarClockShowsWeather: false]) { defaults in
            suite.expect(WeatherPlacement.menuBar(in: defaults) == .off, "a clock set to no weather stays so")
        }
        migrated([DefaultsKey.panelShowToday: false]) { defaults in
            suite.expect(WeatherPlacement.panel(in: defaults) == .withToday,
                         "someone who hid Today gets no Weather tab and keeps the reading in the Overview")
            defaults.set(true, forKey: DefaultsKey.panelShowToday)
            WeatherPlacement.migrate(in: defaults)
            suite.expect(WeatherPlacement.panel(in: defaults) == .withToday, "showing Today again later brings no surprise tab either")
        }
        migrated([DefaultsKey.todayShowsWeather: false]) { defaults in
            suite.expect(WeatherPlacement.panel(in: defaults) == .off, "someone who turned the weather off gets no Weather tab")
        }
        migrated([DefaultsKey.panelShowWeather: false, DefaultsKey.panelShowToday: true]) { defaults in
            suite.expect(WeatherPlacement.panel(in: defaults) == .off, "a hidden Weather tab stays hidden")
        }
    }

    private static func panel(_ suite: TestSuite) {
        suite.expect(WeatherPlacement.weatherLeadsToday(order: ["overview", "weather", "today"])
                     && !WeatherPlacement.weatherLeadsToday(order: ["overview", "today", "weather"])
                     && !WeatherPlacement.weatherLeadsToday(order: ["weather"]),
                     "the Overview's weather line follows the order of the tabs")
        suite.expect(PanelNavigationSupport.group(for: "weather") == .glance, "Weather sits with Today in the navigation")
        let keys: Set<String> = [DefaultsKey.menuBarWeatherEnabled, DefaultsKey.panelShowWeather,
                                 DefaultsKey.panelTodayShowsWeather, DefaultsKey.scratchpadMenuBarIcon]
        suite.expect(keys.isSubset(of: SettingsBackupSupport.exportKeys()), "the new choices are part of a settings backup")
    }

    private static func readings(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Chicago")!
            return calendar
        }()
        let start = calendar.startOfDay(for: now)
        func day(_ offset: Int, low: Double, high: Double) -> WeatherSnapshot.Day {
            let date = calendar.date(byAdding: .day, value: offset, to: start)!
            return .init(date: date, weatherCode: 2, high: high, low: low, precipitationProbability: nil,
                         sunrise: date.addingTimeInterval(7 * 3600), sunset: date.addingTimeInterval(17 * 3600))
        }
        let days = [day(0, low: 40, high: 50), day(1, low: 30, high: 45), day(2, low: 50, high: 50)]
        let snapshot = WeatherSnapshot(
            location: WeatherLocation(name: "Chicago", latitude: 41.9, longitude: -87.6, timeZone: "America/Chicago"),
            fetchedAt: now,
            current: .init(temperature: 47.6, apparentTemperature: 40, weatherCode: 2, isDay: true, windSpeed: 5, humidity: 50),
            hours: [], days: days, usesFahrenheit: true)
        suite.expect(PanelOverviewSupport.weatherLine(snapshot, now: now) == "48° · Partly cloudy · 50° / 40°",
                     "the Overview's line reads the conditions and the day's high and low")
        suite.expect(WeatherSupport.range(of: days[0], among: days) == 0.5...1
                     && WeatherSupport.range(of: days[1], among: days) == 0...0.75
                     && WeatherSupport.range(of: days[2], among: days) == 1...1
                     && WeatherSupport.range(of: days[2], among: [days[2]]) == 0...1,
                     "each day's bar sits on the scale of the days shown")
        let noon = start.addingTimeInterval(12 * 3600), night = start.addingTimeInterval(20 * 3600)
        suite.expect(WeatherSupport.nextSun(snapshot, now: noon).map { !$0.rises && $0.time == days[0].sunset } == true
                     && WeatherSupport.nextSun(snapshot, now: night).map { $0.rises && $0.time == days[1].sunrise } == true
                     && WeatherSupport.nextSun(snapshot, now: start.addingTimeInterval(80 * 3600)) == nil,
                     "sunset by day, tomorrow's sunrise by night")
    }
}
