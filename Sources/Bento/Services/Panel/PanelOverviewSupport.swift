// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento: refine — Wi-Fi signal strength as the bars Apple's own Wi-Fi item
/// draws, shared by the panel's Overview and the menu bar metric.
enum WiFiSignalSupport {
    /// The link state the menu bar and the Overview show.
    enum State: Equatable {
        /// The radio is off.
        case off
        /// On, but not joined to a network.
        case disconnected
        /// Joined; `bars` 1...3.
        case connected(bars: Int)
    }

    /// 1–3 bars from RSSI, using Apple's rough thresholds: −60 dBm and
    /// above is full, down to −70 two bars, anything weaker one.
    static func bars(rssi: Int) -> Int {
        if rssi >= -60 { return 3 }
        if rssi >= -70 { return 2 }
        return 1
    }

    /// `rssi` is CoreWLAN's `rssiValue()`, 0 while not associated.
    static func state(powered: Bool, rssi: Int?) -> State {
        guard powered else { return .off }
        guard let rssi, rssi < 0 else { return .disconnected }
        return .connected(bars: bars(rssi: rssi))
    }

    static func quality(bars: Int) -> String {
        switch bars {
        case 3: return "Strong"
        case 2: return "Good"
        default: return "Weak"
        }
    }

    /// The SF Symbol and its variable value (fill of the arcs) for a state.
    static func symbol(for state: State) -> (name: String, value: Double?) {
        switch state {
        case .off: return ("wifi.slash", nil)
        case .disconnected: return ("wifi.exclamationmark", nil)
        case .connected(let bars): return ("wifi", Double(bars) / 3)
        }
    }
}

/// Bento: refine — the one-line summaries the panel's Overview tab shows.
/// Pure text decisions so they can be tested; every input that is missing
/// simply drops its part (an unavailable reading is never an error).
enum PanelOverviewSupport {
    // MARK: Calendar

    struct EventTimes: Equatable {
        let start: Date
        let end: Date
        let allDay: Bool
    }

    /// The event the Overview leads with: the timed event in progress, else
    /// the next one starting within `horizon`. All-day events never lead.
    static func upcomingIndex(_ events: [EventTimes], now: Date, horizon: TimeInterval = 24 * 3600) -> Int? {
        let candidates = events.indices.filter {
            !events[$0].allDay && events[$0].end > now && events[$0].start < now.addingTimeInterval(horizon)
        }
        return candidates.min { events[$0].start < events[$1].start }
    }

    /// "Now", "in 12 min", "10:30" or "Tomorrow 9:00".
    static func eventWhen(start: Date, end: Date, now: Date, calendar: Calendar = .current,
                          locale: Locale = .current) -> String {
        if start <= now { return "Now" }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 45 { return "in \(minutes) min" }
        let time = start.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        return calendar.isDate(start, inSameDayAs: now) ? time : "Tomorrow \(time)"
    }

    // MARK: Battery

    struct Battery: Equatable {
        var percent: Int?
        var charging = false
        var onPower = false
        var timeRemaining: TimeInterval?
        /// The charge limit while Bento's charge control holds the battery.
        var limit: Int?
    }

    static func batteryLine(_ battery: Battery) -> String? {
        guard let percent = battery.percent else { return nil }
        var parts = ["\(percent)%"]
        if battery.charging {
            parts.append("Charging")
        } else if battery.onPower {
            parts.append(battery.limit.map { percent >= $0 - 1 ? "Held at \($0)% limit" : "On power" } ?? "On power")
        } else if let remaining = battery.timeRemaining, remaining > 0, remaining < 48 * 3600 {
            parts.append(duration(remaining) + " left")
        } else {
            parts.append("On battery")
        }
        if battery.charging, let limit = battery.limit { parts.append("limit \(limit)%") }
        return parts.joined(separator: " · ")
    }

    /// "3:05" style hours and minutes, or "42 min" under an hour.
    static func duration(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int((interval / 60).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    // MARK: Wi-Fi

    /// Bento: final — the network's name, how good the link is and, when
    /// known, the signal in dBm ("Home · Strong · −52 dBm").
    static func wifiLine(state: WiFiSignalSupport.State, ssid: String?, rssi: Int? = nil) -> String {
        switch state {
        case .off: return "Wi-Fi off"
        case .disconnected: return "Not connected"
        case .connected(let bars):
            let signal = rssi.flatMap { $0 < 0 ? "\u{2212}\(-$0) dBm" : nil }
            return [ssid, WiFiSignalSupport.quality(bars: bars), signal].compactMap { $0 }.joined(separator: " · ")
        }
    }

    // MARK: Bluetooth

    struct Accessory: Equatable {
        let name: String
        let percent: Int?
    }

    /// Connected devices, battery first-class: "AirPods Pro 80% · MX Master 3 55%".
    /// Nil when nothing is connected (the row then says so itself).
    static func bluetoothLine(_ devices: [Accessory], limit: Int = 3) -> String? {
        guard !devices.isEmpty else { return nil }
        var parts = devices.prefix(limit).map { device in
            device.percent.map { "\(device.name) \($0)%" } ?? device.name
        }
        if devices.count > limit { parts.append("+\(devices.count - limit)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Sound

    static func soundLine(device: String?, volume: Double?, muted: Bool?) -> String? {
        var parts: [String] = []
        if let device, !device.isEmpty { parts.append(device) }
        if muted == true {
            parts.append("Muted")
        } else if let volume, volume.isFinite {
            parts.append("\(Int((min(max(volume, 0), 1) * 100).rounded()))%")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func nowPlayingLine(title: String?, artist: String?) -> String? {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }
        let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return artist.isEmpty ? title : "\(title) — \(artist)"
    }

    /// Bento: notes — "54° · Partly cloudy · 58° / 41°".
    static func weatherLine(_ snapshot: WeatherSnapshot, now: Date) -> String {
        var parts = [WeatherSupport.temperatureText(snapshot.current.temperature),
                     WeatherSupport.description(code: snapshot.current.weatherCode)]
        if let today = snapshot.today(at: now) {
            parts.append("\(WeatherSupport.temperatureText(today.high)) / \(WeatherSupport.temperatureText(today.low))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Focus and Keep Awake

    static func focusLine(sessionText: String?, intention: String?) -> String {
        let intention = intention?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let state = sessionText ?? "Not focusing"
        return intention.isEmpty ? state : "\(state) · \(intention)"
    }

    static func keepAwakeLine(active: Bool, until: Date?, now: Date, locale: Locale = .current) -> String {
        guard active else { return "Off" }
        guard let until, until > now else { return "On" }
        return "On until " + until.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }
}

/// Bento: refine — how the panel's tabs group in the labeled navigation.
/// Groups keep the person's tab order: a group sits where its first tab
/// does, and tabs inside it keep their relative order.
enum PanelNavigationSupport {
    enum Group: Int, CaseIterable {
        case glance, connections, monitor, tools
    }

    static func group(for rawValue: String) -> Group {
        switch rawValue {
        case "overview", "today", "weather", "focus", "keepAwake": return .glance
        case "power", "wifi", "bluetooth", "mixer", "brightness": return .connections
        case "system", "network", "disk", "fanControl": return .monitor
        default: return .tools
        }
    }

    /// `ordered` raw values in the person's order → rows of raw values.
    static func groups(_ ordered: [String]) -> [[String]] {
        var buckets: [Group: [String]] = [:]
        var firstSeen: [Group] = []
        for id in ordered {
            let group = group(for: id)
            if buckets[group] == nil { firstSeen.append(group) }
            buckets[group, default: []].append(id)
        }
        return firstSeen.compactMap { buckets[$0] }
    }

    /// Columns per row for a navigation `width`: labels stay legible at
    /// ≥ 84 pt a chip, so 4 across the 368 pt panel.
    static func columns(width: Double, minimumChip: Double = 84, spacing: Double = 3) -> Int {
        max(2, Int((width + spacing) / (minimumChip + spacing)))
    }

    /// The navigation as drawn: the tabs in group order, in as few rows as
    /// `maxColumns` allows. Rows never differ by more than one tab, and each
    /// fills the width, so no tab list leaves a ragged edge. Where the longer
    /// rows go is chosen to end as many rows as possible between two groups.
    static func rows(_ ordered: [String], maxColumns: Int) -> [[String]] {
        let tabs = groups(ordered).flatMap { $0 }
        guard !tabs.isEmpty else { return [] }
        let maxColumns = max(1, maxColumns)
        let count = (tabs.count + maxColumns - 1) / maxColumns
        let short = tabs.count / count

        func arrange(from start: Int, rows: Int, longer: Int) -> (kept: Int, lengths: [Int]) {
            guard rows > 0 else { return (0, []) }
            var best: (kept: Int, lengths: [Int])?
            // Longer rows first, so they lead when the groups don't decide.
            for extra in [1, 0] where extra <= longer && longer - extra <= rows - 1 {
                let end = start + short + extra
                let rest = arrange(from: end, rows: rows - 1, longer: longer - extra)
                let endsGroup = end < tabs.count && group(for: tabs[end - 1]) != group(for: tabs[end])
                let kept = rest.kept + (endsGroup ? 1 : 0)
                if kept > best?.kept ?? -1 { best = (kept, [short + extra] + rest.lengths) }
            }
            return best ?? (0, [])
        }

        var start = 0
        return arrange(from: 0, rows: count, longer: tabs.count % count).lengths.map { length in
            defer { start += length }
            return Array(tabs[start..<start + length])
        }
    }
}
