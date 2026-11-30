// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Turns a typed line like "Lunch with Sam tomorrow 1pm for 90m @ Cafe Luna"
/// into an event draft. English phrasing, local calendar. Pure and
/// deterministic: `now` and `calendar` come from the caller.
struct QuickEventDraft: Equatable {
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String?
}

enum QuickEventParser {
    static let defaultDuration: TimeInterval = 60 * 60

    static func parse(_ input: String, now: Date, calendar: Calendar = .current,
                      monthFirst: Bool = true) -> QuickEventDraft? {
        var text = " " + input.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        guard text.trimmingCharacters(in: .whitespaces).count > 0 else { return nil }

        // Location: everything after "@".
        var location: String?
        if let at = text.firstIndex(of: "@") {
            let place = text[text.index(after: at)...].trimmingCharacters(in: .whitespaces)
            location = place.isEmpty ? nil : place
            text = String(text[..<at]) + " "
        }

        var allDay = false
        if take(#"\ball[- ]day\b"#, from: &text) != nil { allDay = true }

        // Duration.
        var duration: TimeInterval?
        if let match = take(#"\bfor\s+(\d+(?:\.\d+)?)\s*(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b"#, from: &text) {
            let value = Double(match[1]) ?? 1
            duration = match[2].hasPrefix("h") ? value * 3600 : value * 60
        }

        // Date.
        let today = calendar.startOfDay(for: now)
        var day: Date?
        if take(#"\b(today|tonight)\b"#, from: &text) != nil {
            day = today
        } else if take(#"\b(tomorrow|tmrw|tmr)\b"#, from: &text) != nil {
            day = calendar.date(byAdding: .day, value: 1, to: today)
        } else if let match = take(#"\bin\s+(\d+)\s+(day|days|week|weeks)\b"#, from: &text) {
            let count = Int(match[1]) ?? 0
            day = calendar.date(byAdding: match[2].hasPrefix("w") ? .weekOfYear : .day, value: count, to: today)
        } else if let match = take(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#, from: &text) {
            day = calendar.date(from: DateComponents(year: Int(match[1]), month: Int(match[2]), day: Int(match[3])))
        } else if let match = take(#"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#, from: &text) {
            let a = Int(match[1]) ?? 1, b = Int(match[2]) ?? 1
            let (month, dayOfMonth) = monthFirst ? (a, b) : (b, a)
            day = resolve(month: month, day: dayOfMonth, year: match[3].isEmpty ? nil : Int(match[3]),
                          today: today, calendar: calendar)
        } else if let match = take(#"\b(?:on\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\b"#, from: &text) {
            day = resolve(month: monthIndex(match[2]), day: Int(match[1]) ?? 1, year: nil, today: today, calendar: calendar)
        } else if let match = take(#"\b(?:on\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, from: &text) {
            day = resolve(month: monthIndex(match[1]), day: Int(match[2]) ?? 1, year: nil, today: today, calendar: calendar)
        } else if let match = take(#"\b(?:on\s+)?(next\s+)?(mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)[a-z]*\b"#, from: &text) {
            let target = weekdayIndex(match[2])
            let current = calendar.component(.weekday, from: today)
            var ahead = (target - current + 7) % 7
            if ahead == 0 { ahead = 7 }
            if !match[1].isEmpty && ahead < 7 { ahead += 7 }
            day = calendar.date(byAdding: .day, value: ahead, to: today)
        }

        // Time or time range.
        var startMinutes: Int?
        var endMinutes: Int?
        let time = #"(\d{1,2})(?::(\d{2}))?\s*(am|pm|a|p)?"#
        if let match = take(#"\b(?:from\s+)?"# + time + #"\s*(?:-|–|to|until|till)\s*"# + time + #"\b"#, from: &text) {
            let endMeridiem = match[6]
            let startMeridiem = match[3].isEmpty ? endMeridiem : match[3]
            if let s = minutes(hour: match[1], minute: match[2], meridiem: startMeridiem),
               let e = minutes(hour: match[4], minute: match[5], meridiem: endMeridiem) {
                startMinutes = s
                if e > s {
                    endMinutes = e
                } else if endMeridiem.isEmpty && e + 12 * 60 > s {
                    endMinutes = e + 12 * 60
                } else {
                    endMinutes = e
                }
            }
        } else if let match = take(#"\b(?:at\s+)?(noon|midnight|morning|afternoon|evening|tonight)\b"#, from: &text) {
            startMinutes = ["noon": 720, "midnight": 0, "morning": 540, "afternoon": 840,
                            "evening": 1080, "tonight": 1200][match[1]]
        } else if let match = take(#"\b(?:at\s+)?(\d{1,2}):(\d{2})\s*(am|pm|a|p)?\b"#, from: &text) {
            startMinutes = minutes(hour: match[1], minute: match[2], meridiem: match[3])
        } else if let match = take(#"\b(?:at\s+)?(\d{1,2})\s*(am|pm|a|p)\b"#, from: &text) {
            startMinutes = minutes(hour: match[1], minute: "", meridiem: match[2])
        } else if let match = take(#"\bat\s+(\d{1,2})\b"#, from: &text) {
            // "at 3" means the afternoon for small hours, like people say it.
            if let hour = Int(match[1]), hour <= 23 {
                startMinutes = (hour >= 1 && hour <= 7 ? hour + 12 : hour) * 60
            }
        }

        let title = cleanTitle(text)
        guard !title.isEmpty else { return nil }

        if startMinutes == nil && day == nil && !allDay {
            // Nothing said about when: the next full hour today.
            let next = calendar.nextDate(after: now, matching: DateComponents(minute: 0),
                                         matchingPolicy: .nextTime) ?? now
            return QuickEventDraft(title: title, start: next, end: next.addingTimeInterval(duration ?? defaultDuration),
                                   allDay: false, location: location)
        }

        if startMinutes == nil {
            let start = day ?? today
            let days = max(1, Int(((duration ?? 86_400) / 86_400).rounded(.up)))
            let end = calendar.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(86_400)
            return QuickEventDraft(title: title, start: start, end: end, allDay: true, location: location)
        }

        var baseDay = day ?? today
        var start = baseDay.addingTimeInterval(TimeInterval(startMinutes! * 60))
        if day == nil && start < now.addingTimeInterval(-3600) {
            baseDay = calendar.date(byAdding: .day, value: 1, to: baseDay) ?? baseDay
            start = baseDay.addingTimeInterval(TimeInterval(startMinutes! * 60))
        }
        // Rebuild through the calendar so DST days land on the wall-clock time.
        start = calendar.date(bySettingHour: startMinutes! / 60, minute: startMinutes! % 60, second: 0, of: baseDay) ?? start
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

    /// Finds the first case-insensitive match, blanks it out of `text`, and
    /// returns its capture groups (index 0 is the whole match; missing
    /// groups are empty strings, everything lowercased).
    private static func take(_ pattern: String, from text: inout String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let whole = Range(match.range, in: text) else { return nil }
        let groups = (0..<match.numberOfRanges).map { index -> String in
            guard let r = Range(match.range(at: index), in: text) else { return "" }
            return text[r].lowercased()
        }
        text.replaceSubrange(whole, with: " ")
        return groups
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
            return calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        let thisYear = calendar.component(.year, from: today)
        guard let candidate = calendar.date(from: DateComponents(year: thisYear, month: month, day: day)) else { return nil }
        return candidate < today ? calendar.date(byAdding: .year, value: 1, to: candidate) : candidate
    }

    private static func cleanTitle(_ text: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let dangling: Set<String> = ["on", "at", "from", "for", "by", "the", "-", "–", ","]
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        while let first = words.first, ["on", "at", "-", "–", ","].contains(first.lowercased()) { words.removeFirst() }
        return words.joined(separator: " ")
    }
}
