// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Whether a plan limit lasts until it resets, worked out from recent readings of one window.
/// It exists only when a slow and a fast guess at the pace agree on the answer.
struct AgentLimitForecast: Equatable {
    enum Outcome: Equatable {
        case runsOut(Date)
        /// Percent left at the reset, to the nearest five.
        case lasts(left: Int)
    }

    struct Reading: Codable, Equatable {
        let date: Date
        let used: Double
    }

    let outcome: Outcome
    let resets: Date
    let length: TimeInterval
    /// Past this the readings are too old to go by.
    let validUntil: Date

    var runsOut: Date? { if case .runsOut(let date) = outcome { return date } else { return nil } }
    /// A window of days is told in days, not clock times.
    var isLong: Bool { Self.isLong(length) }

    private static let day: TimeInterval = 86_400
    private static func isLong(_ length: TimeInterval) -> Bool { length >= 2 * day }

    /// `readings` are oldest first, and the window counted from zero at `start`.
    init?(_ readings: [Reading], start: Date, resets: Date, length: TimeInterval) {
        // A clock set wrong can put the window's start after its readings.
        guard let last = readings.last, last.used < 100, last.date > start, last.date < resets,
              let pace = Self.isLong(length) ? Self.dailyPace(readings, start: start)
                  : Self.recentPace(readings, start: start, length: length),
              pace.slow > 0 else { return nil }
        let time = resets.timeIntervalSince(last.date), left = 100 - last.used
        // People speed up and slow down, so it looks ahead no further than half of what it has seen. Replayed over
        // months of one person's Claude work against made-up limits, five warnings in six came true, up from three in five.
        let ahead = last.date.timeIntervalSince(start) / 2
        var end = resets
        if pace.slow * time >= left {
            let out = left / pace.likely
            guard out <= ahead, left / pace.slow - left / pace.fast <= length / 10,
                  time - out >= (Self.isLong(length) ? Self.day : length / 30) else { return nil }
            end = last.date.addingTimeInterval(out)
            outcome = .runsOut(end)
        } else if time <= ahead, left - pace.fast * time >= 5, (pace.fast - pace.slow) * time <= 15 {
            outcome = .lasts(left: Int(((left - pace.likely * time) / 5).rounded()) * 5)
        } else {
            return nil
        }
        self.resets = resets
        self.length = length
        let fresh = last.date.addingTimeInterval(Self.isLong(length) ? 2 * 3_600 : 15 * 60)
        validUntil = min(fresh, end)
    }

    /// Percent a second. Percentages come whole, so a rise can be off by one either way.
    private typealias Pace = (slow: Double, likely: Double, fast: Double)

    private static func pace(average: ClosedRange<Double>, recent: ClosedRange<Double>, likely: Double) -> Pace {
        (min(average.lowerBound, recent.lowerBound), likely, max(average.upperBound, recent.upperBound))
    }

    /// The last fifth of a short window against all of it. A burst, a pause or a gap in the readings says nothing.
    private static func recentPace(_ readings: [Reading], start: Date, length: TimeInterval) -> Pace? {
        guard let last = readings.last else { return nil }
        let recent = readings.filter { last.date.timeIntervalSince($0.date) <= length / 5 }
        guard let first = recent.first, recent.count >= 4 else { return nil }
        let span = last.date.timeIntervalSince(first.date), rise = last.used - first.used
        guard span >= length / 10, rise >= 3,
              zip(recent, recent.dropFirst()).allSatisfy({ $1.date.timeIntervalSince($0.date) <= length / 12 }),
              let middle = recent.last(where: { $0.date.timeIntervalSince(first.date) <= span / 2 })?.used,
              min(middle - first.used, last.used - middle) >= rise / 4 else { return nil }
        let elapsed = last.date.timeIntervalSince(start), average = last.used / elapsed
        return pace(average: average...(last.used + 1) / elapsed, recent: (rise - 1) / span...(rise + 1) / span,
                    likely: (average + rise / span) / 2)
    }

    /// Whole days only, so the nights count: the last day or two against the window so far.
    private static func dailyPace(_ readings: [Reading], start: Date) -> Pace? {
        guard let first = readings.first, let last = readings.last else { return nil }
        let days = last.date.timeIntervalSince(start) / day
        let back = min(2, (last.date.timeIntervalSince(first.date) / day).rounded(.down))
        guard days >= 2, back >= 1 else { return nil }
        /// What was used `count` days ago, between the readings on either side of that moment.
        func used(daysAgo count: Double) -> ClosedRange<Double>? {
            let moment = last.date.addingTimeInterval(-count * day)
            guard let before = readings.last(where: { $0.date <= moment })?.used,
                  let after = readings.first(where: { $0.date >= moment })?.used else { return nil }
            return min(before, after)...max(before, after)
        }
        guard let then = used(daysAgo: back), last.used - then.upperBound >= 3 else { return nil }
        let rise = last.used - (then.lowerBound + then.upperBound) / 2
        if back == 2 {
            guard let middle = used(daysAgo: 1),
                  min(middle.lowerBound - then.upperBound, last.used - middle.upperBound) >= rise / 4 else { return nil }
        }
        // Two thirds of a day reach back past a night's sleep: nothing much since then is a pace that ended.
        let likely = (last.used / days + rise / back) / 2
        guard let lately = used(daysAgo: 2.0 / 3), last.used - lately.upperBound >= likely / 6 else { return nil }
        return pace(average: last.used / (days.rounded(.up) * day)...last.used / (days.rounded(.down) * day),
                    recent: (last.used - then.upperBound - 1) / (back * day)...(last.used - then.lowerBound + 1) / (back * day),
                    likely: likely / day)
    }
}

// MARK: Words

extension AgentLimitForecast {
    /// "At this pace you run out around 4:10 PM, 50 minutes before it resets."
    func sentence(now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        switch outcome {
        case .lasts(let left):
            return "At this pace you’ll finish with about \(left)% left."
        case .runsOut(let date):
            let when = moment(date, now: now, calendar: calendar, locale: locale)
            if isLong {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                                   to: calendar.startOfDay(for: resets)).day ?? 1
                return "At this pace you run out \(when), \(days) \(days == 1 ? "day" : "days") before it resets."
            }
            let early = Self.rounded(resets).timeIntervalSince(Self.rounded(date))
            return "At this pace you run out \(when), "
                + AgentFormat.duration(early, locale: locale, style: .full) + " before it resets."
        }
    }

    /// When it runs out: "around 4:10 PM", "around Thursday" for a week, or "around Jan 14" past the coming days.
    func moment(_ date: Date, now: Date, calendar: Calendar = .autoupdatingCurrent,
                locale: Locale = .autoupdatingCurrent) -> String {
        guard isLong else { return "around " + Self.style(calendar, locale, date: .omitted, time: .shortened).format(Self.rounded(date)) }
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow"
        }
        let style = Self.style(calendar, locale)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day ?? 0
        return "around " + (days < 7 ? style.weekday(.wide) : style.month(.abbreviated).day()).format(date)
    }

    private static func style(_ calendar: Calendar, _ locale: Locale, date: Date.FormatStyle.DateStyle? = nil,
                              time: Date.FormatStyle.TimeStyle? = nil) -> Date.FormatStyle {
        Date.FormatStyle(date: date, time: time, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    /// To five minutes: a forecast is no closer than that.
    private static func rounded(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 300).rounded() * 300)
    }
}
