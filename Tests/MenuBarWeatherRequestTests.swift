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
        var isWanted = true
        var savedLocation: WeatherLocation?
        var forecasts: [WeatherLocation] = []
        var status: Status = .idle
        func fetch(_ location: WeatherLocation, force: Bool) { forecasts.append(location) }
    }

    static func run(_ suite: TestSuite) {
        defer { Weather.UserDefaults.standard.removePersistentDomain(forName: domain) }
        let weather = Weather()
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
        automatic.guessLocationFromTimeZone(force: false)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 1 && automatic.status == .loading, "one automatic lookup remains in progress")
        automatic.session.tasks.first?.finish(city: nil)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 1, "a failed automatic lookup backs off")
        automatic.lastFailure = Date().addingTimeInterval(-WeatherSupport.retryAfterFailure - 1)
        automatic.guessLocationFromTimeZone(force: false)
        suite.expect(automatic.session.tasks.count == 2, "a transient failure can recover without restarting Bento")
        automatic.isWanted = false
        automatic.session.tasks.last?.finish(city: "New York")
        suite.expect(automatic.forecasts.isEmpty && Weather.UserDefaults.standard.data(forKey: DefaultsKey.weatherLocation) == nil,
                     "disabling weather while the city is in flight prevents a forecast and preference write")
    }
}
