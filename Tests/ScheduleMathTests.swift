// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Repeat-rule date math for scheduled tasks.
struct ScheduleMathTests {

    let suite: TestSuite

    static func run(_ suite: TestSuite) {
        let tests = Self(suite: suite)
        tests.testFixedDates()
        tests.testWeeklyKeepsTheWeekday()
        tests.testMonthlyStepsOneMonth()
        tests.testWeekdaysSkipsWeekends()
        tests.testCatchesUpAcrossLongGapsInOneCall()
        tests.testResultIsAlwaysStrictlyFuture()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let today = now.addingTimeInterval(-300)
        let lastWeek = Calendar.current.date(byAdding: .day, value: -7, to: today)!
        let recurring = ScheduledTask(name: "Resume", action: .resumeChargeLimit, fireDate: lastWeek, repeatRule: .daily)
        let earlier = ScheduledTask(name: "Pause", action: .pauseCharging, fireDate: now.addingTimeInterval(-600), repeatRule: .once)
        let due = ScheduledTask.due(in: [recurring, earlier], at: now)
        suite.assertEqual(due.map(\.task.id), [earlier.id, recurring.id], "catch up in occurrence order")
        suite.assertEqual(due.last?.latest, today, "use today's repeat to evaluate the catch-up window")
        suite.assertEqual(ScheduleMath.nextFireDate(after: tests.date(2020, 1, 1), rule: 1,
                                                    reference: tests.date(2026, 1, 1), calendar: tests.cal),
                          tests.date(2026, 1, 2), "restoring an old daily schedule must not silently disable it")
    }

    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testFixedDates() {
        let cases: [(Int, Date, Date, Date?)] = [
            (0, date(2026, 1, 1), date(2026, 6, 1), nil),
            (1, date(2026, 1, 1), date(2026, 1, 5), date(2026, 1, 6)),
            (4, date(2026, 1, 1), date(2026, 1, 1, 10), date(2026, 1, 15)),
            (6, date(2026, 3, 10), date(2026, 6, 1), date(2027, 3, 10)),
        ]
        for (rule, start, reference, expected) in cases {
            let next = ScheduleMath.nextFireDate(after: start, rule: rule, reference: reference, calendar: cal)
            suite.assertEqual(next, expected, "rule \(rule)")
        }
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

    func testMonthlyStepsOneMonth() {
        let next = ScheduleMath.nextFireDate(
            after: date(2026, 1, 15), rule: 5, reference: date(2026, 1, 20), calendar: cal)
        suite.assertEqual(next, date(2026, 2, 15))
        let missed = ScheduleMath.occurrences(from: date(2026, 1, 31), rule: 5,
                                              through: date(2026, 3, 1), calendar: cal)
        suite.assertEqual(missed.latest, date(2026, 2, 28))
        suite.assertEqual(missed.next, date(2026, 3, 28), "sleeping through February keeps the same monthly cadence")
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
