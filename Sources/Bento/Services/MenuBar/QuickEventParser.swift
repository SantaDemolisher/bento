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

    // MARK: Words

    /// "pm", "p.m." or "p". A reminder's "a" or "p" must touch its number, or "1 a day" is a time.
    private static func half(_ reminder: Bool) -> String {
        (reminder ? #"(?:\s*(?=[ap]\.?m))?"# : #"\s*"#) + #"([ap]\.?m\.?|[ap])"#
    }
    private static func time(_ reminder: Bool) -> String { #"(\d{1,2})(?::(\d{2}))?(?:"# + half(reminder) + ")?" }
    private static func timeRange(_ reminder: Bool) -> String {
        time(reminder) + #"\s*(?:-|–|to|until|till)\s*"# + time(reminder)
    }
    private static func clockTime(_ reminder: Bool) -> String { #"(\d{1,2}):(\d{2})(?:"# + half(reminder) + ")?" }
    private static func meridiemTime(_ reminder: Bool) -> String { #"(\d{1,2})"# + half(reminder) }

    private static let weekday = #"(mon(?:day)?|tue(?:s(?:day)?)?|wed(?:s|nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)"#
    private static let month = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"#
    /// "friday's quiz" is not about when.
    private static let end = #"(?!['’\w])"#
    private static let numbers = ["one": 1.0, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                                  "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40,
                                  "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90, "a couple of": 2]
    private static let count = #"((?:a\s+)?half(?:\s+an?)?|\d+(?:\.\d+)?|"#
        + numbers.keys.sorted { $0.count > $1.count }.joined(separator: "|") + "|an?)"

    private static func value(_ word: String) -> Double {
        word.contains("half") ? 0.5 : Double(word) ?? numbers[word] ?? 1
    }

    /// SAT the test, unless a time or "on" beside it makes it the day.
    private static func namesTheTest(_ text: String) -> Bool {
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        return has(#"\bSAT\b"#) && has("[a-z]") && !has(#"\bon\s+SAT\b|\bSAT\s+(at\b|noon|morning|afternoon|evening|night|\d{1,2}(:|\s*[ap]\.?m))|\d\s*([ap]\.?m\.?)?\s+SAT\b"#)
    }

    // Two spaces of their own mark where a date or a time was taken out, so
    // "tomorrow evening at 7" and "evening dress at 7" can be told apart.
    private static let dateGap = "\u{2003}", nightGap = "\u{2001}", timeGap = "\u{2002}"

    private enum DayPart: String {
        case morning, afternoon, evening, night

        var usualHour: Int { [.morning: 9, .afternoon: 14, .evening: 18, .night: 20][self]! }
        /// When "this afternoon" is over.
        var lastHour: Int { [.morning: 12, .afternoon: 18, .evening: 24, .night: 24][self]! }

        /// An hour without am or pm. Night runs past midnight; `isAfterMidnight` says so.
        func hour(_ hour: Int) -> Int {
            switch self {
            case .morning: return hour % 12 + (hour > 12 ? 12 : 0)
            case .afternoon: return hour < 12 ? hour + 12 : hour
            case .evening: return hour == 12 ? 0 : hour < 12 ? hour + 12 : hour
            case .night: return hour == 12 ? 0 : (5...11).contains(hour) ? hour + 12 : hour
            }
        }
    }

    /// Bare hours and "5:30" on a 12-hour clock read as the next time the clock shows them.
    /// `twelveHour` is false where 5:30 can only mean the morning.
    /// A reminder has no place or length, so "@" and "for 2 hours" stay in its title.
    static func parse(_ input: String, now: Date, calendar: Calendar = .current, monthFirst: Bool = true,
                      twelveHour: Bool = true, reminder: Bool = false) -> QuickEventDraft? {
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

        // Date. It goes before the time: "dec 3-5" and "2026-12-24" hold what looks like hours.
        let today = calendar.startOfDay(for: now)
        let notThe = reminder ? #"(?<!\bthe\s)"# : ""
        let tonight = take(notThe + #"\btonight"# + end, from: &text, leaving: nightGap) != nil
        var day: Date?
        var saysToday = tonight
        var namesToday = false // A weekday that is today.
        func weekdayAhead(_ name: String, next: Bool) -> Date? {
            var ahead = (weekdayIndex(name) - calendar.component(.weekday, from: today) + 7) % 7
            if reminder, ahead == 0, !next { namesToday = true } else if ahead == 0 { ahead = 7 }
            if next && ahead < 7 { ahead += 7 }
            return calendar.date(byAdding: .day, value: ahead, to: today)
        }
        let fraction = reminder ? #"(?!(?:1/[234]|[23]/[34])\s+(?:of|an?|cups?|gallons?|pounds?|lbs?|teaspoons?|tablespoons?|tsp|tbsp|pints?|quarts?|lit(?:er|re)s?|ounces?|oz|inch(?:es)?|miles?)\b)"# : ""
        let notTest = reminder ? #"(?<!\bthe\s)(?!sat\s+(?:prep|tests?|exams?|scores?)\b)"# + (namesTheTest(text) ? #"(?!(?-i:SAT)\b)"# : "") : ""
        if tonight {
            day = today
        } else if take(#"\btoday"# + end, from: &text, leaving: dateGap) != nil {
            day = today
            saysToday = true
        } else if take(#"\b(?:the\s+)?day\s+after\s+tomorrow"# + end, from: &text, leaving: dateGap) != nil {
            day = calendar.date(byAdding: .day, value: 2, to: today)
        } else if take(#"\b(tomorrow|tmrw|tmr)"# + end, from: &text, leaving: dateGap) != nil {
            day = calendar.date(byAdding: .day, value: 1, to: today)
        } else if let match = take(#"\bin\s+"# + count + #"\s+(days?|weeks?|months?)\b"#, from: &text, leaving: dateGap,
                                   where: { value($0[1]).truncatingRemainder(dividingBy: 1) == 0 }) {
            guard let count = Int(exactly: value(match[1])) else { return nil }
            day = calendar.date(byAdding: match[2].hasPrefix("w") ? .weekOfYear : match[2].hasPrefix("m") ? .month : .day,
                                value: count, to: today)
        } else if let match = take(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#, from: &text, leaving: dateGap) {
            let components = DateComponents(year: Int(match[1]), month: Int(match[2]), day: Int(match[3]))
            guard components.isValidDate(in: calendar) else { return nil }
            day = calendar.date(from: components)
        } else if let match = take(#"\b"# + fraction + #"(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#, from: &text, leaving: dateGap,
                                   where: { !isFraction($0, monthFirst: monthFirst) }) {
            let a = Int(match[1]) ?? 1, b = Int(match[2]) ?? 1
            let (month, dayOfMonth) = monthFirst ? (a, b) : (b, a)
            day = resolve(month: month, day: dayOfMonth, year: match[3].isEmpty ? nil : Int(match[3]),
                          today: today, calendar: calendar)
            guard day != nil else { return nil }
        } else if let match = take(#"\b(?:on\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+"# + month + #"\b\.?"#, from: &text, leaving: dateGap) {
            day = resolve(month: monthIndex(match[2]), day: Int(match[1]) ?? 1, year: nil, today: today, calendar: calendar)
            guard day != nil else { return nil }
        } else if let match = take(#"\b(?:on\s+)?"# + month + #"\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, from: &text, leaving: dateGap) {
            day = resolve(month: monthIndex(match[1]), day: Int(match[2]) ?? 1, year: nil, today: today, calendar: calendar)
            guard day != nil else { return nil }
        } else if let match = find(#"\bevery\s+"# + weekday + end, in: text) {
            // Bento can't repeat it, so the words stay to say it should be.
            day = weekdayAhead(match[1], next: false)
        } else if let match = take(#"\b(?:on\s+|this\s+)?(next\s+)?"# + notTest + weekday + end, from: &text, leaving: dateGap) {
            day = weekdayAhead(match[2], next: !match[1].isEmpty)
        }

        // Only right after a day or as "at night", or "date night" would lose its name.
        var part: DayPart? = tonight ? .night : nil
        if part == nil, take(#"(?<="# + dateGap + #")\s*night"# + end + #"|\bat\s+night"# + end, from: &text, leaving: nightGap) != nil
            || find(#"\bevery\s+night"# + end, in: text) != nil { part = .night }

        // Time or time range, as typed.
        var start: (hour: Int, minute: Int, says: String)?
        var finish: (hour: Int, minute: Int, says: String)?
        var leadingZero = false, bareHour = false
        // "pages 30-45" can't be a time, so it stays in the title. "9am-55pm"
        // is a mistyped time. A reminder has no length, so "chapters 3-5" is no time
        // either, unless "from", "at", "evening" or "tonight" comes right before it.
        if let match = take(#"(?:\b(?:from|at)\s+|(?<=morning|afternoon|evening|"# + nightGap + #")\s*|\b)"# + timeRange(reminder) + #"(?!\w)"#, from: &text, leaving: timeGap, where: { groups in
            [2, 3, 5, 6].contains { !groups[$0].isEmpty }
                || [1, 4].allSatisfy { minutes(hour: groups[$0], minute: "", meridiem: "") != nil }
                    && (!reminder || !groups[0].first!.isNumber)
        }) {
            let endMeridiem = match[6]
            let startMeridiem = match[3].isEmpty ? endMeridiem : match[3]
            guard var s = minutes(hour: match[1], minute: match[2], meridiem: startMeridiem),
                  let e = minutes(hour: match[4], minute: match[5], meridiem: endMeridiem) else { return nil }
            if match[3].isEmpty && !endMeridiem.isEmpty && s > e {
                // "11-1pm" spans noon; "11-1am" spans midnight.
                s = (s + 12 * 60) % (24 * 60)
            }
            start = (s / 60, s % 60, startMeridiem)
            finish = (e / 60, e % 60, endMeridiem)
            bareHour = match[2].isEmpty
        } else if let match = take(#"\b(?:at\s+)?(?:12\s+)?(noon|midnight)\b"#, from: &text, leaving: timeGap) {
            start = (match[1] == "noon" ? 12 : 0, 0, match[1])
        } else if let match = take(#"\b(?:at\s+)?"# + clockTime(reminder) + #"(?!\w)"#, from: &text, leaving: timeGap) {
            guard let read = minutes(hour: match[1], minute: match[2], meridiem: match[3]) else { return nil }
            start = (read / 60, read % 60, match[3])
            leadingZero = match[1].hasPrefix("0")
        } else if let match = take(#"\b(?:at\s+)?"# + meridiemTime(reminder) + #"(?!\w)"#, from: &text, leaving: timeGap) {
            guard let read = minutes(hour: match[1], minute: "", meridiem: match[2]) else { return nil }
            start = (read / 60, read % 60, match[2])
        } else if let match = take(#"\bat\s+(\d{1,2})(?:\s*o['’]?clock)?\b"#, from: &text, leaving: timeGap, where: { (Int($0[1]) ?? 24) <= 23 }),
                  let hour = Int(match[1]) {
            start = (hour, 0, "")
            bareHour = true
        }

        // Morning, afternoon or evening: beside a date or before a time it goes with
        // them. Elsewhere it only helps to read the hour, unless it is all there is.
        var isThis = false
        let parts = "(morning|afternoon|evening)" + end
        if let match = take(#"\b(?:in\s+the|this)\s+"# + parts, from: &text, leaving: timeGap) {
            part = part ?? DayPart(rawValue: match[1])
            isThis = match[0].hasPrefix("this")
        } else if let match = take("(?<=[" + dateGap + nightGap + #"])\s*"# + parts + #"|\b(?<!\bthe\s)(?<!\bevery\s)"# + parts + #"(?=\s*["# + dateGap + nightGap + timeGap + "])",
                                   from: &text, leaving: timeGap) {
            part = part ?? DayPart(rawValue: match[1] + match[2])
        } else if let match = find(#"\bevery\s+"# + parts, in: text) {
            part = part ?? DayPart(rawValue: match[1])
        } else if start != nil {
            part = part ?? find(notThe + #"\b"# + parts, in: text).flatMap { DayPart(rawValue: $0[1]) }
        } else if part == nil, let match = take(notThe + #"\b"# + parts, from: &text) {
            part = DayPart(rawValue: match[1])
        }
        if isThis, day == nil {
            day = today
            saysToday = true
        }

        var countdown: TimeInterval?
        if reminder, day == nil, start == nil, part == nil, !allDay { countdown = takeCountdown(from: &text) }

        let title = cleanTitle(text)
        guard !title.isEmpty else { return nil }

        if let countdown {
            let start = now.addingTimeInterval(countdown)
            return QuickEventDraft(title: title, start: start, end: start, allDay: false)
        }

        if start == nil && part == nil && day == nil && !allDay {
            // Nothing said about when: the next full hour today.
            let next = calendar.nextDate(after: now, matching: DateComponents(minute: 0),
                                         matchingPolicy: .nextTime) ?? now
            return QuickEventDraft(title: title, start: next, end: next.addingTimeInterval(duration ?? defaultDuration),
                                   allDay: false, location: location, undated: true)
        }

        guard start != nil || part != nil else {
            let start = day ?? today
            guard let days = Int(exactly: ((duration ?? 86_400) / 86_400).rounded(.up)) else { return nil }
            let end = calendar.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(86_400)
            return QuickEventDraft(title: title, start: start, end: end, allDay: true, location: location)
        }

        // What the hour means.
        func time(_ minutes: Int, on day: Date, plus days: Int = 0) -> Date? {
            calendar.date(byAdding: .day, value: days, to: day).flatMap {
                calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: $0)
            }
        }
        var startMinutes = (part?.usualHour ?? 0) * 60
        if let typed = start {
            var hour = typed.hour
            if typed.says.isEmpty {
                if let part { hour = part.hour(hour) }
                // "at 3" means the afternoon for small hours, like people say it.
                else if bareHour, finish == nil || reminder, (1...7).contains(hour) { hour += 12 }
            }
            startMinutes = hour * 60 + typed.minute
        }
        var baseDay = day ?? today
        guard var begins = time(startMinutes, on: baseDay) else { return nil }
        let isUnclear = start.map { $0.says.isEmpty && (1...12).contains($0.hour) } == true && part == nil && !leadingZero
        let isAfterMidnight = start != nil && startMinutes < 5 * 60
        if part == .night || start?.says == "midnight" && saysToday || part == .evening && startMinutes == 0,
           isAfterMidnight || start?.says.hasPrefix("a") == true && startMinutes < 12 * 60 && tonight,
           !saysToday || begins <= now, day != nil, let later = time(startMinutes, on: baseDay, plus: 1) {
            // "tonight at 1" is tomorrow by the calendar.
            begins = later
        } else if reminder, saysToday, begins <= now {
            let later = begins.addingTimeInterval(12 * 3600)
            if isUnclear, calendar.isDate(later, inSameDayAs: now) {
                begins = later // "today at 9", typed in the afternoon.
            } else if start == nil, let part, calendar.component(.hour, from: now) < part.lastHour,
                      let nextHour = calendar.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) {
                begins = nextHour // "this afternoon", typed in the afternoon.
            }
        } else if namesToday, begins <= now, let nextWeek = time(startMinutes, on: baseDay, plus: 7) {
            begins = nextWeek
        } else if day == nil, reminder, isUnclear, twelveHour, let typed = start {
            // The next time the clock shows it, but nothing rings at 3 in the night unasked.
            let early = typed.hour % 12 * 60 + typed.minute
            let readings = [time(early, on: today), time(early + 720, on: today), time(early, on: today, plus: 1)]
            let isNight = (0..<5).contains(typed.hour % 12)
            begins = zip(readings, 0...).compactMap { $1 != 1 && isNight ? nil : $0 }.first { $0 > now }
                ?? time(early + 720, on: today, plus: 1) ?? begins
        } else if day == nil && begins < now.addingTimeInterval(reminder ? 0 : -3600) {
            guard let tomorrow = time(startMinutes, on: baseDay, plus: 1) else { return nil }
            begins = tomorrow
        }
        baseDay = calendar.startOfDay(for: begins)

        var ends: Date
        if let finish {
            var end = (finish.says.isEmpty ? part?.hour(finish.hour) ?? finish.hour : finish.hour) * 60 + finish.minute
            let begun = calendar.component(.hour, from: begins) * 60 + calendar.component(.minute, from: begins)
            if finish.says.isEmpty && end <= begun && end + 12 * 60 > begun && part == nil { end += 12 * 60 }
            ends = calendar.date(bySettingHour: (end / 60) % 24, minute: end % 60, second: 0, of: baseDay) ?? begins
            if ends <= begins { ends = calendar.date(byAdding: .day, value: 1, to: ends) ?? ends }
        } else {
            ends = begins.addingTimeInterval(duration ?? defaultDuration)
        }
        return QuickEventDraft(title: title, start: begins, end: ends, allDay: allDay, location: location)
    }

    // MARK: Helpers

    // When a numeric time and an email could start at the same position,
    // “9-11am@St.James” uses the same time grammar as the event itself.
    private static let timeOrEmail = try! NSRegularExpression(
        pattern: #"\b(?:"# + timeRange(false) + "|" + clockTime(false) + "|" + meridiemTime(false) + #")@|"#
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

    private static func take(_ pattern: String, from text: inout String, leaving gap: String = " ",
                             where accepts: ([String]) -> Bool = { _ in true }) -> [String]? {
        guard let regex = compiled(pattern) else { return nil }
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
            text.replaceSubrange(whole, with: gap)
            return groups
        }
        return nil
    }

    /// Every key press asks for the same few patterns.
    private static let cache = NSCache<NSString, NSRegularExpression>()
    private static func compiled(_ pattern: String) -> NSRegularExpression? {
        if let known = cache.object(forKey: pattern as NSString) { return known }
        guard let made = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        cache.setObject(made, forKey: pattern as NSString)
        return made
    }

    /// The same, leaving the words where they are.
    private static func find(_ pattern: String, in text: String) -> [String]? {
        var copy = text
        return take(pattern, from: &copy)
    }

    /// "in 20 minutes", "in an hour and a half", "in 1h30m", "two hours from now".
    private static func takeCountdown(from text: inout String) -> TimeInterval? {
        let length = count + #"(\s+and\s+a\s+half)?\s*(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?)(?![a-z])(\s+and\s+a\s+half\b)?"#
            + #"(?:\s*(?:and\s+)?"# + count + #"\s*(minutes?|mins?|m|seconds?|secs?|s)\b)?"#
        guard let match = take(#"\bin\s+"# + length, from: &text) ?? take(#"\b"# + length + #"\s+from\s+now\b"#, from: &text) else { return nil }
        func seconds(_ unit: String) -> Double { unit.hasPrefix("h") ? 3600 : unit.hasPrefix("m") ? 60 : 1 }
        let halves = match[2].isEmpty && match[4].isEmpty ? 0 : 0.5
        let total = (value(match[1]) + halves) * seconds(match[3]) + (match[5].isEmpty ? 0 : value(match[5]) * seconds(match[6]))
        return total >= 1 && total < 366 * 86_400 ? total : nil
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
