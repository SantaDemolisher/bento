// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Turns a typed line like "Lunch with Sam tomorrow 1pm for 90m @ Cafe Luna" into an event draft.
struct QuickEventDraft: Equatable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String?
    /// Nothing was said about when; an event then takes the next full hour.
    var undated = false
}

enum QuickEventParser {
    static let defaultDuration: TimeInterval = 60 * 60

    private static let time = #"(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?"#
    private static let timeRange = time + #"\s*(?:-|–|to|until|till)\s*"# + time
    private static let clockTime = #"(\d{1,2}):(\d{2})\s*(am|pm|a|p)?"#
    private static let meridiemTime = #"(\d{1,2})\s*(am|pm|a|p)"#

    /// A reminder has no place or length, so "@" and "for 2 hours" stay in its title.
    static func parse(_ input: String, now: Date, calendar: Calendar = .current,
                      monthFirst: Bool = true, reminder: Bool = false) -> QuickEventDraft? {
        var text = " " + input.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        guard text.trimmingCharacters(in: .whitespaces).count > 0 else { return nil }

        var location: String?
        let emails = emailRanges(in: text)
        if !reminder, let at = text.indices.first(where: { i in
            text[i] == "@" && !emails.contains(where: { $0.contains(i) })
        }) {
            let place = text[text.index(after: at)...].trimmingCharacters(in: .whitespaces)
            location = place.isEmpty ? nil : place
            text = String(text[..<at]) + " "
        }

        var allDay = false
        if take(#"\ball[- ]day\b"#, from: &text) != nil { allDay = true }

        // Duration.
        var duration: TimeInterval?
        if !reminder, let match = take(#"\bfor\s+(\d+(?:\.\d+)?)\s*(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b"#, from: &text) {
            guard let value = Double(match[1]) else { return nil }
            let seconds = value * (match[2].hasPrefix("h") ? 3600 : 60)
            guard seconds > 0, seconds.isFinite else { return nil }
            duration = seconds
        }

        // "in 20 minutes", "in an hour and 15 min"
        var countdown: TimeInterval?
        if reminder, let match = take(#"\bin\s+(half\s+an|an?|\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)\b(?:\s+(?:and\s+)?(\d+)\s*(?:minutes?|mins?|m)\b)?"#, from: &text) {
            let count = match[1].hasPrefix("half") ? 0.5 : Double(match[1]) ?? 1
            let seconds = count * (match[2].hasPrefix("h") ? 3600 : 60) + (Double(match[3]) ?? 0) * 60
            guard seconds >= 60, seconds < 366 * 86_400 else { return nil }
            countdown = seconds
        }

        // Date.
        let today = calendar.startOfDay(for: now)
        var namesToday = false
        let tonight = take(#"\btonight\b"#, from: &text) != nil
        var day: Date?
        let month = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"#
        if take(#"\btoday\b"#, from: &text) != nil || tonight {
            day = today
        } else if take(#"\b(tomorrow|tmrw|tmr)\b"#, from: &text) != nil {
            day = calendar.date(byAdding: .day, value: 1, to: today)
        } else if let match = take(#"\bin\s+(\d+)\s+(day|days|week|weeks)\b"#, from: &text) {
            guard let count = Int(match[1]) else { return nil }
            day = calendar.date(byAdding: match[2].hasPrefix("w") ? .weekOfYear : .day, value: count, to: today)
        } else if let match = take(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#, from: &text) {
            let components = DateComponents(year: Int(match[1]), month: Int(match[2]), day: Int(match[3]))
            guard components.isValidDate(in: calendar) else { return nil }
            day = calendar.date(from: components)
        } else if let match = take(#"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#, from: &text,
                                   where: { !isFraction($0, monthFirst: monthFirst) }) {
            let a = Int(match[1]) ?? 1, b = Int(match[2]) ?? 1
            let (month, dayOfMonth) = monthFirst ? (a, b) : (b, a)
            day = resolve(month: month, day: dayOfMonth, year: match[3].isEmpty ? nil : Int(match[3]),
                          today: today, calendar: calendar)
            guard day != nil else { return nil }
        } else if let match = take(#"\b(?:on\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+"# + month + #"\b\.?"#, from: &text) {
            day = resolve(month: monthIndex(match[2]), day: Int(match[1]) ?? 1, year: nil, today: today, calendar: calendar)
            guard day != nil else { return nil }
        } else if let match = take(#"\b(?:on\s+)?"# + month + #"\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, from: &text) {
            day = resolve(month: monthIndex(match[1]), day: Int(match[2]) ?? 1, year: nil, today: today, calendar: calendar)
            guard day != nil else { return nil }
        } else if let match = take(#"\b(?:on\s+)?(next\s+)?(mon(?:day)?|tue(?:s(?:day)?)?|wed(?:s|nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b"#, from: &text) {
            let target = weekdayIndex(match[2])
            let current = calendar.component(.weekday, from: today)
            var ahead = (target - current + 7) % 7
            if reminder, ahead == 0, match[1].isEmpty { namesToday = true } else if ahead == 0 { ahead = 7 }
            if !match[1].isEmpty && ahead < 7 { ahead += 7 }
            day = calendar.date(byAdding: .day, value: ahead, to: today)
        }

        // Time or time range.
        var startMinutes: Int?
        var endMinutes: Int?
        // "pages 30-45" can't be a time, so it stays in the title. "9am-55pm"
        // is a mistyped time.
        if let match = take(#"\b(?:from\s+)?"# + timeRange + #"\b"#, from: &text, where: { groups in
            [2, 3, 5, 6].contains { !groups[$0].isEmpty }
                || [1, 4].allSatisfy { minutes(hour: groups[$0], minute: "", meridiem: "") != nil }
        }) {
            let endMeridiem = match[6]
            let startMeridiem = match[3].isEmpty ? endMeridiem : match[3]
            guard var s = minutes(hour: match[1], minute: match[2], meridiem: startMeridiem),
                  let e = minutes(hour: match[4], minute: match[5], meridiem: endMeridiem) else { return nil }
            if match[3].isEmpty && !endMeridiem.isEmpty && s > e {
                // "11-1pm" spans noon; "11-1am" spans midnight.
                s = (s + 12 * 60) % (24 * 60)
            }
            startMinutes = s
            endMinutes = endMeridiem.isEmpty && e <= s && e + 12 * 60 > s ? e + 12 * 60 : e
        } else if let match = take(#"\b(?:at\s+)?(noon|midnight|morning|afternoon|evening)\b"#, from: &text) {
            startMinutes = ["noon": 720, "midnight": 0, "morning": 540, "afternoon": 840,
                            "evening": 1080][match[1]]
        } else if let match = take(#"\b(?:at\s+)?"# + clockTime + #"\b"#, from: &text) {
            startMinutes = minutes(hour: match[1], minute: match[2], meridiem: match[3])
            guard startMinutes != nil else { return nil }
        } else if let match = take(#"\b(?:at\s+)?"# + meridiemTime + #"\b"#, from: &text) {
            startMinutes = minutes(hour: match[1], minute: "", meridiem: match[2])
            guard startMinutes != nil else { return nil }
        } else if let match = take(#"\bat\s+(\d{1,2})\b"#, from: &text, where: { (Int($0[1]) ?? 24) <= 23 }),
                  let hour = Int(match[1]) {
            // "at 3" means the afternoon for small hours, like people say it.
            startMinutes = (hour >= 1 && hour <= 7 ? hour + 12 : hour) * 60
        }
        if tonight && startMinutes == nil { startMinutes = 20 * 60 }

        let title = cleanTitle(text)
        guard !title.isEmpty else { return nil }

        if let countdown {
            let start = now.addingTimeInterval(countdown)
            return QuickEventDraft(title: title, start: start, end: start, allDay: false)
        }

        if startMinutes == nil && day == nil && !allDay {
            // Nothing said about when: the next full hour today.
            let next = calendar.nextDate(after: now, matching: DateComponents(minute: 0),
                                         matchingPolicy: .nextTime) ?? now
            return QuickEventDraft(title: title, start: next, end: next.addingTimeInterval(duration ?? defaultDuration),
                                   allDay: false, location: location, undated: true)
        }

        guard let startMinutes else {
            let start = day ?? today
            guard let days = Int(exactly: ((duration ?? 86_400) / 86_400).rounded(.up)) else { return nil }
            let end = calendar.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(86_400)
            return QuickEventDraft(title: title, start: start, end: end, allDay: true, location: location)
        }

        var baseDay = day ?? today
        func startTime(on day: Date) -> Date? {
            calendar.date(bySettingHour: startMinutes / 60, minute: startMinutes % 60, second: 0, of: day)
        }
        guard var start = startTime(on: baseDay) else { return nil }
        if namesToday, start <= now, let nextWeek = calendar.date(byAdding: .day, value: 7, to: baseDay),
           let later = startTime(on: nextWeek) {
            start = later
        }
        if day == nil && start < now.addingTimeInterval(reminder ? 0 : -3600) {
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: baseDay),
                  let tomorrowStart = startTime(on: tomorrow) else { return nil }
            baseDay = tomorrow
            start = tomorrowStart
        }
        var end: Date
        if let endMinutes {
            end = calendar.date(bySettingHour: (endMinutes / 60) % 24, minute: endMinutes % 60, second: 0, of: baseDay) ?? start
            if end <= start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end }
        } else {
            end = start.addingTimeInterval(duration ?? defaultDuration)
        }
        return QuickEventDraft(title: title, start: start, end: end, allDay: allDay, location: location)
    }

    // MARK: Helpers

    // When a numeric time and an email could start at the same position,
    // “9-11am@St.James” uses the same time grammar as the event itself.
    private static let timeOrEmail = try! NSRegularExpression(
        pattern: #"\b(?:"# + timeRange + "|" + clockTime + "|" + meridiemTime + #")@|"#
            + #"(?<email>[\w.%+'-]+@[\w-]+(?:\.[\w-]+)+)"#,
        options: .caseInsensitive)

    private static func emailRanges(in text: String) -> [Range<String.Index>] {
        guard text.contains("@") else { return [] }
        return timeOrEmail.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range(withName: "email"), in: text) }
    }

    /// Finds the first case-insensitive match, blanks it out of `text`, and returns its capture
    /// groups (index 0 is the whole match; missing groups are empty strings, everything
    /// lowercased).
    private static func isFraction(_ groups: [String], monthFirst: Bool) -> Bool {
        guard groups[3].isEmpty, let a = Int(groups[1]), let b = Int(groups[2]) else { return false }
        if monthFirst, a == 24, b == 7 { return true }
        return !((1...12).contains(a) && (1...31).contains(b)) && !((1...12).contains(b) && (1...31).contains(a))
    }

    private static func take(_ pattern: String, from text: inout String,
                             where accepts: ([String]) -> Bool = { _ in true }) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let protected = emailRanges(in: text)
        for match in regex.matches(in: text, range: range) {
            guard let whole = Range(match.range, in: text),
                  !protected.contains(where: { $0.overlaps(whole) }) else { continue }
            let groups = (0..<match.numberOfRanges).map { index -> String in
                guard let r = Range(match.range(at: index), in: text) else { return "" }
                return text[r].lowercased()
            }
            guard accepts(groups) else { continue }
            text.replaceSubrange(whole, with: " ")
            return groups
        }
        return nil
    }

    private static func minutes(hour: String, minute: String, meridiem: String) -> Int? {
        guard var h = Int(hour) else { return nil }
        let m = Int(minute) ?? 0
        guard m < 60 else { return nil }
        if meridiem.hasPrefix("p") {
            guard h >= 1 && h <= 12 else { return nil }
            if h != 12 { h += 12 }
        } else if meridiem.hasPrefix("a") {
            guard h >= 1 && h <= 12 else { return nil }
            if h == 12 { h = 0 }
        }
        guard h < 24 else { return nil }
        return h * 60 + m
    }

    private static func monthIndex(_ name: String) -> Int {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return (months.firstIndex(of: String(name.prefix(3))) ?? 0) + 1
    }

    private static func weekdayIndex(_ name: String) -> Int {
        let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        return (days.firstIndex(of: String(name.prefix(3))) ?? 0) + 1
    }

    /// A month/day with no year means its next occurrence (today included).
    private static func resolve(month: Int, day: Int, year: Int?, today: Date, calendar: Calendar) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        if var year {
            if year < 100 { year += 2000 }
            let components = DateComponents(year: year, month: month, day: day)
            return components.isValidDate(in: calendar) ? calendar.date(from: components) : nil
        }
        return calendar.nextDate(after: today.addingTimeInterval(-1),
                                 matching: DateComponents(month: month, day: day, hour: 0),
                                 matchingPolicy: .strict)
    }

    private static func cleanTitle(_ text: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let dangling: Set<String> = ["on", "at", "from", "for", "by", "the", "-", "–", ","]
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        while let first = words.first, ["on", "at", "-", "–", ","].contains(first.lowercased()) { words.removeFirst() }
        return words.joined(separator: " ")
    }
}
