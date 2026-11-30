// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Runs the weather service's request methods with completions delivered in
/// a chosen order, including replies already queued when a task is cancelled.
enum MenuBarWeatherRequestTests {
    private static let domain = "com.sachinmitra.bento.tests.weather.\(UUID().uuidString)"

    final class Request {
        let completion: (Data?, URLResponse?, Error?) -> Void
        init(_ completion: @escaping (Data?, URLResponse?, Error?) -> Void) { self.completion = completion }
        func resume() {}
        func cancel() {}
        func finish(city: String?) {
            let data = city.map { Data(#"{"results":[{"name":"\#($0)","latitude":1,"longitude":2}]}"#.utf8) }
            completion(data, nil, nil)
        }
    }

    final class Session {
        var tasks: [Request] = []
        func dataTask(with url: URL, completionHandler: @escaping (Data?, URLResponse?, Error?) -> Void) -> Request {
            let request = Request(completionHandler)
            tasks.append(request)
            return request
        }
    }

    final class Weather {
        enum DispatchQueue {
            struct Queue { func async(_ work: () -> Void) { work() } }
            static let main = Queue()
        }
        enum UserDefaults {
            static let standard = Foundation.UserDefaults(suiteName: domain)!
        }
        enum Status { case idle, loading, needsLocation }

        let session = Session()
        var searchTask: Request?
        var searchGeneration = 0
        var searchResults: [WeatherLocation] = []
        var inFlight: Request?
        var requestGeneration = 0
        var lastFailure: Date?
        enum AppFeature {
            static var menuBarClock: AppFeature { .clock }
            case clock
            var isAvailable: Bool { true }
        }
        var todayWeatherViewers: Set<UUID> = []
        var savedLocation: WeatherLocation?
        var forecasts: [WeatherLocation] = []
        var status: Status = .idle
        func fetch(_ location: WeatherLocation, force: Bool) { forecasts.append(location) }
    }

    static func run(_ suite: TestSuite) {
        defer { Weather.UserDefaults.standard.removePersistentDomain(forName: domain) }
        let defaults = Weather.UserDefaults.standard
        defaults.set(true, forKey: DefaultsKey.todayShowsWeather)
        defaults.set(false, forKey: DefaultsKey.menuBarClockEnabled)
        defaults.set(true, forKey: DefaultsKey.menuBarClockShowsWeather)
        let weather = Weather()
        suite.expect(!weather.isWanted, "Today weather without an open surface or clock does not request a forecast")
        let panel = UUID(), island = UUID()
        weather.todayWeatherViewers.insert(panel)
        suite.expect(weather.isWanted, "opening the first Today surface enables weather")
        weather.todayWeatherViewers.insert(island)
        weather.todayWeatherViewers.remove(panel)
        suite.expect(weather.isWanted, "closing one surface keeps weather alive on the other")
        weather.todayWeatherViewers.remove(island)
        suite.expect(!weather.isWanted, "closing the last surface disables weather")
        defaults.set(false, forKey: DefaultsKey.todayShowsWeather)
        defaults.set(true, forKey: DefaultsKey.menuBarClockEnabled)
        suite.expect(weather.isWanted, "the status clock can show weather with Today weather off")
        defaults.set(false, forKey: DefaultsKey.menuBarClockShowsWeather)
        suite.expect(!weather.isWanted, "a status clock without weather does not request a forecast")
        defaults.set(false, forKey: DefaultsKey.menuBarClockEnabled)
        defaults.set(true, forKey: DefaultsKey.todayShowsWeather)
        weather.search("York")
        weather.search("Yorktown")
        let tasks = weather.session.tasks
        guard tasks.count == 2 else { suite.expect(false, "both city searches started"); return }
        tasks[1].finish(city: "Yorktown")
        tasks[0].finish(city: "York")
        suite.expect(weather.searchResults.map(\.name) == ["Yorktown"], "a slow previous query cannot replace the current city")
        weather.search("New")
        let pending = weather.session.tasks.last
        weather.search("")
        pending?.finish(city: "Newark")
        suite.expect(weather.searchResults.isEmpty, "clearing the search discards pending suggestions")

        let automatic = Weather()
        automatic.todayWeatherViewers.insert(panel)
        automatic.guessLocationFromTimeZone(force: false)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 1 && automatic.status == .loading, "one automatic lookup remains in progress")
        automatic.session.tasks.first?.finish(city: nil)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 1, "a failed automatic lookup backs off")
        automatic.lastFailure = Date().addingTimeInterval(-WeatherSupport.retryAfterFailure - 1)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 2, "a transient failure can recover without restarting Bento")
        defaults.set(false, forKey: DefaultsKey.todayShowsWeather)
        automatic.session.tasks.last?.finish(city: "New York")
        suite.expect(automatic.forecasts.isEmpty && Weather.UserDefaults.standard.data(forKey: DefaultsKey.weatherLocation) == nil,
                     "disabling weather while the city is in flight prevents a forecast and preference write")
    }
}
