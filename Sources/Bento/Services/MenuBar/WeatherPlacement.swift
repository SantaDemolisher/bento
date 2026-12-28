// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Where the weather shows. In the menu bar and in the panel alike it has a
/// place of its own, or it is joined to the calendar's place, or it is off:
/// one choice each, so the same reading never shows twice.
enum WeatherPlacement {
    enum MenuBar: String, CaseIterable, Identifiable {
        case off, ownItem, withClock
        var id: String { rawValue }
    }

    enum Panel: String, CaseIterable, Identifiable {
        case off, ownTab, withToday
        var id: String { rawValue }
    }

    /// Both saved switches can be on after a restored or edited settings
    /// file. The weather's own item wins, and the clock goes without.
    static func menuBar(ownItem: Bool, clock: Bool, joined: Bool) -> MenuBar {
        if ownItem { return .ownItem }
        return clock && joined ? .withClock : .off
    }

    static func panel(ownTab: Bool, joined: Bool) -> Panel {
        if ownTab { return .ownTab }
        return joined ? .withToday : .off
    }

    static func menuBar(in defaults: UserDefaults = .standard) -> MenuBar {
        menuBar(ownItem: defaults.bool(forKey: DefaultsKey.menuBarWeatherEnabled),
                clock: defaults.bool(forKey: DefaultsKey.menuBarClockEnabled),
                joined: defaults.bool(forKey: DefaultsKey.menuBarClockShowsWeather))
    }

    static func panel(in defaults: UserDefaults = .standard) -> Panel {
        panel(ownTab: defaults.bool(forKey: DefaultsKey.panelShowWeather),
              joined: defaults.bool(forKey: DefaultsKey.panelTodayShowsWeather))
    }

    /// Choosing one place leaves the other, so taking the weather out of the
    /// clock and then removing its item doesn't put it back in the clock.
    static func setMenuBar(_ placement: MenuBar, in defaults: UserDefaults = .standard) {
        defaults.set(placement == .ownItem, forKey: DefaultsKey.menuBarWeatherEnabled)
        defaults.set(placement == .withClock, forKey: DefaultsKey.menuBarClockShowsWeather)
    }

    static func setPanel(_ placement: Panel, in defaults: UserDefaults = .standard) {
        defaults.set(placement == .ownTab, forKey: DefaultsKey.panelShowWeather)
        defaults.set(placement == .withToday, forKey: DefaultsKey.panelTodayShowsWeather)
    }

    /// Whether the clock's own dropdown carries the forecast: when it is
    /// wanted there, and the weather has no menu bar item with one.
    static func clockDropdownShowsForecast(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: DefaultsKey.todayShowsWeather) && menuBar(in: defaults) != .ownItem
    }

    /// The weather used to be part of Today and of the clock. Before defaults
    /// are registered, save once where it belongs now. The Weather tab opens
    /// for whoever saw the weather on the Today tab; someone who hid Today or
    /// its weather gets no new tab, and keeps the reading exactly where it
    /// was. A clock in use keeps its weather, and any other clock starts
    /// without. Importing an older backup clears these keys, so it settles
    /// them again from that backup.
    static func migrate(in defaults: UserDefaults) {
        let showedToday = defaults.object(forKey: DefaultsKey.panelShowToday) as? Bool ?? true
        let showedWeather = defaults.object(forKey: DefaultsKey.todayShowsWeather) as? Bool ?? true
        if defaults.object(forKey: DefaultsKey.panelShowWeather) == nil {
            defaults.set(showedToday && showedWeather, forKey: DefaultsKey.panelShowWeather)
            if defaults.object(forKey: DefaultsKey.panelTodayShowsWeather) == nil {
                defaults.set(!showedToday && showedWeather, forKey: DefaultsKey.panelTodayShowsWeather)
            }
        }
        if defaults.object(forKey: DefaultsKey.menuBarClockShowsWeather) == nil {
            defaults.set(defaults.bool(forKey: DefaultsKey.menuBarClockEnabled),
                         forKey: DefaultsKey.menuBarClockShowsWeather)
        }
    }

    /// The Overview's rows keep their fixed order, but the weather's follows
    /// the tabs: ahead of Today's when its tab is.
    static func weatherLeadsToday(order: [String]) -> Bool {
        guard let weather = order.firstIndex(of: "weather"), let today = order.firstIndex(of: "today") else { return false }
        return weather < today
    }
}
