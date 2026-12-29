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

    /// Whether people there say "3:15" for the afternoon. The region decides,
    /// not the clock: with a 24-hour clock in the US it is still what they say.
    static func saysTwelveHours(_ locale: String) -> Bool {
        [.oneToTwelve, .zeroToEleven].contains(Locale(identifier: locale).hourCycle)
    }

    // MARK: Words

    /// "pm", "p.m." or "p". A reminder's "a" or "p" must touch its number, or "1 a day" is a time.
    private static func half(_ reminder: Bool) -> String {
        (reminder ? #"(?:\s*(?=[ap]\.?m))?"# : #"\s*"#) + #"([ap]\.?m\.?|[ap])"#
    }
    /// "5", "5:30", "5.30" or "5pm", never the "30pm" of "5.30pm".
    private static func time(_ reminder: Bool, minutes: String = "?", half suffix: String = "?") -> String {
        #"(?<!\d[:.])(\d{1,2})(?:[:.](\d{2}))"# + minutes + "(?:" + half(reminder) + ")" + suffix
    }
    private static let timeEnd = #"(?!\w|[:.]\d)"#

    private static let weekday = #"(mon(?:day)?|tue(?:s(?:day)?)?|wed(?:s|nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)"#
    private static let month = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"#
    /// "friday's quiz" is not about when.
    private static let end = #"(?!['’\w])"#
    private static let numbers = ["one": 1.0, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                                  "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "twenty-five": 25, "thirty": 30, "forty": 40,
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

    // MARK: Choosing

    /// One way to read part of the line. `meaning` is nil for a mistyped one, like "25pm".
    private struct Candidate<Meaning> {
        var range: Range<String.Index>
        var words: String
        var meaning: Meaning?
    }

    private struct Day {
        var date: Date
        /// The same day a week or a month on, where today's time has passed.
        var next: Date?
        var isTonight = false, isToday = false, isWeekday = false, staysInTitle = false
    }

    private struct Clock {
        var hour: Int, minute: Int
        /// "am", "pm", "noon" or "midnight"; empty leaves the hour to be guessed.
        var says: String
        var isBare = false, leadingZero = false
        var finish: (hour: Int, minute: Int, says: String)?
    }

    private typealias Rule<Meaning> = (pattern: String, read: (_ groups: [String], _ before: String) -> Reading<Meaning>)
    private enum Reading<Meaning> { case means(Meaning), mistyped, other }

    /// Everything the rules find. Where two overlap, the earlier rule has it.
    private static func candidates<Meaning>(_ rules: [Rule<Meaning>], in text: String,
                                            avoiding taken: [Range<String.Index>] = []) -> [Candidate<Meaning>] {
        var found: [Candidate<Meaning>] = []
        for rule in rules {
            for match in matches(rule.pattern, in: text)
            where !taken.contains(where: { $0.overlaps(match.range) }) && !found.contains(where: { $0.range.overlaps(match.range) }) {
                switch rule.read(match.groups, String(text[..<match.range.lowerBound])) {
                case .means(let meaning): found.append(Candidate(range: match.range, words: match.groups[0], meaning: meaning))
                case .mistyped: found.append(Candidate(range: match.range, words: match.groups[0], meaning: nil))
                case .other: break
                }
            }
        }
        return found
    }

    /// The one that says when, and how surely: "on friday" or "at 5" first, then a day and a
    /// time side by side, then one that ends or opens the line. Below zero it describes
    /// something else, like "the 4pm meeting".
    private static func best<Meaning>(_ found: [Candidate<Meaning>], beside others: [Range<String.Index>],
                                      in text: String) -> (pick: Candidate<Meaning>, score: Int)? {
        func isBlank(_ range: Range<String.Index>) -> Bool { text[range].allSatisfy { $0.isWhitespace || ",.!".contains($0) } }
        func score(_ one: Candidate<Meaning>) -> Int {
            guard one.meaning != nil else { return -20 }
            let before = String(text[..<one.range.lowerBound])
            if find(#"\b(?:about|for|the|of|before|after|until|till|since|due)\s+$"#, in: before) != nil { return -10 }
            let left = others.first { $0.upperBound <= one.range.lowerBound && isBlank($0.upperBound..<one.range.lowerBound) }
            let right = others.first { $0.lowerBound >= one.range.upperBound && isBlank(one.range.upperBound..<$0.lowerBound) }
            let isIntroduced = find(#"^\s*(?:on|at|from|by)\b"#, in: one.words) != nil || find(#"\bby\s+$"#, in: before) != nil
            return (isIntroduced ? 4 : 0) + (left != nil || right != nil ? 2 : 0)
                + (isBlank(text.startIndex..<(left ?? one.range).lowerBound) || isBlank((right ?? one.range).upperBound..<text.endIndex) ? 1 : 0)
        }
        return found.map { ($0, score($0)) }.reduce(nil) { best, next in best.map { $0.1 >= next.1 } == true ? best : next }
    }

    // Two spaces of their own mark where a date or a time was taken out, so
    // "tomorrow evening at 7" and "evening dress at 7" can be told apart.
    private static let dateGap = "\u{2003}", nightGap = "\u{2001}", timeGap = "\u{2002}"

    private enum DayPart: String {
        case morning, afternoon, evening, night

        var usualHour: Int { [.morning: 9, .afternoon: 14, .evening: 18, .night: 20][self]! }
        /// When "this afternoon" is over.
        var lastHour: Int { [.morning: 12, .afternoon: 18, .evening: 24, .night: 24][self]! }

        func usualHours(namesDay: Bool) -> ClosedRange<Int> {
            self == .morning ? 5...11 : self == .afternoon ? 12...17 : 17...(namesDay ? 21 : 22)
        }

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

        let today = calendar.startOfDay(for: now)
        let notThe = reminder ? #"(?<!\bthe\s)"# : ""
        let dayRules = Self.dayRules(text, now: now, calendar: calendar, monthFirst: monthFirst, reminder: reminder)
        let clockRules = Self.clockRules(reminder)
        var days = candidates(dayRules, in: text)
        // "thursday dec 31" says one day twice.
        for weekday in days where weekday.meaning?.isWeekday == true {
            guard let other = days.firstIndex(where: {
                $0.meaning.map { !$0.isWeekday && calendar.component(.weekday, from: $0.date) == calendar.component(.weekday, from: weekday.meaning!.date) } == true
                    && text[min($0.range.upperBound, weekday.range.upperBound)..<max($0.range.lowerBound, weekday.range.lowerBound)]
                        .allSatisfy { $0.isWhitespace || $0 == "," }
            }) else { continue }
            days[other].range = min(days[other].range.lowerBound, weekday.range.lowerBound)..<max(days[other].range.upperBound, weekday.range.upperBound)
            days.removeAll { $0.range == weekday.range }
        }
        let clocks = candidates(clockRules, in: text, avoiding: days.map(\.range))
        var chosenDay = best(days, beside: clocks.map(\.range), in: text)

        if reminder, let countdown = takeCountdown(from: &text, unless: (chosenDay?.score ?? -1) >= 0
            || (best(clocks, beside: days.map(\.range), in: text)?.score ?? -1) >= 0
            || find(#"\b(?:in\s+the|this|every)\s+(?:morning|afternoon|evening|night)\b|\bat\s+night\b"#, in: text) != nil) {
            let title = cleanTitle(text), start = now.addingTimeInterval(countdown)
            return title.isEmpty ? nil : QuickEventDraft(title: title, start: start, end: start, allDay: false)
        }

        // The day goes before the time: "dec 3-5" and "2026-12-24" hold what looks like hours.
        if var pick = chosenDay?.pick {
            guard var meaning = pick.meaning else { return nil }
            let before = String(text[..<pick.range.lowerBound])
            if let offset = matches(#"\b"# + count + #"\s+(days?|weeks?|months?)\s+(from|after|before)\s+(?:the\s+)?$"#, in: before).first {
                // "a week from friday"
                guard let amount = Int(exactly: value(offset.groups[1])),
                      let date = move(meaning.date, amount * (offset.groups[3] == "before" ? -1 : 1), offset.groups[2], calendar) else { return nil }
                meaning = Day(date: date)
                pick.range = text.index(text.startIndex, offsetBy: before.distance(from: before.startIndex, to: offset.range.lowerBound))..<pick.range.upperBound
            }
            pick.meaning = meaning
            chosenDay?.pick = pick
            if find(#"\b(?:few|several|some)\s+(?:days|weeks|months)\s+(?:from|after|before)\s+$"#, in: before) != nil {
                chosenDay = nil // Better no date than the wrong one.
            } else if !meaning.staysInTitle {
                text.replaceSubrange(pick.range, with: meaning.isTonight ? nightGap : dateGap)
            }
        }
        let said = chosenDay?.pick.meaning
        var day = said?.date
        let tonight = said?.isTonight == true
        var saysToday = tonight || said?.isToday == true

        // Only right after a day or as "at night", or "date night" would lose its name.
        var part: DayPart? = tonight ? .night : nil
        if part == nil, take(#"(?<="# + dateGap + #")\s*night"# + end + #"|\bat\s+night"# + end, from: &text, leaving: nightGap) != nil
            || find(#"\bevery\s+night"# + end, in: text) != nil { part = .night }

        // The time, as typed.
        var start: Clock?
        var shift = 0 // "an hour before" it, in minutes.
        if let pick = best(candidates(clockRules, in: text), beside: matches("[" + dateGap + nightGap + "]", in: text).map(\.range), in: text)?.pick {
            guard let clock = pick.meaning else { return nil }
            start = clock
            // "the 7pm show" goes by its time, so that stays in the title too.
            let isName = find(#"\bthe\s+$"#, in: String(text[..<pick.range.lowerBound])) != nil
                && find(#"^\s*[a-z]"#, in: String(text[pick.range.upperBound...])) != nil
            let whole = text
            text.replaceSubrange(pick.range, with: timeGap)
            if let offset = take(#"(?<!\bfor\s)\b"# + count + #"(\s+and\s+a\s+half)?\s+(hours?|hrs?|minutes?|mins?)\s+(before|to|after|past)\s+(?:the\s+)?"# + timeGap,
                                 from: &text, leaving: timeGap) {
                shift = Int(min((value(offset[1]) + (offset[2].isEmpty ? 0 : 0.5)) * (offset[3].hasPrefix("h") ? 60 : 1), 1_000_000))
                    * (["before", "to"].contains(offset[4]) ? -1 : 1)
            } else if isName {
                text = whole
            }
        }
        let finish = start?.finish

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
            // "send morning notes at 4" is not four in the morning.
            let hint = find(notThe + #"\b"# + parts, in: text).flatMap { DayPart(rawValue: $0[1]) }
            if let hint, let hour = start?.hour, hint.usualHours(namesDay: day != nil).contains(hint.hour(hour)) { part = part ?? hint }
        } else if part == nil, let match = take(notThe + #"\b"# + parts, from: &text) {
            part = DayPart(rawValue: match[1])
        }
        if isThis, day == nil {
            day = today
            saysToday = true
        }

        let title = cleanTitle(text)
        guard !title.isEmpty else { return nil }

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
            let days = days + Int((Double(minutes) / 1440).rounded(.down)), minutes = (minutes % 1440 + 1440) % 1440
            return calendar.date(byAdding: .day, value: days, to: day).flatMap {
                calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: $0)
            }
        }
        var startMinutes = (part?.usualHour ?? 0) * 60
        if let typed = start {
            var hour = typed.hour
            if typed.says.isEmpty, let part {
                hour = part.hour(hour)
            } else if typed.says.isEmpty, finish.map({ !$0.says.isEmpty || $0.hour * 60 + $0.minute > hour * 60 + typed.minute }) != false {
                // "work 7-3" starts in the morning; "class 3-5" doesn't.
                let namesDay = (day != nil || !reminder) && twelveHour && !typed.leadingZero
                if namesDay, (4...7).contains(hour), find(#"\b(?:wake|alarm|breakfast|get\s+up)\b"#, in: text) != nil {
                    // "wake up tomorrow at 7"
                } else if (1...7).contains(hour) && typed.isBare || (1...5).contains(hour) && namesDay {
                    hour += 12 // "at 3" and "friday at 3:15" mean the afternoon, like people say it.
                }
            }
            startMinutes = hour * 60 + typed.minute + shift
        }
        var baseDay = day ?? today
        guard var begins = time(startMinutes, on: baseDay) else { return nil }
        let isUnclear = start.map { $0.says.isEmpty && (1...12).contains($0.hour) } == true && part == nil && start?.leadingZero != true
        let isAfterMidnight = start != nil && startMinutes < 5 * 60
        if part == .night || start?.says == "midnight" && saysToday || part == .evening && startMinutes == 0,
           isAfterMidnight || start?.says.hasPrefix("a") == true && startMinutes < 12 * 60 && tonight,
           !saysToday || begins <= now, day != nil, let later = time(startMinutes, on: baseDay, plus: 1) {
            // "tonight at 1" is tomorrow by the calendar.
            begins = later
        } else if reminder, saysToday, begins <= now {
            if isUnclear, startMinutes < 720, let later = time(startMinutes + 720, on: today) {
                begins = later // "today at 9", typed in the afternoon.
            } else if start == nil, let part, calendar.component(.hour, from: now) < part.lastHour,
                      let nextHour = calendar.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) {
                begins = nextHour // "this afternoon", typed in the afternoon.
            }
        } else if reminder, begins <= now, let next = said?.next, let later = time(startMinutes, on: next) {
            begins = later
        } else if day == nil, reminder, isUnclear, twelveHour, let typed = start {
            // The next time the clock shows it, but nothing rings at 3 in the night unasked.
            let early = typed.hour % 12 * 60 + typed.minute + shift
            let readings = [time(early, on: today), time(early + 720, on: today), time(early, on: today, plus: 1)]
            let isNight = (0..<5).contains(typed.hour % 12)
            let isMorning = !isNight && find(#"\b(?:wake|get)\s+up\b"#, in: text) != nil
            begins = zip(readings, 0...).compactMap { $1 != 1 && isNight || $1 == 1 && isMorning ? nil : $0 }.first { $0 > now }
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

    /// The most exact ways to name a day come first.
    private static func dayRules(_ text: String, now: Date, calendar: Calendar, monthFirst: Bool, reminder: Bool) -> [Rule<Day>] {
        let today = calendar.startOfDay(for: now)
        func reading(_ date: Date?) -> Reading<Day> { date.map { .means(Day(date: $0)) } ?? .mistyped }
        func ahead(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }
        func weekdayAhead(_ name: String, next: Bool) -> Day {
            let days = (weekdayIndex(name) - calendar.component(.weekday, from: today) + 7) % 7
            if days == 0, reminder, !next { return Day(date: today, next: ahead(7), isWeekday: true) }
            return Day(date: ahead(days == 0 ? 7 : next ? days + 7 : days), isWeekday: true)
        }
        func date(_ month: String, _ day: String, _ year: String) -> Reading<Day> {
            reading(resolve(month: monthIndex(month), day: Int(day) ?? 1, year: Int(year), today: today, calendar: calendar))
        }
        func amount(_ groups: [String], _: String) -> Reading<Day> {
            Int(exactly: value(groups[1])).flatMap { move(today, $0, groups[2], calendar) }.map { .means(Day(date: $0)) } ?? .other
        }
        func nth(_ number: String, staysInTitle: Bool = false) -> Reading<Day> {
            guard let day = Int(number), (1...31).contains(day) else { return .mistyped }
            func next(after date: Date) -> Date? {
                calendar.nextDate(after: date, matching: DateComponents(day: day, hour: 0), matchingPolicy: .strict)
            }
            guard let first = next(after: today.addingTimeInterval(-1)) else { return .mistyped }
            return .means(Day(date: first, next: next(after: first), staysInTitle: staysInTitle))
        }
        let notThe = reminder ? #"(?<!\bthe\s)"# : ""
        let fraction = reminder ? #"(?!(?:1/[234]|[23]/[34])\s+(?:of|an?|cups?|gallons?|pounds?|lbs?|teaspoons?|tablespoons?|tsp|tbsp|pints?|quarts?|lit(?:er|re)s?|ounces?|oz|inch(?:es)?|miles?|pills?|tablets?|capsules?|doses?|dozen|hours?|days?|pages?|bags?|bottles?|sticks?|scoops?|price|off|marathon)\b)(?<!\b(?:take|give|eat|drink|add|use|cut)\s)"# : ""
        // "sun cream" and "dr. sun" are no Sunday, but "sun at 5" is.
        let notName = reminder ? #"(?!sat\s+(?:prep|tests?|exams?|scores?)\b)(?:(?!sun\b)|(?<=\b(?:this|next)\s)|(?<=[ap]m\s)|(?=sun\s*(?:$|[.,!\d]|(?:to|about|with|for|at|from|noon|midnight|morning|afternoon|evening|night)\b)))"#
            + (namesTheTest(text) ? #"(?!(?-i:SAT)\b)"# : "") : ""
        let monday = weekdayAhead("mon", next: false).date, nextMonday = monday == today ? ahead(7) : monday
        let year = #"(?:,?\s+(20[2-9]\d)\b)?"#, by = reminder ? "(?:on|by)" : "on"
        let afterNth = #"(?=[.,!]?\s*(?:$|\d{1,2}(?:[:.]\d|\s*[ap]\.?m)|(?:at|from|to|about|for|noon|midnight|morning|afternoon|evening|night)\b)|,)"#
        return [
            (notThe + #"\btonight"# + end, { _, _ in .means(Day(date: today, isTonight: true)) }),
            (#"\btoday"# + end, { _, _ in .means(Day(date: today, isToday: true)) }),
            (#"\b(?:the\s+)?day\s+after\s+tomorrow"# + end, { _, _ in reading(ahead(2)) }),
            (#"\b(?:tomorrow|tmrw|tmr)"# + end, { _, _ in reading(ahead(1)) }),
            (#"\bin\s+"# + count + #"\s+(days?|weeks?|months?)\b"#, amount),
            (#"\b"# + count + #"\s+(days?|weeks?|months?)\s+from\s+now\b"#, amount),
            (#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#, { groups, _ in
                let parts = DateComponents(year: Int(groups[1]), month: Int(groups[2]), day: Int(groups[3]))
                return reading(parts.isValidDate(in: calendar) ? calendar.date(from: parts) : nil)
            }),
            (#"\b"# + fraction + #"(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#, { groups, _ in
                guard !isFraction(groups, monthFirst: monthFirst) else { return .other }
                let a = Int(groups[1]) ?? 1, b = Int(groups[2]) ?? 1
                return reading(resolve(month: monthFirst ? a : b, day: monthFirst ? b : a, year: Int(groups[3]), today: today, calendar: calendar))
            }),
            (#"\b(?:"# + by + #"\s+)?(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?"# + month + #"\b\.?"# + year,
             { groups, _ in date(groups[2], groups[1], groups[3]) }),
            (#"\b(?:"# + by + #"\s+)?"# + month + #"\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"# + year, { groups, _ in date(groups[1], groups[2], groups[3]) }),
            // "on the 31st", but not "on the 3rd floor".
            (#"(?:\b(?:on|by)\s+(?:the\s+)?|(?<=day\s)the\s+|(?<=[ap]m\s)the\s+|\bthe\s+(?=\w+\s+(?:at\s+)?\d))(\d{1,2})(?:st|nd|rd|th)\b"# + afterNth, { groups, _ in nth(groups[1]) }),
            // Bento can't repeat these, so the words stay to say it should be.
            (#"\bon\s+the\s+(\d{1,2})(?:st|nd|rd|th)\s+of\s+(?:every|each|the)\s+month\b"#, { groups, _ in nth(groups[1], staysInTitle: true) }),
            (#"\bevery\s+"# + weekday + end, { groups, _ in
                var day = weekdayAhead(groups[1], next: false)
                day.isWeekday = false
                day.staysInTitle = true
                return .means(day)
            }),
        ] + (reminder ? [
            (#"\bnext\s+week(?:\s+(?:on\s+)?"# + weekday + ")?" + end + #"|\b(?:on\s+)?"# + weekday + #"\s+next\s+week"# + end, { groups, _ in
                let name = groups[1] + groups[2]
                return reading(calendar.date(byAdding: .day, value: name.isEmpty ? 0 : (weekdayIndex(name) + 5) % 7, to: nextMonday))
            }),
            (#"\bthis\s+weekend"# + end, { _, _ in
                reading(calendar.isDateInWeekend(today) ? today : weekdayAhead("sat", next: false).date)
            }),
        ] : []) + [
            (#"\b(?:on\s+|this\s+)?(next\s+)?"# + notThe + notName + weekday + end, { groups, _ in .means(weekdayAhead(groups[2], next: !groups[1].isEmpty)) }),
        ]
    }

    private static func clockRules(_ reminder: Bool) -> [Rule<Clock>] {
        typealias Side = (hour: Int, minute: Int, says: String)
        func side(_ groups: ArraySlice<String>) -> Side? {
            let groups = Array(groups)
            if !groups[3].isEmpty { return (groups[3] == "noon" ? 12 : 0, 0, groups[3]) }
            return minutes(hour: groups[0], minute: groups[1], meridiem: groups[2]).map { ($0 / 60, $0 % 60, groups[2]) }
        }
        /// "4.50" is a price, unless "at" or "pm" makes it a time.
        func isPrice(_ groups: [String], _ meridiem: String) -> Bool {
            meridiem.isEmpty && find(#"\d\.\d"#, in: groups[0]) != nil && find(#"^\s*(?:at|from)\b"#, in: groups[0]) == nil
        }
        func clock(_ groups: [String], _: String) -> Reading<Clock> {
            guard !isPrice(groups, groups[3]) else { return .other }
            guard let read = side(groups[1...3] + [""]) else { return groups[0].contains(".") && groups[3].isEmpty ? .other : .mistyped }
            return .means(Clock(hour: read.hour, minute: read.minute, says: read.says, leadingZero: groups[1].hasPrefix("0")))
        }
        let sides = "(?:" + time(reminder) + #"|\b(noon|midnight))"#
        let names = numbers.filter { (1...12).contains($0.value) && !$0.key.contains(" ") }.keys.joined(separator: "|")
        return [
            // "quarter to 5", "half past five", "10 minutes before 5pm"
            (#"\b(?:at\s+)?(?:(?:a\s+)?(quarter)\s+(?:past|after|(to|till|before))|(half)\s+past|"# + count + #"\s+min(?:ute)?s?\s+(?:past|(before))|(?<=\bat\s)(five|ten|twenty|twenty-five)\s+(?:past|(to)))\s+(\d{1,2}|"#
                + names + ")(?:" + half(reminder) + ")?" + timeEnd, { groups, _ in
                let hour = groups[8]
                guard let read = minutes(hour: Int(hour) == nil ? String(Int(value(hour))) : hour, minute: "", meridiem: groups[9]) else { return .other }
                let shift = !groups[1].isEmpty ? 15 : !groups[3].isEmpty ? 30 : value(groups[4] + groups[6])
                guard shift < 1440 else { return .other }
                let amount = Int(shift)
                let isBefore = !(groups[2] + groups[5] + groups[7]).isEmpty
                let total = (read + (isBefore ? -amount : amount) + 1440) % 1440
                return .means(Clock(hour: total < 60 && groups[9].isEmpty ? 12 : total / 60, minute: total % 60, says: groups[9],
                                    isBare: (60..<360).contains(total)))
            }),
            // "pages 30-45" can't be a time, so it stays in the title. "9am-55pm"
            // is a mistyped time. A reminder has no length, so "chapters 3-5" is no time
            // either, unless "from", "at", "evening" or "tonight" comes right before it.
            (#"(?:\b(?:from|at)\s+|(?<=morning|afternoon|evening|"# + nightGap + #")\s*|\b)"# + sides + #"\s*(?:-|–|to|until|till)\s*"# + sides + timeEnd, { groups, _ in
                guard !isPrice(groups, groups[3] + groups[7]),
                      [2, 3, 4, 6, 7, 8].contains(where: { !groups[$0].isEmpty })
                        || [1, 5].allSatisfy({ minutes(hour: groups[$0], minute: "", meridiem: "") != nil })
                        && (!reminder || !groups[0].first!.isNumber) else { return .other }
                var from = groups
                if from[3].isEmpty { from[3] = groups[7] }
                guard var begin = side(from[1...4]), let finish = side(groups[5...8]) else { return .mistyped }
                let isInherited = groups[3].isEmpty && groups[4].isEmpty
                // "11-1pm" spans noon; "11-1am" spans midnight. "9-noon" is the morning, "9-midnight" the evening.
                if isInherited, !groups[7].isEmpty, (begin.hour, begin.minute) > (finish.hour, finish.minute) { begin.hour = (begin.hour + 12) % 24 }
                if isInherited, !groups[8].isEmpty {
                    if groups[8] == "midnight", begin.hour < 12 { begin.hour += 12 }
                    begin.says = begin.hour < 12 ? "am" : "pm"
                }
                return .means(Clock(hour: begin.hour, minute: begin.minute, says: begin.says, isBare: groups[2].isEmpty,
                                    leadingZero: groups[1].hasPrefix("0"), finish: finish))
            }),
            (#"\b(?:at\s+)?(?:12\s+)?(noon|midnight)\b"#, { groups, _ in .means(Clock(hour: groups[1] == "noon" ? 12 : 0, minute: 0, says: groups[1])) }),
            (#"\b(?:at\s+)?"# + time(reminder, minutes: "") + timeEnd, clock),
            (#"\b(?:at\s+)?"# + time(reminder, half: "") + timeEnd, { groups, before in
                // "apt 4a"
                groups[3].count == 1 && find(#"(?:#|\b(?:apt|apartment|unit|room|rm|suite|gate|seat|row|building|bldg)\.?\s+)$"#, in: before) != nil
                    ? .other : clock(groups, before)
            }),
            (#"(?<!\blook\s)(?<!\blooking\s)\bat\s+(\d{1,2})(?:\s*o['’]?clock)?"# + timeEnd, { groups, _ in
                guard let hour = Int(groups[1]), hour <= 23 else { return .other }
                return .means(Clock(hour: hour, minute: 0, says: "", isBare: true))
            }),
        ]
    }

    private static func move(_ date: Date, _ amount: Int, _ unit: String, _ calendar: Calendar) -> Date? {
        calendar.date(byAdding: unit.hasPrefix("w") ? .weekOfYear : unit.hasPrefix("m") ? .month : .day, value: amount, to: date)
    }

    // MARK: Helpers

    // When a numeric time and an email could start at the same position,
    // “9-11am@St.James” uses the same time grammar as the event itself.
    private static let timeOrEmail = try! NSRegularExpression(
        pattern: #"\b(?:"# + time(false) + #"\s*(?:-|–|to|until|till)\s*"# + time(false) + "|" + time(false, minutes: "") + "|" + time(false, half: "") + #")@|"#
            + #"(?<email>[\w.%+'-]+@[\w-]+(?:\.[\w-]+)+)"#,
        options: .caseInsensitive)

    private static func emailRanges(in text: String) -> [Range<String.Index>] {
        guard text.contains("@") else { return [] }
        return timeOrEmail.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range(withName: "email"), in: text) }
    }

    private static func isFraction(_ groups: [String], monthFirst: Bool) -> Bool {
        guard groups[3].isEmpty, let a = Int(groups[1]), let b = Int(groups[2]) else { return false }
        if monthFirst, a == 24, b == 7 { return true }
        return !((1...12).contains(a) && (1...31).contains(b)) && !((1...12).contains(b) && (1...31).contains(a))
    }

    /// Finds the first case-insensitive match, blanks it out of `text`, and returns its capture
    /// groups (index 0 is the whole match; missing groups are empty strings, everything
    /// lowercased).
    private static func take(_ pattern: String, from text: inout String, leaving gap: String = " ",
                             where accepts: ([String]) -> Bool = { _ in true }) -> [String]? {
        guard let match = matches(pattern, in: text).first(where: { accepts($0.groups) }) else { return nil }
        text.replaceSubrange(match.range, with: gap)
        return match.groups
    }

    /// Every match outside an email address.
    private static func matches(_ pattern: String, in text: String) -> [(range: Range<String.Index>, groups: [String])] {
        guard let regex = compiled(pattern) else { return [] }
        let protected = emailRanges(in: text)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let whole = Range(match.range, in: text), !protected.contains(where: { $0.overlaps(whole) }) else { return nil }
            return (whole, (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { text[$0].lowercased() } ?? "" })
        }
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
    private static func find(_ pattern: String, in text: String) -> [String]? { matches(pattern, in: text).first?.groups }

    /// "in 20 minutes", "in an hour and a half", "in 1h30m", "two hours from now". With something else that
    /// says when, it only counts where it can't belong to the task, as in "run a mile in 10 minutes".
    private static func takeCountdown(from text: inout String, unless hasOther: Bool) -> TimeInterval? {
        let length = count + #"(\s+and\s+a\s+half)?\s*(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?)(?![a-z])(\s+and\s+a\s+half\b)?"#
            + #"(?:\s*(?:and\s+)?"# + count + #"\s*(minutes?|mins?|m|seconds?|secs?|s)\b)?"#
        guard let match = take(#"(?:^\s*|(?<=\btoday\s))in\s+"# + length, from: &text)
            ?? take(#"\bin\s+"# + length + #"(?=\s+(?:to|about|that|today)\b)"#, from: &text)
            ?? take(#"\b"# + length + #"\s+from\s+now\b"#, from: &text)
            ?? (hasOther ? nil : take(#"\bin\s+"# + length, from: &text)) else { return nil }
        _ = take(#"\btoday"# + end, from: &text)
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
        let dangling: Set<String> = ["on", "at", "from", "for", "by", "before", "the", "-", "–", ","]
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        if let last = words.last, last.hasSuffix(",") { words[words.count - 1].removeLast() }
        while let first = words.first, ["on", "at", "-", "–", ","].contains(first.lowercased()) { words.removeFirst() }
        return words.joined(separator: " ").replacingOccurrences(of: " ,", with: ",")
    }
}
