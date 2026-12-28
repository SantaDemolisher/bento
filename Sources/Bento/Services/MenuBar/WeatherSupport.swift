// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Weather from Open-Meteo (https://open-meteo.com): free, no API key, no account.
struct WeatherLocation: Codable, Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
    var timeZone: String?
}

struct WeatherSnapshot: Codable, Equatable {
    struct Current: Codable, Equatable {
        var temperature: Double
        var apparentTemperature: Double
        var weatherCode: Int
        var isDay: Bool
        var windSpeed: Double
        var humidity: Double?
    }

    struct Hour: Codable, Equatable {
        var time: Date
        var temperature: Double
        var weatherCode: Int
        var precipitationProbability: Double?
        var isDay: Bool
    }

    struct Day: Codable, Equatable {
        var date: Date
        var weatherCode: Int
        var high: Double
        var low: Double
        var precipitationProbability: Double?
        var sunrise: Date?
        var sunset: Date?
    }

    var location: WeatherLocation
    var fetchedAt: Date
    var current: Current
    var hours: [Hour]
    var days: [Day]
    var usesFahrenheit: Bool

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = location.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        return calendar
    }

    func today(at now: Date) -> Day? {
        days.first { calendar.isDate($0.date, inSameDayAs: now) }
    }
}

enum WeatherSupport {
    static let forecastHost = "https://api.open-meteo.com/v1/forecast"
    static let geocodingHost = "https://geocoding-api.open-meteo.com/v1/search"

    /// A reading younger than this is shown without asking again.
    static let freshFor: TimeInterval = 30 * 60
    /// Older than this, a cached reading is no longer shown at all.
    static let usableFor: TimeInterval = 6 * 60 * 60
    /// After a failed request, wait at least this long before the next try.
    static let retryAfterFailure: TimeInterval = 10 * 60
    /// The same when there was no connection, as in the first seconds after waking.
    static let retryWhenOffline: TimeInterval = 15

    /// Coordinates are rounded to ~1 km before they leave the Mac.
    static func rounded(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    static func forecastURL(for location: WeatherLocation, fahrenheit: Bool) -> URL? {
        var components = URLComponents(string: forecastHost)
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(rounded(location.latitude))),
            URLQueryItem(name: "longitude", value: String(rounded(location.longitude))),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,relative_humidity_2m"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
            URLQueryItem(name: "forecast_days", value: "7"),
            URLQueryItem(name: "forecast_hours", value: "24"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
            URLQueryItem(name: "wind_speed_unit", value: fahrenheit ? "mph" : "kmh"),
        ]
        return components?.url
    }

    static func geocodingURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }
        var components = URLComponents(string: geocodingHost)
        components?.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: "6"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json"),
        ]
        return components?.url
    }

    /// Whether the locale reads temperatures in Fahrenheit.
    static func prefersFahrenheit(_ locale: Locale = .current) -> Bool {
        locale.measurementSystem == .us
    }

    // MARK: Decoding

    private struct ForecastResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let apparent_temperature: Double?
            let weather_code: Int
            let is_day: Int?
            let wind_speed_10m: Double?
            let relative_humidity_2m: Double?
        }
        struct Hourly: Decodable {
            let time: [Double]
            let temperature_2m: [Double?]
            let weather_code: [Int?]
            let precipitation_probability: [Double?]?
            let is_day: [Int?]?
        }
        struct Daily: Decodable {
            let time: [Double]
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
            let precipitation_probability_max: [Double?]?
            let sunrise: [Double?]?
            let sunset: [Double?]?
        }
        let current: Current
        let hourly: Hourly?
        let daily: Daily?
        let timezone: String?
    }

    static func decodeForecast(_ data: Data, location: WeatherLocation, fahrenheit: Bool, now: Date) -> WeatherSnapshot? {
        guard let response = try? JSONDecoder().decode(ForecastResponse.self, from: data) else { return nil }
        let c = response.current
        let current = WeatherSnapshot.Current(temperature: c.temperature_2m,
                                              apparentTemperature: c.apparent_temperature ?? c.temperature_2m,
                                              weatherCode: c.weather_code, isDay: (c.is_day ?? 1) == 1,
                                              windSpeed: c.wind_speed_10m ?? 0, humidity: c.relative_humidity_2m)
        var hours: [WeatherSnapshot.Hour] = []
        if let h = response.hourly {
            for index in h.time.indices {
                guard index < h.temperature_2m.count, let temperature = h.temperature_2m[index],
                      index < h.weather_code.count, let code = h.weather_code[index] else { continue }
                hours.append(WeatherSnapshot.Hour(time: Date(timeIntervalSince1970: h.time[index]),
                                                  temperature: temperature, weatherCode: code,
                                                  precipitationProbability: h.precipitation_probability?.weatherElement(at: index) ?? nil,
                                                  isDay: (h.is_day?.weatherElement(at: index) ?? 1) == 1))
            }
        }
        var days: [WeatherSnapshot.Day] = []
        if let d = response.daily {
            for index in d.time.indices {
                guard index < d.weather_code.count, let code = d.weather_code[index],
                      index < d.temperature_2m_max.count, let high = d.temperature_2m_max[index],
                      index < d.temperature_2m_min.count, let low = d.temperature_2m_min[index] else { continue }
                days.append(WeatherSnapshot.Day(date: Date(timeIntervalSince1970: d.time[index]), weatherCode: code,
                                                high: high, low: low,
                                                precipitationProbability: d.precipitation_probability_max?.weatherElement(at: index) ?? nil,
                                                sunrise: (d.sunrise?.weatherElement(at: index) ?? nil).map(Date.init(timeIntervalSince1970:)),
                                                sunset: (d.sunset?.weatherElement(at: index) ?? nil).map(Date.init(timeIntervalSince1970:))))
            }
        }
        var location = location
        if location.timeZone == nil { location.timeZone = response.timezone }
        return WeatherSnapshot(location: location, fetchedAt: now, current: current, hours: hours, days: days,
                               usesFahrenheit: fahrenheit)
    }

    private struct GeocodingResponse: Decodable {
        struct Result: Decodable {
            let name: String
            let latitude: Double
            let longitude: Double
            let country: String?
            let admin1: String?
            let timezone: String?
        }
        let results: [Result]?
    }

    static func decodeGeocoding(_ data: Data) -> [WeatherLocation] {
        guard let response = try? JSONDecoder().decode(GeocodingResponse.self, from: data) else { return [] }
        return (response.results ?? []).map { result in
            let detail = [result.admin1, result.country].compactMap { $0 }.filter { !$0.isEmpty && $0 != result.name }
            let name = ([result.name] + detail.prefix(1)).joined(separator: ", ")
            return WeatherLocation(name: name, latitude: result.latitude, longitude: result.longitude,
                                   timeZone: result.timezone)
        }
    }

    // MARK: Cache policy

    enum CacheVerdict: Equatable {
        /// Show the cached reading and do not ask.
        case fresh
        /// Show the cached reading and refresh in the background.
        case stale
        /// Nothing usable: ask now.
        case missing
    }

    static func verdict(for snapshot: WeatherSnapshot?, location: WeatherLocation?, fahrenheit: Bool,
                        now: Date) -> CacheVerdict {
        guard let snapshot, let location,
              abs(snapshot.location.latitude - location.latitude) < 0.05,
              abs(snapshot.location.longitude - location.longitude) < 0.05,
              snapshot.usesFahrenheit == fahrenheit else { return .missing }
        let age = now.timeIntervalSince(snapshot.fetchedAt)
        if age < 0 { return .stale }
        if age < freshFor { return .fresh }
        return age < usableFor ? .stale : .missing
    }

    /// Whether a city saved before Bento told guesses from choices is the time zone's own. Counted as a
    /// choice when it isn't where the Mac is now.
    static func looksGuessed(_ location: WeatherLocation, timeZone: String) -> Bool {
        location.timeZone == timeZone && location.name.hasPrefix(ClockCalendarSupport.cityName(timeZone))
    }

    /// The time zone's own city among the places that share its name: St. John's in Newfoundland isn't
    /// St Johns in Australia. An older zone name ("Asia/Calcutta") matches by its clock instead.
    static func guess(from places: [WeatherLocation], timeZone: String, now: Date = Date()) -> WeatherLocation? {
        let offset = TimeZone(identifier: timeZone)?.secondsFromGMT(for: now)
        return places.first { $0.timeZone == timeZone }
            ?? places.first { offset != nil && $0.timeZone.flatMap(TimeZone.init(identifier:))?.secondsFromGMT(for: now) == offset }
    }

    static func retryDelay(after error: Error?) -> TimeInterval {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .timedOut: return retryWhenOffline
        default: return retryAfterFailure
        }
    }

    static func mayRequest(lastFailure: Date?, retryDelay: TimeInterval, now: Date) -> Bool {
        guard let lastFailure else { return true }
        return now.timeIntervalSince(lastFailure) >= retryDelay
    }

    /// The next 12 hours from now, for the hourly strip.
    static func upcomingHours(_ snapshot: WeatherSnapshot, now: Date, count: Int = 12) -> [WeatherSnapshot.Hour] {
        let cutoff = now.addingTimeInterval(-3600)
        return Array(snapshot.hours.lazy.filter { $0.time > cutoff }.prefix(max(0, count)))
    }

    // MARK: Presentation

    /// WMO weather interpretation codes → SF Symbol (multicolour-friendly).
    /// Where a day's low and high fall on the scale of all the days shown, 0 to 1.
    static func range(of day: WeatherSnapshot.Day, among days: [WeatherSnapshot.Day]) -> ClosedRange<Double> {
        let low = days.map(\.low).min() ?? day.low, high = days.map(\.high).max() ?? day.high
        guard high > low, day.high >= day.low else { return 0...1 }
        func place(_ value: Double) -> Double { min(max((value - low) / (high - low), 0), 1) }
        return place(day.low)...place(day.high)
    }

    /// The next sunrise or sunset, today's or tomorrow's.
    static func nextSun(_ snapshot: WeatherSnapshot, now: Date) -> (rises: Bool, time: Date)? {
        snapshot.days.flatMap { day in
            [day.sunrise.map { (rises: true, time: $0) }, day.sunset.map { (rises: false, time: $0) }].compactMap { $0 }
        }
        .filter { $0.time > now }
        .min { $0.time < $1.time }
    }

    static func symbolName(code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1: return isDay ? "sun.min.fill" : "moon.fill"
        case 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61, 63: return isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 65: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77: return "cloud.snow.fill"
        case 80, 81: return "cloud.rain.fill"
        case 82: return "cloud.heavyrain.fill"
        case 85, 86: return "cloud.snow.fill"
        case 95: return "cloud.bolt.rain.fill"
        case 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func description(code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61: return "Light rain"
        case 63: return "Rain"
        case 65: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71: return "Light snow"
        case 73: return "Snow"
        case 75: return "Heavy snow"
        case 77: return "Snow grains"
        case 80, 81: return "Showers"
        case 82: return "Heavy showers"
        case 85, 86: return "Snow showers"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm, hail"
        default: return "Unknown"
        }
    }

    /// "12°" — no unit letter; the unit is chosen once in Settings.
    static func converted(_ snapshot: WeatherSnapshot, fahrenheit: Bool) -> WeatherSnapshot {
        guard snapshot.usesFahrenheit != fahrenheit else { return snapshot }
        let temperature: (Double) -> Double = fahrenheit ? { $0 * 9 / 5 + 32 } : { ($0 - 32) * 5 / 9 }
        let kmhPerMph = 1.609344
        var result = snapshot
        result.current.temperature = temperature(snapshot.current.temperature)
        result.current.apparentTemperature = temperature(snapshot.current.apparentTemperature)
        result.current.windSpeed = fahrenheit ? snapshot.current.windSpeed / kmhPerMph
            : snapshot.current.windSpeed * kmhPerMph
        result.hours = snapshot.hours.map { hour in
            var hour = hour
            hour.temperature = temperature(hour.temperature)
            return hour
        }
        result.days = snapshot.days.map { day in
            var day = day
            day.high = temperature(day.high)
            day.low = temperature(day.low)
            return day
        }
        result.usesFahrenheit = fahrenheit
        return result
    }

    static func temperatureText(_ value: Double) -> String {
        guard let rounded = Int(exactly: value.rounded()) else { return "—" }
        return "\(rounded)°"
    }
}

private extension Array {
    func weatherElement(at index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
