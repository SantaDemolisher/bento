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
        func finish(city: String?, error: Error? = nil) {
            let data = city.map { Data(#"{"results":[{"name":"\#($0)","latitude":1,"longitude":2}]}"#.utf8) }
            completion(data, nil, error)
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
        var retryDelay = WeatherSupport.retryAfterFailure
        func requestCurrentLocation() {}
        var forceNextFetch = false
        enum AppFeature {
            static var menuBarClock: AppFeature { .clock }
            case clock
            var isAvailable: Bool { true }
        }
        var viewers: Set<UUID> = []
        var savedLocation: WeatherLocation? {
            get { UserDefaults.standard.data(forKey: DefaultsKey.weatherLocation).flatMap { try? JSONDecoder().decode(WeatherLocation.self, from: $0) } }
            set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: DefaultsKey.weatherLocation) }
        }
        var timeZone = "America/New_York"
        var forecasts: [WeatherLocation] = []
        var status: Status = .idle
        func fetch(_ location: WeatherLocation, force: Bool) { forecasts.append(location) }
    }

    static func run(_ suite: TestSuite) {
        defer { Weather.UserDefaults.standard.removePersistentDomain(forName: domain) }
        let defaults = Weather.UserDefaults.standard
        defaults.set(true, forKey: DefaultsKey.menuBarClockShowsWeather)
        let weather = Weather()
        suite.expect(!weather.isWanted, "without an open surface or a menu bar item no forecast is requested")
        let panel = UUID(), island = UUID()
        weather.viewers.insert(panel)
        suite.expect(weather.isWanted, "opening the first surface with the weather asks for it")
        weather.viewers.insert(island)
        weather.viewers.remove(panel)
        suite.expect(weather.isWanted, "closing one surface keeps weather alive on the other")
        weather.viewers.remove(island)
        suite.expect(!weather.isWanted, "closing the last surface stops it")
        defaults.set(true, forKey: DefaultsKey.menuBarClockEnabled)
        suite.expect(weather.isWanted, "a clock with the weather joined to it keeps it current")
        WeatherPlacement.setMenuBar(.ownItem, in: defaults)
        suite.expect(weather.isWanted, "so does the weather's own item")
        defaults.set(false, forKey: DefaultsKey.menuBarClockEnabled)
        suite.expect(weather.isWanted, "its own item doesn't need the clock")
        defaults.set(true, forKey: DefaultsKey.menuBarClockEnabled)
        WeatherPlacement.setMenuBar(.off, in: defaults)
        suite.expect(!weather.isWanted, "a clock without weather does not request a forecast")
        defaults.set(false, forKey: DefaultsKey.menuBarClockEnabled)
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
        automatic.viewers.insert(panel)
        automatic.guessLocationFromTimeZone(force: false)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 1 && automatic.status == .loading, "one automatic lookup remains in progress")
        automatic.session.tasks.first?.finish(city: nil)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 1, "a failed automatic lookup backs off")
        automatic.lastFailure = Date().addingTimeInterval(-WeatherSupport.retryAfterFailure - 1)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 2, "a transient failure can recover without restarting Bento")
        automatic.session.tasks.last?.finish(city: nil)
        automatic.networkReturned()
        suite.expect(automatic.session.tasks.count == 2, "a server that failed isn't asked again because the network changed")
        automatic.lastFailure = nil
        automatic.guessLocationFromTimeZone(force: false)
        automatic.session.tasks.last?.finish(city: nil, error: URLError(.notConnectedToInternet))
        automatic.networkReturned()
        suite.expect(automatic.session.tasks.count == 4, "weather that failed without a connection comes back with it")
        automatic.viewers.remove(panel)
        automatic.session.tasks.last?.finish(city: "New York")
        suite.expect(automatic.forecasts.isEmpty && Weather.UserDefaults.standard.data(forKey: DefaultsKey.weatherLocation) == nil,
                     "closing the last weather surface while the city is in flight prevents a forecast and preference write")

        // Saved before guesses were marked, by the time zone's own city.
        let home = WeatherLocation(name: "New York, United States", latitude: 40.71, longitude: -74.01, timeZone: "America/New_York")
        let trip = Weather()
        trip.viewers.insert(panel)
        trip.savedLocation = home
        trip.refresh()
        suite.expect(trip.session.tasks.isEmpty && trip.forecasts == [home], "at home the guessed city keeps its forecast")
        trip.timeZone = "America/Los_Angeles"
        trip.refresh()
        trip.session.tasks.last?.finish(city: nil)
        suite.expect(trip.savedLocation == home && trip.forecasts == [home, home], "a city that can't be found leaves the last one")
        trip.refresh()
        trip.session.tasks.last?.finish(city: "Los Angeles")
        trip.refresh()
        suite.expect(trip.session.tasks.count == 2 && trip.forecasts.suffix(2).map(\.name) == ["Los Angeles", "Los Angeles"],
                     "in another time zone the guess follows, once")
        trip.setLocation(home)
        trip.timeZone = "Europe/London"
        trip.refresh()
        suite.expect(trip.session.tasks.count == 2 && trip.savedLocation == home, "a chosen city stays through any trip")
        let abroad = Weather()
        defaults.removeObject(forKey: DefaultsKey.weatherLocationGuessedZone)
        abroad.viewers.insert(panel)
        abroad.timeZone = "Europe/London"
        abroad.refresh()
        suite.expect(abroad.session.tasks.isEmpty && abroad.savedLocation == home,
                     "a city from another time zone saved before that counts as chosen")
    }
}
