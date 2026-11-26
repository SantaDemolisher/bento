// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Repeat-rule date math for scheduled tasks.
struct ScheduleMathTests {

    let suite: TestSuite

    static func run(_ suite: TestSuite) {
        let tests = Self(suite: suite)
        tests.testOnceNeverRepeats()
        tests.testDailyLandsInTheFuture()
        tests.testWeeklyKeepsTheWeekday()
        tests.testBiweeklyStepsTwoWeeks()
        tests.testMonthlyStepsOneMonth()
        tests.testYearlyStepsOneYear()
        tests.testWeekdaysSkipsWeekends()
        tests.testCatchesUpAcrossLongGapsInOneCall()
        tests.testResultIsAlwaysStrictlyFuture()
    }

    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testOnceNeverRepeats() {
        let next = ScheduleMath.nextFireDate(
            after: date(2026, 1, 1), rule: 0, reference: date(2026, 6, 1), calendar: cal)
        suite.assertNil(next)
    }

    func testDailyLandsInTheFuture() {
        let next = ScheduleMath.nextFireDate(
            after: date(2026, 1, 1), rule: 1, reference: date(2026, 1, 5), calendar: cal)
        suite.assertEqual(next, date(2026, 1, 6))
    }

    func testWeeklyKeepsTheWeekday() {
        let start = date(2026, 1, 5)   // Monday
        let next = ScheduleMath.nextFireDate(
            after: start, rule: 3, reference: date(2026, 1, 20), calendar: cal)
        suite.assertNotNil(next)
        suite.assertEqual(cal.component(.weekday, from: next!),
                       cal.component(.weekday, from: start))
        suite.assertGreaterThan(next!, date(2026, 1, 20))
    }

    func testBiweeklyStepsTwoWeeks() {
        let next = ScheduleMath.nextFireDate(
            after: date(2026, 1, 1), rule: 4, reference: date(2026, 1, 1, 10), calendar: cal)
        suite.assertEqual(next, date(2026, 1, 15))
    }

    func testMonthlyStepsOneMonth() {
        let next = ScheduleMath.nextFireDate(
            after: date(2026, 1, 15), rule: 5, reference: date(2026, 1, 20), calendar: cal)
        suite.assertEqual(next, date(2026, 2, 15))
    }

    func testYearlyStepsOneYear() {
        let next = ScheduleMath.nextFireDate(
            after: date(2026, 3, 10), rule: 6, reference: date(2026, 6, 1), calendar: cal)
        suite.assertEqual(next, date(2027, 3, 10))
    }

    func testWeekdaysSkipsWeekends() {
        // Friday 2026-01-02 → next weekday is Monday 2026-01-05.
        let friday = date(2026, 1, 2)
        suite.assertEqual(cal.component(.weekday, from: friday), 6, "sanity: is a Friday")
        let next = ScheduleMath.nextFireDate(
            after: friday, rule: 2, reference: friday, calendar: cal)
        suite.assertNotNil(next)
        suite.assertFalse(cal.isDateInWeekend(next!))
        suite.assertEqual(next, date(2026, 1, 5))
    }

    func testCatchesUpAcrossLongGapsInOneCall() {
        // A daily task untouched for a year still lands just past the reference.
        let next = ScheduleMath.nextFireDate(
            after: date(2025, 1, 1), rule: 1, reference: date(2026, 1, 1), calendar: cal)
        suite.assertNotNil(next)
        suite.assertGreaterThan(next!, date(2026, 1, 1))
        suite.assertLessThan(next!, date(2026, 1, 3), "should not overshoot")
    }

    func testResultIsAlwaysStrictlyFuture() {
        for rule in 1...6 {
            let ref = date(2026, 5, 20)
            let next = ScheduleMath.nextFireDate(
                after: date(2026, 1, 1), rule: rule, reference: ref, calendar: cal)
            suite.assertNotNil(next, "rule \(rule) produced no date")
            suite.assertGreaterThan(next!, ref, "rule \(rule) returned a past date")
        }
    }
}
