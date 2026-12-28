// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Pure rules behind the clock item and the Today dropdown: the clock's
/// format, the month grid, world clocks and meeting links.
enum ClockCalendarSupport {
    // MARK: Clock format

    struct FormatPreset: Equatable {
        let id: String
        let title: String
        let pattern: String
    }

    /// Patterns use `DateFormatter` syntax (Unicode TR35).
    static var presets: [FormatPreset] { presets(locale: .current) }

    static func presets(locale: Locale) -> [FormatPreset] {
        let candidates = [
            FormatPreset(id: "dayTime", title: "Thu Nov 26 9:41 AM", pattern: localePattern("EEEMMMdjmm", locale: locale)),
            FormatPreset(id: "time", title: "9:41 AM", pattern: localePattern("jmm", locale: locale)),
            FormatPreset(id: "timeSeconds", title: "9:41:07 AM", pattern: localePattern("jmmss", locale: locale)),
            FormatPreset(id: "dayTime12", title: "Thu Nov 26  9:41 AM", pattern: "EEE MMM d  h:mm a"),
            FormatPreset(id: "dayTime24", title: "Thu 26 Nov  9:41", pattern: "EEE d MMM  H:mm"),
            FormatPreset(id: "time12", title: "9:41 AM", pattern: "h:mm a"),
            FormatPreset(id: "time24", title: "9:41", pattern: "H:mm"),
            FormatPreset(id: "dateOnly", title: "Thu 26", pattern: localePattern("EEEd", locale: locale)),
            FormatPreset(id: "iso", title: "2026-11-26 09:41", pattern: "yyyy-MM-dd HH:mm"),
            FormatPreset(id: "week", title: "W48 Thu 9:41 AM", pattern: "'W'w EEE " + localePattern("jmm", locale: locale)),
        ]
        // Two presets can spell the same pattern in some regions; the picker
        // is keyed by pattern, so keep the first.
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.pattern).inserted }
    }

    /// The clock a fresh install shows: weekday, date and time the way the region writes them ("Thu
    /// Nov 26 9:41 AM" in the US), without the commas a menu bar has no room for.
    static var defaultPattern: String { localePattern("EEEMMMdjmm", locale: .current) }

    /// A skeleton ("jmm") resolved for `locale`: "h:mm a" in the US, "HH:mm"
    /// in most of Europe, and whatever the 12/24-hour setting forces.
    static func localePattern(_ template: String, locale: Locale) -> String {
        let pattern = DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: locale) ?? template
        return pattern.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    static let maxPatternLength = 64

    /// A usable pattern: trimmed, bounded, never empty.
    static func sanitizedPattern(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .newlines)
        guard !trimmed.trimmingCharacters(in: .whitespaces).isEmpty else { return defaultPattern }
        return String(trimmed.prefix(maxPatternLength))
    }

    /// Whether the pattern shows seconds, so the clock ticks every second
    /// instead of on the minute.
    static func showsSeconds(_ pattern: String) -> Bool {
        unquoted(pattern).contains { "sSA".contains($0) }
    }

    /// The pattern with quoted literals removed.
    static func unquoted(_ pattern: String) -> String {
        var out = ""
        var inQuote = false
        for character in pattern {
            if character == "'" { inQuote.toggle(); continue }
            if !inQuote { out.append(character) }
        }
        return out
    }

    /// When the clock text next changes.
    static func nextTick(after date: Date, showsSeconds: Bool, calendar: Calendar = .current) -> Date {
        let unit: Calendar.Component = showsSeconds ? .second : .minute
        let start = calendar.dateInterval(of: unit, for: date)?.start ?? date
        return calendar.date(byAdding: unit, value: 1, to: start) ?? date.addingTimeInterval(showsSeconds ? 1 : 60)
    }

    // MARK: Month grid

    /// Six full weeks covering `month`, starting on the calendar's first weekday.
    static func monthGrid(for month: Date, calendar: Calendar = .current) -> [Date] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let first = interval.start
        let weekday = calendar.component(.weekday, from: first)
        let lead = (weekday - calendar.firstWeekday + 7) % 7
        guard let gridStart = calendar.date(byAdding: .day, value: -lead, to: first) else { return [] }
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: gridStart) }
    }

    /// The grid contains day starts. An event ending exactly at midnight leaves that day free.
    static func eventDays(from start: Date, to end: Date, in grid: [Date], calendar: Calendar) -> [Date] {
        guard end >= start else { return [] }
        let first = calendar.startOfDay(for: start)
        return grid.filter { $0 >= first && ($0 < end || $0 == first) }
    }

    /// Week number of a row start: ISO 8601 when asked, else the locale's rule.
    static func weekNumber(of date: Date, iso: Bool, calendar: Calendar = .current) -> Int {
        if iso {
            var isoCalendar = Calendar(identifier: .iso8601)
            isoCalendar.timeZone = calendar.timeZone
            // The ISO week of a row is the week of its Thursday.
            let thursday = isoCalendar.date(byAdding: .day, value: 3,
                                            to: isoCalendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date) ?? date
            return isoCalendar.component(.weekOfYear, from: thursday)
        }
        return calendar.component(.weekOfYear, from: date)
    }

    /// Short weekday symbols in the order the grid draws them.
    static func weekdaySymbols(calendar: Calendar = .current) -> [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }

    // MARK: World clocks

    struct WorldClock: Equatable, Identifiable {
        let label: String
        let identifier: String
        var id: String { identifier + "|" + label }
    }

    /// Stored as `Label=Area/City` lines.
    static func decodeWorldClocks(_ raw: String?) -> [WorldClock] {
        var seen = Set<String>()
        return (raw ?? "").split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            let identifier = parts.count == 2 ? parts[1] : parts[0]
            guard !identifier.isEmpty, TimeZone(identifier: identifier) != nil else { return nil }
            let label = parts.count == 2 && !parts[0].isEmpty ? parts[0] : cityName(identifier)
            let clock = WorldClock(label: label, identifier: identifier)
            return seen.insert(clock.id).inserted ? clock : nil
        }
    }

    static func encodeWorldClocks(_ clocks: [WorldClock]) -> String {
        clocks.map { "\($0.label)=\($0.identifier)" }.joined(separator: "\n")
    }

    static func cityName(_ identifier: String) -> String {
        (identifier.split(separator: "/").last.map(String.init) ?? identifier)
            .replacingOccurrences(of: "_", with: " ")
    }

    /// "+5h", "−3:30", "same time".
    static func offsetText(of zone: TimeZone, relativeTo local: TimeZone, at date: Date) -> String {
        let seconds = zone.secondsFromGMT(for: date) - local.secondsFromGMT(for: date)
        guard seconds != 0 else { return "same time" }
        let sign = seconds > 0 ? "+" : "−"
        let minutes = abs(seconds) / 60
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(sign)\(hours)h" : "\(sign)\(hours):\(String(format: "%02d", rest))"
    }

    /// Whether it is night in that zone (for the moon/sun glyph).
    static func isNight(in zone: TimeZone, at date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let hour = calendar.component(.hour, from: date)
        return hour < 7 || hour >= 19
    }

    /// Time-zone identifiers that match a typed city or zone name.
    static func searchTimeZones(_ query: String, limit: Int = 8) -> [String] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: " ", with: "_")
        guard needle.count >= 2 else { return [] }
        let all = TimeZone.knownTimeZoneIdentifiers
        let starts = all.filter { cityName($0).lowercased().replacingOccurrences(of: " ", with: "_").hasPrefix(needle) }
        let contains = all.filter { $0.lowercased().contains(needle) && !starts.contains($0) }
        let abbreviations = TimeZone.abbreviationDictionary
            .filter { $0.key.lowercased() == needle }.map(\.value)
        return Array((starts + contains + abbreviations).prefix(limit))
    }

    // MARK: Meeting links

    enum MeetingService: String, Equatable {
        case zoom, meet, teams, webex, facetime, slack, around, whereby, other

        var title: String {
            switch self {
            case .zoom: return "Zoom"
            case .meet: return "Google Meet"
            case .teams: return "Teams"
            case .webex: return "Webex"
            case .facetime: return "FaceTime"
            case .slack: return "Slack Huddle"
            case .around: return "Around"
            case .whereby: return "Whereby"
            case .other: return "Meeting"
            }
        }
    }

    struct MeetingLink: Equatable {
        let service: MeetingService
        let url: URL
    }

    /// The first video-call link in an event's URL, location or notes, in that
    /// order. Zoom links are rewritten to open the Zoom app directly.
    static func meetingLink(url: String?, location: String?, notes: String?) -> MeetingLink? {
        for text in [url, location, notes] {
            guard let text, !text.isEmpty else { continue }
            for candidate in links(in: text) {
                if let service = service(for: candidate) {
                    return MeetingLink(service: service, url: preferredURL(candidate, service: service))
                }
            }
        }
        return nil
    }

    static func links(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap(\.url)
    }

    static func service(for url: URL) -> MeetingService? {
        let host = (url.host ?? "").lowercased()
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "zoommtg" || host.hasSuffix("zoom.us") && url.path.contains("/j/") { return .zoom }
        if host == "meet.google.com" { return .meet }
        if host.hasSuffix("teams.microsoft.com") || host.hasSuffix("teams.live.com") { return .teams }
        if host.hasSuffix("webex.com") { return .webex }
        if scheme == "facetime" || host == "facetime.apple.com" { return .facetime }
        if host.hasSuffix("slack.com") && url.path.contains("huddle") { return .slack }
        if host == "around.co" { return .around }
        if host.hasSuffix("whereby.com") { return .whereby }
        return nil
    }

    static func preferredURL(_ url: URL, service: MeetingService) -> URL {
        guard service == .zoom, url.scheme?.hasPrefix("http") == true,
              let host = url.host,
              let id = url.path.components(separatedBy: "/j/").last?.split(separator: "/").first,
              !id.isEmpty else { return url }
        var components = URLComponents()
        components.scheme = "zoommtg"
        components.host = host
        components.path = "/join"
        var items = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: String(id))]
        if let pwd = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "pwd" })?.value {
            items.append(URLQueryItem(name: "pwd", value: pwd))
        }
        components.queryItems = items
        return components.url ?? url
    }

    // MARK: Agenda

    /// What an event needs to be placed in the agenda.
    protocol AgendaEvent {
        var start: Date { get }
        var end: Date { get }
        var allDay: Bool { get }
    }

    /// Up next: what is on or coming, soonest first. All-day events already under way come apart, to
    /// share one row, so they never push out an appointment.
    static func upNext<Event: AgendaEvent>(_ events: [Event], now: Date, rows: Int = 4) -> (next: [Event], allDay: [Event]) {
        let left = events.filter { $0.end > now }.sorted { $0.start < $1.start }
        let allDay = left.filter { $0.allDay && $0.start <= now }
        let next = left.filter { !($0.allDay && $0.start <= now) }
        return (Array(next.prefix(allDay.isEmpty ? rows : rows - 1)), allDay)
    }

    /// "9:00 AM–10:00 AM", "Tomorrow All day", "Until Sun". `namesDay` is off under a day's own title.
    static func agendaTime(_ event: some AgendaEvent, now: Date, namesDay: Bool, calendar: Calendar = .current) -> String {
        func name(_ day: Date) -> String { day.formatted(.dateTime.weekday(.abbreviated)) }
        let started = event.start <= now
        // An all-day event's end can be the midnight after it.
        let lastDay = event.end.addingTimeInterval(-1)
        if namesDay, event.allDay, started, !calendar.isDate(lastDay, inSameDayAs: now) {
            let far = (calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: lastDay).day ?? 0) > 6
            return "Until " + (far ? lastDay.formatted(.dateTime.month(.abbreviated).day()) : name(lastDay))
        }
        var day = ""
        if namesDay, !started, !calendar.isDate(event.start, inSameDayAs: now) {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
            day = (calendar.isDate(event.start, inSameDayAs: tomorrow) ? "Tomorrow" : name(event.start)) + " "
        }
        if event.allDay { return day + "All day" }
        return day + event.start.formatted(date: .omitted, time: .shortened)
            + "–" + event.end.formatted(date: .omitted, time: .shortened)
    }

    /// "now", "in 5 min", "in 1 h 20 min", or nil past an hour and a half.
    static func startsInText(start: Date, end: Date, now: Date) -> String? {
        if start <= now && end > now { return "now" }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0, minutes <= 90 else { return nil }
        if minutes < 60 { return "in \(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "in 1 h" : "in 1 h \(rest) min"
    }
}
