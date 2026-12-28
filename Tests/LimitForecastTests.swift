// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Made-up readings against the limit forecast. A window opens at `zero`; times are hours after it.
enum LimitForecastTests {
    private static let zero = Date(timeIntervalSince1970: 1_800_000_000) // Friday 08:00 UTC
    private static func at(_ hours: Double) -> Date { zero.addingTimeInterval(hours * 3_600) }

    private static func reading(_ hours: Double, _ used: Double, weekly: Bool = false, source: AgentLimits.Source = .account,
                                resets: Double? = nil, estimated: Bool = false) -> AgentLimits {
        let end = at(resets ?? (weekly ? 168 : 5))
        return AgentLimits(provider: .codex, windows: [AgentLimitWindow(
            id: weekly ? "week" : "session", kind: weekly ? .weekly : .session, minutes: weekly ? 10_080 : 300, scope: nil,
            usedPercent: used, resetsAt: end, estimatedResetsAt: estimated ? end : nil)], observedAt: at(hours), source: source)
    }

    /// Whole percentages, as the providers give them, every `step` hours.
    private static func readings(_ hours: ClosedRange<Double>, every step: Double, weekly: Bool = false,
                                 source: AgentLimits.Source = .account, _ used: (Double) -> Double) -> [AgentLimits] {
        stride(from: hours.lowerBound, through: hours.upperBound + 0.001, by: step)
            .map { reading($0, used($0).rounded(.down), weekly: weekly, source: source) }
    }

    private static func forecast(_ readings: [AgentLimits], now: Double? = nil) -> AgentLimitForecast? {
        var history = AgentLimitHistory()
        readings.forEach { _ = history.note($0) }
        return history.forecasts([.codex: readings.last!], now: now.map(at) ?? readings.last!.observedAt).values.first
    }

    static func run(_ suite: TestSuite) {
        sessions(suite)
        weeks(suite)
        history(suite)
        words(suite)
    }

    private static func sessions(_ suite: TestSuite) {
        let steady = readings(0.1...3, every: 1 / 12) { $0 * 25 }
        suite.expect(forecast(steady)?.runsOut.map { abs($0.timeIntervalSince(at(4))) < 600 } == true,
                     "steady use that fills a session early gives the time it runs out")
        suite.expect(forecast(readings(0.1...3.5, every: 1 / 12) { $0 * 14 })?.outcome == .lasts(left: 30),
                     "steady use that fits says what is left at the reset")
        var claims = 0, wrong = 0
        for rate in stride(from: 1.0, through: 60, by: 0.5) {
            for end in stride(from: 0.3, through: 4.8, by: 0.25) where rate * end < 99 {
                guard let found = forecast(readings(0.05...end, every: 1 / 12) { $0 * rate }) else { continue }
                claims += 1
                switch found.outcome {
                case .runsOut(let date): if rate * 5 < 100 || abs(date.timeIntervalSince(at(100 / rate))) > 900 { wrong += 1 }
                case .lasts(let left): if abs(100 - rate * 5 - Double(left)) > 6 { wrong += 1 }
                }
            }
        }
        suite.expect(claims > 300 && wrong == 0, "whole percentages never push a steady pace's forecast far off (\(wrong) of \(claims))")
        suite.expect(forecast(readings(0.1...2, every: 1 / 12) { $0 * 25 }) == nil
                        && forecast(readings(0.1...2, every: 1 / 12) { $0 * 14 }) == nil,
                     "a forecast looks ahead no further than half of what it has seen")
        suite.expect(forecast(readings(0.1...3, every: 1 / 12) { $0 < 2.9 ? min($0, 2) * 25 : 75 }) == nil,
                     "a burst is not a pace")
        suite.expect(forecast(readings(0.1...3.5, every: 1 / 12) { min($0, 2.5) * 30 }) == nil, "a long pause says nothing")
        suite.expect(forecast(readings(0.1...3.5, every: 1 / 12) { $0 < 2.5 ? min($0, 0.5) * 60 : 30 + ($0 - 2.5) * 45 }) == nil,
                     "work resumed at a pace the rest of the window contradicts says nothing")
        suite.expect(forecast(readings(0.05...0.4, every: 1 / 60) { $0 * 60 }) == nil, "the first tenth of a window says nothing")
        suite.expect(forecast(readings(3...4, every: 1 / 12) { 20 + ($0 - 3) * 2 }) == nil, "a rise of two points says nothing")
        suite.expect(forecast(readings(0.1...1, every: 1 / 12) { $0 * 25 } + readings(3...3.1, every: 1 / 12) { $0 * 25 }) == nil
                        && forecast(readings(0.1...2.35, every: 1 / 12) { $0 * 25 } + readings(2.8...3, every: 1 / 12) { $0 * 25 }) == nil
                        && forecast([reading(3, 75)]) == nil,
                     "a gap of hours, or a lone reading, says nothing")
        suite.expect(forecast(steady, now: 3.1) != nil && forecast(steady, now: 3.25) == nil, "a forecast goes once its readings are old")
        suite.expect(forecast(readings(1...4, every: 1 / 12) { $0 * 25 }) == nil, "a used-up window has nothing to forecast")
        suite.expect(forecast(readings(0.1...4, every: 1 / 12) { $0 * 20.2 }) == nil, "too close to call says nothing")
    }

    /// Ten hours' work a day from 08:00.
    private static func workdays(_ perDay: Double) -> (Double) -> Double {
        { hours in (floor(hours / 24) + min(1, hours.truncatingRemainder(dividingBy: 24) / 10)) * perDay }
    }

    private static func weeks(_ suite: TestSuite) {
        let evening = forecast(readings(1...82, every: 1, weekly: true, workdays(20)))
        let morning = forecast(readings(1...96, every: 1, weekly: true, workdays(20)))
        suite.expect([evening, morning].allSatisfy { ($0?.runsOut).map { $0 > at(96) && $0 < at(130) } == true },
                     "a night's sleep leaves a week's forecast where it was, on the last day or the one after")
        suite.expect([130.0, 144].allSatisfy { end in
            if case .lasts(let left)? = forecast(readings(1...end, every: 1, weekly: true, workdays(10)))?.outcome {
                return (20...40).contains(left)
            }
            return false
        }, "a week that lasts says about what is left, morning or evening")
        suite.expect(forecast(readings(1...82, every: 1, weekly: true) { $0 < 72 ? $0 / 14 : 5 + ($0 - 72) * 3 }) == nil,
                     "a heavy day after light ones is no pace")
        suite.expect(forecast(readings(1...96, every: 1, weekly: true) { $0 < 72 ? min($0, 48) / 1.2 : 40 + ($0 - 72) / 0.6 }) == nil,
                     "one heavy day is never projected across a week")
        suite.expect(forecast(readings(1...99, every: 1, weekly: true) { $0 < 82 ? workdays(20)($0) : 80 + ($0 - 82) / 14 }) == nil,
                     "a week's pace that has all but stopped is no pace")
        suite.expect(forecast(readings(1...33, every: 1, weekly: true, workdays(45))) == nil, "a week needs two whole days")
        suite.expect(forecast(readings(100...110, every: 1, weekly: true, workdays(20))) == nil, "a week needs a day of readings")
    }

    private static func history(_ suite: TestSuite) {
        let before = readings(0.1...3, every: 1 / 12) { $0 * 25 }
        suite.expect(forecast(before + [reading(3.1, 3)]) == nil
                        && forecast(readings(0.1...2, every: 1 / 12) { $0 * 25 } + readings(2.1...3.3, every: 1 / 12) { ($0 - 2.1) * 60 })?.runsOut
                            .map { abs($0.timeIntervalSince(at(2.1 + 100 / 60))) < 600 } == true,
                     "a reset in the middle starts the count over")
        suite.expect(forecast(before + [reading(2.95, 71), reading(2.97, 74)])?.runsOut != nil,
                     "sessions a point or two out of step are no reset")
        for hours in stride(from: 1.0, through: 3, by: 0.25) {
            var late = before.filter { $0.observedAt <= at(hours) }
            late.append(reading(hours + 0.02, max(0, (hours * 25).rounded(.down) - 4)))
            late += before.filter { $0.observedAt > at(hours + 0.02) } + [reading(3.05, 76)]
            suite.expect(forecast(late) == forecast(before + [reading(3.05, 76)]), "a late log line changes no forecast (\(hours))")
        }
        let slow = readings(-1...0.6, every: 1 / 60) { ($0 + 1) * 40 }
        suite.expect(slow.indices.allSatisfy { forecast(Array(slow[...$0])) == nil || slow[$0].observedAt > zero },
                     "a clock an hour slow says nothing instead of stopping Bento")
        suite.expect(forecast(before + [reading(3.1, 78, resets: 6)]) == nil, "another account's window starts over")
        var signedOut = AgentLimitHistory()
        before.forEach { _ = signedOut.note($0) }
        signedOut.clear(.codex)
        suite.expect(signedOut == AgentLimitHistory(), "signing out leaves no readings")

        let log = readings(0.1...3, every: 1 / 12, source: .sessionLog) { $0 * 25 }
        suite.expect(forecast(log + [reading(3.02, 75)])?.runsOut != nil, "a check that agrees with the logs keeps their forecast")
        suite.expect(forecast(log + [reading(3.02, 90)]) == nil
                        && forecast(log + [reading(3.02, 90), reading(3.05, 76, source: .sessionLog)]) == nil,
                     "two sources that disagree say nothing")
        suite.expect(forecast([reading(-0.5, 0, resets: 4.5)] + log)?.runsOut != nil,
                     "a check from before the window began does not silence its forecast")
        suite.expect(forecast(before.map { AgentLimits(provider: .codex, windows: $0.windows, observedAt: $0.observedAt, source: .claudeApp) }) == nil
                        && forecast((1...36).map { reading(Double($0) / 12, Double($0) * 2, estimated: true) }) == nil,
                     "a reset Bento placed itself is no ground for a forecast")

        var saved = AgentLimitHistory()
        for minute in 1...175 { _ = saved.note(reading(Double(minute) / 60, Double(minute) * 25 / 60)) }
        let first = saved.forecasts([.codex: reading(175.0 / 60, 72.9)], now: at(2.92))["session"]!
        let due = saved.shouldWarn("session", first)
        saved.noteWarning("session", first, provider: .codex)
        let loaded = try! JSONDecoder().decode(AgentLimitHistory.self, from: JSONEncoder().encode(saved))
        func later(_ rate: Double) -> AgentLimitForecast? {
            var next = loaded
            var last = reading(0, 0)
            for step in 1...6 {
                last = reading(2.92 + Double(step) / 12, 73 + Double(step) / 12 * rate)
                _ = next.note(last)
            }
            return next.forecasts([.codex: last], now: last.observedAt)["session"]
        }
        suite.expect(due && loaded == saved && !loaded.shouldWarn("session", later(28)!) && loaded.shouldWarn("session", later(52)!),
                     "a window warns once, also across a restart, and again only when it runs out much sooner")
    }

    private static func words(_ suite: TestSuite) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let locale = Locale(identifier: "en_US")
        func say(_ forecast: AgentLimitForecast?, _ now: Double) -> String {
            (forecast?.sentence(now: at(now), calendar: calendar, locale: locale) ?? "").replacingOccurrences(of: "\u{202F}", with: " ")
        }
        suite.expect(say(forecast(readings(0.1...3, every: 1 / 12) { $0 * 25 }), 3)
                        == "At this pace you run out around 12:00 PM, 1 hour before it resets.", "a session is told by the clock")
        let week = forecast(readings(1...82, every: 1, weekly: true, workdays(20)))
        suite.expect(say(week, 82) == "At this pace you run out tomorrow, 3 days before it resets.", "a week is told by the day")

        let days = [6.0, 7].compactMap { week?.moment(at(82 + $0 * 24), now: at(82), calendar: calendar, locale: locale) }
        suite.expect(days == ["around Sunday", "around Jan 25"], "past the coming days a month's limit is told by its date")

        var snapshot = AgentUsageSnapshot()
        let limits = reading(3, 75)
        snapshot.limits[.codex] = reading(2, 75)
        let unsure = LimitForecastCommands.entries(snapshot, now: at(2)).first
        snapshot.limits[.codex] = limits
        let old = LimitForecastCommands.entries(snapshot, now: at(4.1)).first
        snapshot.limits[.codex] = reading(4.8, 40)
        let ending = LimitForecastCommands.entries(snapshot, now: at(4.8)).first
        snapshot.limits[.codex] = limits
        snapshot.forecasts["session"] = forecast(readings(0.1...3, every: 1 / 12) { $0 * 25 })
        let sure = LimitForecastCommands.entries(snapshot, now: at(3)).first
        suite.expect(ending?.subtitle == "Session: 60% left. Resets in 12 minutes.", "near its end a window says when it resets")
        suite.expect(unsure?.subtitle == "Session: 25% left. Too early to tell if it lasts."
                        && old?.subtitle == "Session: 25% left. Last checked 1 hour ago."
                        && sure?.subtitle.hasPrefix("Session: At this pace you run out around ") == true,
                     "the launcher answers when sure, and otherwise says why not")
        suite.expect(["will my limit last", "will my limit last?", "codex limit"].allSatisfy { query in
            guard let sure, let score = CommandBarSearch.score(title: sure.title, keywords: sure.keywords, query: query) else { return false }
            return score > CommandBarSearch.score(title: "Open AI Usage", keywords: "codex claude quota plan credits provider status",
                                                  query: query) ?? 0
        }, "both ways of asking find the answer first")
    }
}
