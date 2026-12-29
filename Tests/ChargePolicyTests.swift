// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Exercises the charging decision across every feature and their interactions.
struct ChargePolicyTests {

    let suite: TestSuite

    static func run(_ suite: TestSuite) {
        // Each row states only the outputs it constrains. Keep every comparison independent.
        func check(_ why: String, _ input: PolicyInput,
                   inhibitCharging: Bool? = nil, discharge: Bool? = nil, ceiling: Int? = nil,
                   state: ChargeEngineState? = nil, sailingActive: Bool? = nil, heatPaused: Bool? = nil,
                   heatProtectionBegan: Bool? = nil, heatProtectionEnded: Bool? = nil,
                   topUpFinished: Bool? = nil, dischargeFinished: Bool? = nil, line: UInt = #line) {
            let d = ChargePolicy.decide(input)
            if let inhibitCharging { suite.assertEqual(d.inhibitCharging, inhibitCharging, why, line: line) }
            if let discharge { suite.assertEqual(d.discharge, discharge, why, line: line) }
            if let ceiling { suite.assertEqual(d.ceiling, ceiling, why, line: line) }
            if let state { suite.assertEqual(d.state, state, why, line: line) }
            if let sailingActive { suite.assertEqual(d.sailingActive, sailingActive, why, line: line) }
            if let heatPaused { suite.assertEqual(d.heatPaused, heatPaused, why, line: line) }
            if let heatProtectionBegan {
                suite.assertEqual(d.heatProtectionBegan, heatProtectionBegan, why, line: line)
            }
            if let heatProtectionEnded {
                suite.assertEqual(d.heatProtectionEnded, heatProtectionEnded, why, line: line)
            }
            if let topUpFinished { suite.assertEqual(d.topUpFinished, topUpFinished, why, line: line) }
            if let dischargeFinished { suite.assertEqual(d.dischargeFinished, dischargeFinished, why, line: line) }
        }

        let tests = Self(suite: suite)
        check("below the limit it charges", .init(percent: 50, limit: 80),
              inhibitCharging: false, discharge: false, ceiling: 80, state: .charging)
        check("at the limit it holds", .init(percent: 80, limit: 80),
              inhibitCharging: true, discharge: false, state: .pause)
        check("above the limit it waits, and must not drain unless automatic discharge is on",
              .init(percent: 95, limit: 80),
              inhibitCharging: true, discharge: false, state: .pause)
        check("a limit of 100 behaves like a stock Mac", .init(percent: 90, limit: 100),
              inhibitCharging: false, ceiling: 100, state: .charging)
        check("a full battery at a limit of 100 reports a pause", .init(percent: 100, limit: 100),
              state: .pause)
        check("automatic discharge drains to the limit", .init(percent: 95, limit: 80, automaticDischarge: true),
              inhibitCharging: true, discharge: true, state: .discharging)
        check("it cannot force a discharge on battery power",
              .init(percent: 95, externalConnected: false, limit: 80, automaticDischarge: true),
              discharge: false, state: .pause)
        check("automatic discharge needs hardware support",
              .init(percent: 95, limit: 80, automaticDischarge: true, canDischarge: false),
              discharge: false)
        check("at the limit there is nothing left to drain", .init(percent: 80, limit: 80, automaticDischarge: true),
              discharge: false, state: .pause)
        check("sailing starts on reaching the limit",
              .init(percent: 80, limit: 80, sailingEnabled: true, sailingLevel: 5),
              inhibitCharging: true, sailingActive: true)
        check("sailing keeps charging off inside the band",
              .init(percent: 77, limit: 80, sailingEnabled: true, sailingLevel: 5, sailingActive: true),
              inhibitCharging: true, state: .sailing, sailingActive: true)
        check("at limit minus sailing level charging resumes",
              .init(percent: 75, limit: 80, sailingEnabled: true, sailingLevel: 5, sailingActive: true),
              inhibitCharging: false, state: .charging, sailingActive: false)
        check("a huge band would resume at 5%, but below 20% charging always resumes",
              .init(percent: 19, limit: 80, sailingEnabled: true, sailingLevel: 75, sailingActive: true),
              inhibitCharging: false, state: .charging)
        check("25% is still above the 20% floor",
              .init(percent: 25, limit: 80, sailingEnabled: true, sailingLevel: 75, sailingActive: true),
              inhibitCharging: true, state: .sailing)
        check("without sailing it charges normally below the limit",
              .init(percent: 77, limit: 80, sailingEnabled: true, sailingLevel: 5, sailingActive: false),
              inhibitCharging: false, state: .charging)
        check("heat protection pauses at the threshold",
              .init(percent: 50, temperature: 35.0, limit: 80, heatProtectionEnabled: true, maxTemperature: 35),
              inhibitCharging: true, state: .heatProtect, heatPaused: true, heatProtectionBegan: true)
        check("cooled to 34 °C, but the release point is 33 °C",
              .init(percent: 50, temperature: 34.0, limit: 80, heatProtectionEnabled: true, maxTemperature: 35,
                    heatPaused: true),
              inhibitCharging: true, state: .heatProtect)
        check("heat protection releases below 33 °C",
              .init(percent: 50, temperature: 32.9, limit: 80, heatProtectionEnabled: true, maxTemperature: 35,
                    heatPaused: true),
              inhibitCharging: false, state: .charging, heatPaused: false, heatProtectionEnded: true)
        check("turning heat protection off clears a stale pause",
              .init(percent: 50, temperature: 45, limit: 80, heatProtectionEnabled: false, heatPaused: true),
              state: .charging, heatPaused: false)
        check("heat protection outranks a top-up",
              .init(percent: 50, temperature: 40, limit: 80, heatProtectionEnabled: true, maxTemperature: 35,
                    topUpActive: true),
              inhibitCharging: true, state: .heatProtect)
        check("do not add discharge heat to a hot battery",
              .init(percent: 95, temperature: 40, limit: 80, automaticDischarge: true,
                    heatProtectionEnabled: true, maxTemperature: 35),
              discharge: false, state: .heatProtect)
        check("a manual pause pins at the captured percent", .init(percent: 62, limit: 80, pausedAtPercent: 62),
              inhibitCharging: true, ceiling: 62, state: .pause)
        check("a manual pause tops back up to the pinned level", .init(percent: 58, limit: 80, pausedAtPercent: 62),
              inhibitCharging: false, state: .pause)
        check("a manual pause outranks a top-up",
              .init(percent: 62, limit: 80, topUpActive: true, pausedAtPercent: 62),
              inhibitCharging: true, state: .pause)
        check("a top-up charges past the limit", .init(percent: 85, limit: 80, topUpTarget: 100, topUpActive: true),
              inhibitCharging: false, ceiling: 100, state: .topUp)
        check("a finished top-up falls back to the user's limit",
              .init(percent: 100, limit: 80, topUpTarget: 100, topUpActive: true),
              inhibitCharging: true, ceiling: 80, topUpFinished: true)
        check("a top-up honours its own target", .init(percent: 90, limit: 80, topUpTarget: 90, topUpActive: true),
              topUpFinished: true)
        check("a manual discharge runs to its target", .init(percent: 70, limit: 80, manualDischargeTarget: 50),
              inhibitCharging: true, discharge: true, ceiling: 50, state: .discharging)
        check("a manual discharge completes at its target", .init(percent: 50, limit: 80, manualDischargeTarget: 50),
              discharge: false, dischargeFinished: true)
        check("unplugging ends the forced discharge",
              .init(percent: 70, externalConnected: false, limit: 80, manualDischargeTarget: 50),
              discharge: false, dischargeFinished: true)
        tests.testPrecedenceOrderIsHeatPauseTopUpDischarge()
        tests.testNeverChargesAndDischargesSimultaneously()
        tests.testNeverInhibitsChargingWhenDeeplyDischarged()
        tests.testCeilingAlwaysWithinValidRange()
        tests.testDischargeNeverRequestedWithoutAdapter()
        tests.testSailingCycleConvergesAndOscillatesWithinBand()
        check("an unreadable sensor must not be treated as 0 °C",
              .init(percent: 50, temperature: nil, limit: 80, heatProtectionEnabled: true, maxTemperature: 35),
              state: .charging, heatPaused: false, heatProtectionBegan: false)
        check("a sensor that drops out mid-pause cannot claim the battery cooled, so it stays paused",
              .init(percent: 50, temperature: nil, limit: 80, heatProtectionEnabled: true, maxTemperature: 35,
                    heatPaused: true),
              inhibitCharging: true, state: .heatProtect, heatPaused: true, heatProtectionEnded: false)
        check("turning heat protection off clears the pause even with no reading",
              .init(percent: 50, temperature: nil, limit: 80, heatProtectionEnabled: false, heatPaused: true),
              state: .charging, heatPaused: false)
        tests.testDischargeContinuesWhileAdapterRemainsAttached()
        check("a discharge stops once its target is reached",
              .init(percent: 90, limit: 80, manualDischargeTarget: 90),
              discharge: false, dischargeFinished: true)
        check("a discharge ends when the adapter is truly removed",
              .init(percent: 97, externalConnected: false, limit: 80, manualDischargeTarget: 90),
              discharge: false, dischargeFinished: true)
        tests.testLimitIsJudgedOnTheTrueStateOfCharge()
        check("one point below the limit it tops up rather than sit there, since sailing is off",
              .init(percent: 89, limit: 90),
              inhibitCharging: false, ceiling: 90, state: .charging)
    }

    // MARK: - Precedence chain

    func testPrecedenceOrderIsHeatPauseTopUpDischarge() {
        // All overrides at once: heat wins.
        var input = PolicyInput(percent: 90, temperature: 50, limit: 80,
                                heatProtectionEnabled: true, maxTemperature: 35,
                                topUpActive: true, pausedAtPercent: 90,
                                manualDischargeTarget: 60)
        suite.assertEqual(ChargePolicy.decide(input).state, .heatProtect)

        // Heat off: pause wins.
        input.heatProtectionEnabled = false
        suite.assertEqual(ChargePolicy.decide(input).state, .pause)

        // Pause cleared: top-up wins.
        input.pausedAtPercent = nil
        suite.assertEqual(ChargePolicy.decide(input).state, .topUp)

        // Top-up cleared: manual discharge wins.
        input.topUpActive = false
        suite.assertEqual(ChargePolicy.decide(input).state, .discharging)

        // All cleared: plain limit policy.
        input.manualDischargeTarget = nil
        suite.assertEqual(ChargePolicy.decide(input).state, .pause)
    }

    // MARK: - Invariants (property-style sweeps)

    func testNeverChargesAndDischargesSimultaneously() {
        for percent in stride(from: 0, through: 100, by: 5) {
            for limit in [20, 50, 80, 100] {
                for auto in [true, false] {
                    for sailing in [true, false] {
                        let d = ChargePolicy.decide(PolicyInput(
                            percent: percent, limit: limit, automaticDischarge: auto,
                            sailingEnabled: sailing, sailingActive: sailing))
                        if d.discharge {
                            suite.assertTrue(d.inhibitCharging,
                                          "discharging at \(percent)%/limit \(limit) must also inhibit charging")
                        }
                    }
                }
            }
        }
    }

    func testNeverInhibitsChargingWhenDeeplyDischarged() {
        // Whatever the configuration, a nearly empty battery must charge.
        for limit in [20, 40, 60, 80] {
            for sailingLevel in [0, 5, 20, 60] {
                let d = ChargePolicy.decide(PolicyInput(
                    percent: 5, limit: limit, sailingEnabled: true,
                    sailingLevel: sailingLevel, sailingActive: true))
                suite.assertFalse(d.inhibitCharging,
                               "5% must charge (limit \(limit), band \(sailingLevel))")
            }
        }
    }

    func testCeilingAlwaysWithinValidRange() {
        for percent in stride(from: 0, through: 100, by: 10) {
            for limit in [20, 55, 80, 100] {
                let d = ChargePolicy.decide(PolicyInput(
                    percent: percent, limit: limit, sailingEnabled: true, sailingLevel: 10,
                    sailingActive: true))
                suite.assertGreaterThanOrEqual(d.ceiling, 0)
                suite.assertLessThanOrEqual(d.ceiling, 100)
            }
        }
    }

    func testDischargeNeverRequestedWithoutAdapter() {
        for percent in stride(from: 0, through: 100, by: 5) {
            let d = ChargePolicy.decide(PolicyInput(
                percent: percent, externalConnected: false, limit: 50,
                automaticDischarge: true, manualDischargeTarget: 30))
            suite.assertFalse(d.discharge, "no adapter means no forced discharge")
        }
    }

    // MARK: - Convergence

    func testSailingCycleConvergesAndOscillatesWithinBand() {
        // Simulate: start at limit, drift down, recharge — should never leave
        // the band and never thrash between charge/inhibit at the same percent.
        var sailingActive = false
        var percent = 80
        var chargingSteps = 0
        for _ in 0..<200 {
            let d = ChargePolicy.decide(PolicyInput(
                percent: percent, limit: 80, sailingEnabled: true, sailingLevel: 5,
                sailingActive: sailingActive))
            sailingActive = d.sailingActive
            if d.inhibitCharging {
                percent = max(0, percent - 1)          // drifting down
            } else {
                chargingSteps += 1
                percent = min(100, percent + 1)        // charging up
            }
            suite.assertGreaterThanOrEqual(percent, 74, "must not drop below the band")
            suite.assertLessThanOrEqual(percent, 81, "must not exceed the limit")
        }
        suite.assertGreaterThan(chargingSteps, 0, "the cycle should recharge, not stall")
    }

    // MARK: - Regression: self-cancelling discharge

    func testDischargeContinuesWhileAdapterRemainsAttached() {
        // Cutting adapter input makes macOS report ExternalConnected=false.
        var input = PolicyInput(percent: 100, limit: 80, manualDischargeTarget: 90)
        let first = ChargePolicy.decide(input)
        suite.assertTrue(first.discharge)

        // Next tick: still physically plugged in, so keep going.
        input.percent = 97
        let second = ChargePolicy.decide(input)
        suite.assertTrue(second.discharge, "discharge must survive its own side effect")
        suite.assertFalse(second.dischargeFinished)
        suite.assertEqual(second.state, .discharging)
    }

    // MARK: - Regression: which gauge drives the decision

    func testLimitIsJudgedOnTheTrueStateOfCharge() {
        // macOS pins its displayed percentage at 100% while on the adapter, so a limit judged on
        // the displayed value never believes it arrived and keeps draining.
        let atLimit = ChargePolicy.decide(PolicyInput(
            percent: 90, limit: 90, automaticDischarge: true))
        suite.assertFalse(atLimit.discharge, "must stop draining at the limit")
        suite.assertTrue(atLimit.inhibitCharging)
        suite.assertEqual(atLimit.state, .pause)

        let above = ChargePolicy.decide(PolicyInput(
            percent: 91, limit: 90, automaticDischarge: true))
        suite.assertTrue(above.discharge, "one point above the limit still drains")
    }
}
