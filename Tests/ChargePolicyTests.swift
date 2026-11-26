// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Exercises the charging decision across every feature and their interactions.
struct ChargePolicyTests {

    let suite: TestSuite

    static func run(_ suite: TestSuite) {
        let tests = Self(suite: suite)
        tests.testChargesBelowLimit()
        tests.testHoldsAtLimit()
        tests.testStopsAboveLimitWithoutDischarge()
        tests.testLimitOfHundredBehavesLikeStockMac()
        tests.testFullBatteryAtHundredLimitReportsPause()
        tests.testAutomaticDischargeDrainsToLimit()
        tests.testAutomaticDischargeRequiresAdapter()
        tests.testAutomaticDischargeRequiresHardwareSupport()
        tests.testDischargeStopsExactlyAtLimit()
        tests.testSailingArmsOnReachingLimit()
        tests.testSailingKeepsChargingOffInsideTheBand()
        tests.testSailingResumesChargingAtFloorOfBand()
        tests.testSailingNeverHoldsBelowHardFloor()
        tests.testSailingBandClampsToHardFloor()
        tests.testSailingInactiveChargesNormallyBelowLimit()
        tests.testHeatProtectionPausesAtThreshold()
        tests.testHeatProtectionHoldsWithinHysteresisBand()
        tests.testHeatProtectionReleasesBelowHysteresis()
        tests.testHeatProtectionDisabledClearsStalePause()
        tests.testHeatProtectionOutranksTopUp()
        tests.testHeatProtectionOutranksAutomaticDischarge()
        tests.testPausePinsAtCapturedPercent()
        tests.testPauseAllowsChargingIfBatteryDropsBelowPin()
        tests.testPauseOutranksTopUp()
        tests.testTopUpChargesPastLimit()
        tests.testTopUpCompletesAtTarget()
        tests.testTopUpHonorsCustomTarget()
        tests.testManualDischargeRunsToTarget()
        tests.testManualDischargeCompletesAtTarget()
        tests.testManualDischargeAbortsWhenUnplugged()
        tests.testPrecedenceOrderIsHeatPauseTopUpDischarge()
        tests.testNeverChargesAndDischargesSimultaneously()
        tests.testNeverInhibitsChargingWhenDeeplyDischarged()
        tests.testCeilingAlwaysWithinValidRange()
        tests.testDischargeNeverRequestedWithoutAdapter()
        tests.testSailingCycleConvergesAndOscillatesWithinBand()
        tests.testUnknownTemperatureNeverTripsHeatProtection()
        tests.testUnknownTemperatureHoldsAnExistingHeatPause()
        tests.testDisablingHeatProtectionClearsPauseEvenWithUnknownTemperature()
        tests.testDischargeContinuesWhileAdapterRemainsAttached()
        tests.testDischargeStopsOnceTargetReached()
        tests.testDischargeAbortsWhenAdapterTrulyRemoved()
        tests.testLimitIsJudgedOnTheTrueStateOfCharge()
        tests.testDipBelowLimitResumesCharging()
    }


    // MARK: - Basic limit behavior

    func testChargesBelowLimit() {
        let d = ChargePolicy.decide(PolicyInput(percent: 50, limit: 80))
        suite.assertFalse(d.inhibitCharging)
        suite.assertFalse(d.discharge)
        suite.assertEqual(d.state, .charging)
        suite.assertEqual(d.ceiling, 80)
    }

    func testHoldsAtLimit() {
        let d = ChargePolicy.decide(PolicyInput(percent: 80, limit: 80))
        suite.assertTrue(d.inhibitCharging)
        suite.assertFalse(d.discharge)
        suite.assertEqual(d.state, .pause)
    }

    func testStopsAboveLimitWithoutDischarge() {
        let d = ChargePolicy.decide(PolicyInput(percent: 95, limit: 80))
        suite.assertTrue(d.inhibitCharging)
        suite.assertFalse(d.discharge, "must not drain unless automatic discharge is on")
        suite.assertEqual(d.state, .pause)
    }

    func testLimitOfHundredBehavesLikeStockMac() {
        let d = ChargePolicy.decide(PolicyInput(percent: 90, limit: 100))
        suite.assertFalse(d.inhibitCharging)
        suite.assertEqual(d.ceiling, 100)
        suite.assertEqual(d.state, .charging)
    }

    func testFullBatteryAtHundredLimitReportsPause() {
        let d = ChargePolicy.decide(PolicyInput(percent: 100, limit: 100))
        suite.assertEqual(d.state, .pause)
    }

    // MARK: - Automatic discharge

    func testAutomaticDischargeDrainsToLimit() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 95, limit: 80, automaticDischarge: true))
        suite.assertTrue(d.inhibitCharging)
        suite.assertTrue(d.discharge)
        suite.assertEqual(d.state, .discharging)
    }

    func testAutomaticDischargeRequiresAdapter() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 95, externalConnected: false, limit: 80, automaticDischarge: true))
        suite.assertFalse(d.discharge, "cannot force-discharge on battery power")
        suite.assertEqual(d.state, .pause)
    }

    func testAutomaticDischargeRequiresHardwareSupport() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 95, limit: 80, automaticDischarge: true, canDischarge: false))
        suite.assertFalse(d.discharge)
    }

    func testDischargeStopsExactlyAtLimit() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 80, limit: 80, automaticDischarge: true))
        suite.assertFalse(d.discharge, "at the limit there is nothing left to drain")
        suite.assertEqual(d.state, .pause)
    }

    // MARK: - Sailing

    func testSailingArmsOnReachingLimit() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 80, limit: 80, sailingEnabled: true, sailingLevel: 5))
        suite.assertTrue(d.sailingActive)
        suite.assertTrue(d.inhibitCharging)
    }

    func testSailingKeepsChargingOffInsideTheBand() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 77, limit: 80, sailingEnabled: true, sailingLevel: 5,
            sailingActive: true))
        suite.assertTrue(d.inhibitCharging)
        suite.assertEqual(d.state, .sailing)
        suite.assertTrue(d.sailingActive)
    }

    func testSailingResumesChargingAtFloorOfBand() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 75, limit: 80, sailingEnabled: true, sailingLevel: 5,
            sailingActive: true))
        suite.assertFalse(d.inhibitCharging, "at limit-sailingLevel charging resumes")
        suite.assertEqual(d.state, .charging)
        suite.assertFalse(d.sailingActive)
    }

    func testSailingNeverHoldsBelowHardFloor() {
        // Huge band would imply resuming at 5%, but the floor is 20%.
        let d = ChargePolicy.decide(PolicyInput(
            percent: 19, limit: 80, sailingEnabled: true, sailingLevel: 75,
            sailingActive: true))
        suite.assertFalse(d.inhibitCharging, "below 20% charging always resumes")
        suite.assertEqual(d.state, .charging)
    }

    func testSailingBandClampsToHardFloor() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 25, limit: 80, sailingEnabled: true, sailingLevel: 75,
            sailingActive: true))
        suite.assertTrue(d.inhibitCharging, "25% is still above the 20% floor")
        suite.assertEqual(d.state, .sailing)
    }

    func testSailingInactiveChargesNormallyBelowLimit() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 77, limit: 80, sailingEnabled: true, sailingLevel: 5,
            sailingActive: false))
        suite.assertFalse(d.inhibitCharging)
        suite.assertEqual(d.state, .charging)
    }

    // MARK: - Heat protection

    func testHeatProtectionPausesAtThreshold() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, temperature: 35.0, limit: 80,
            heatProtectionEnabled: true, maxTemperature: 35))
        suite.assertTrue(d.inhibitCharging)
        suite.assertEqual(d.state, .heatProtect)
        suite.assertTrue(d.heatPaused)
        suite.assertTrue(d.heatProtectionBegan)
    }

    func testHeatProtectionHoldsWithinHysteresisBand() {
        // Cooled to 34 °C but the release point is 33 °C.
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, temperature: 34.0, limit: 80,
            heatProtectionEnabled: true, maxTemperature: 35, heatPaused: true))
        suite.assertTrue(d.inhibitCharging)
        suite.assertEqual(d.state, .heatProtect)
    }

    func testHeatProtectionReleasesBelowHysteresis() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, temperature: 32.9, limit: 80,
            heatProtectionEnabled: true, maxTemperature: 35, heatPaused: true))
        suite.assertFalse(d.inhibitCharging)
        suite.assertFalse(d.heatPaused)
        suite.assertTrue(d.heatProtectionEnded)
        suite.assertEqual(d.state, .charging)
    }

    func testHeatProtectionDisabledClearsStalePause() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, temperature: 45, limit: 80,
            heatProtectionEnabled: false, heatPaused: true))
        suite.assertFalse(d.heatPaused)
        suite.assertEqual(d.state, .charging)
    }

    func testHeatProtectionOutranksTopUp() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, temperature: 40, limit: 80,
            heatProtectionEnabled: true, maxTemperature: 35, topUpActive: true))
        suite.assertEqual(d.state, .heatProtect)
        suite.assertTrue(d.inhibitCharging)
    }

    func testHeatProtectionOutranksAutomaticDischarge() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 95, temperature: 40, limit: 80, automaticDischarge: true,
            heatProtectionEnabled: true, maxTemperature: 35))
        suite.assertEqual(d.state, .heatProtect)
        suite.assertFalse(d.discharge, "do not add discharge heat to a hot battery")
    }

    // MARK: - Manual pause

    func testPausePinsAtCapturedPercent() {
        let d = ChargePolicy.decide(PolicyInput(percent: 62, limit: 80, pausedAtPercent: 62))
        suite.assertTrue(d.inhibitCharging)
        suite.assertEqual(d.ceiling, 62)
        suite.assertEqual(d.state, .pause)
    }

    func testPauseAllowsChargingIfBatteryDropsBelowPin() {
        let d = ChargePolicy.decide(PolicyInput(percent: 58, limit: 80, pausedAtPercent: 62))
        suite.assertFalse(d.inhibitCharging, "top back up to the pinned level")
        suite.assertEqual(d.state, .pause)
    }

    func testPauseOutranksTopUp() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 62, limit: 80, topUpActive: true, pausedAtPercent: 62))
        suite.assertEqual(d.state, .pause)
        suite.assertTrue(d.inhibitCharging)
    }

    // MARK: - Top up

    func testTopUpChargesPastLimit() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 85, limit: 80, topUpTarget: 100, topUpActive: true))
        suite.assertFalse(d.inhibitCharging)
        suite.assertEqual(d.ceiling, 100)
        suite.assertEqual(d.state, .topUp)
    }

    func testTopUpCompletesAtTarget() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 100, limit: 80, topUpTarget: 100, topUpActive: true))
        suite.assertTrue(d.topUpFinished)
        suite.assertTrue(d.inhibitCharging)
        suite.assertEqual(d.ceiling, 80, "must fall back to the user's limit")
    }

    func testTopUpHonorsCustomTarget() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 90, limit: 80, topUpTarget: 90, topUpActive: true))
        suite.assertTrue(d.topUpFinished)
    }

    // MARK: - Manual discharge

    func testManualDischargeRunsToTarget() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 70, limit: 80, manualDischargeTarget: 50))
        suite.assertTrue(d.discharge)
        suite.assertTrue(d.inhibitCharging)
        suite.assertEqual(d.ceiling, 50)
        suite.assertEqual(d.state, .discharging)
    }

    func testManualDischargeCompletesAtTarget() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, limit: 80, manualDischargeTarget: 50))
        suite.assertTrue(d.dischargeFinished)
        suite.assertFalse(d.discharge)
    }

    func testManualDischargeAbortsWhenUnplugged() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 70, externalConnected: false, limit: 80, manualDischargeTarget: 50))
        suite.assertFalse(d.discharge)
        suite.assertTrue(d.dischargeFinished, "unplugging ends the forced discharge")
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

    // MARK: - Unknown temperature (no readable sensor)

    func testUnknownTemperatureNeverTripsHeatProtection() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, temperature: nil, limit: 80,
            heatProtectionEnabled: true, maxTemperature: 35))
        suite.assertFalse(d.heatPaused, "an unreadable sensor must not be treated as 0 °C")
        suite.assertFalse(d.heatProtectionBegan)
        suite.assertEqual(d.state, .charging)
    }

    func testUnknownTemperatureHoldsAnExistingHeatPause() {
        // Sensor drops out mid-pause: stay paused rather than silently
        // resuming charging on a battery last known to be too hot.
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, temperature: nil, limit: 80,
            heatProtectionEnabled: true, maxTemperature: 35, heatPaused: true))
        suite.assertTrue(d.heatPaused)
        suite.assertTrue(d.inhibitCharging)
        suite.assertEqual(d.state, .heatProtect)
        suite.assertFalse(d.heatProtectionEnded, "cannot claim it cooled without a reading")
    }

    func testDisablingHeatProtectionClearsPauseEvenWithUnknownTemperature() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 50, temperature: nil, limit: 80,
            heatProtectionEnabled: false, heatPaused: true))
        suite.assertFalse(d.heatPaused)
        suite.assertEqual(d.state, .charging)
    }

    // MARK: - Regression: self-cancelling discharge

    func testDischargeContinuesWhileAdapterRemainsAttached() {
        // Cutting adapter input makes macOS report ExternalConnected=false.
        // The engine must judge on *physical* adapter presence, or the very
        // act of discharging aborts the discharge one tick later.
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

    func testDischargeStopsOnceTargetReached() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 90, limit: 80, manualDischargeTarget: 90))
        suite.assertFalse(d.discharge)
        suite.assertTrue(d.dischargeFinished)
    }

    func testDischargeAbortsWhenAdapterTrulyRemoved() {
        let d = ChargePolicy.decide(PolicyInput(
            percent: 97, externalConnected: false, limit: 80, manualDischargeTarget: 90))
        suite.assertFalse(d.discharge)
        suite.assertTrue(d.dischargeFinished)
    }

    // MARK: - Regression: which gauge drives the decision

    func testLimitIsJudgedOnTheTrueStateOfCharge() {
        // macOS pins its displayed percentage at 100% while on the adapter, so
        // a limit judged on the displayed value never believes it arrived and
        // keeps draining. The engine feeds the raw gauge in; this asserts the
        // policy stops the moment the *given* percentage reaches the limit.
        let atLimit = ChargePolicy.decide(PolicyInput(
            percent: 90, limit: 90, automaticDischarge: true))
        suite.assertFalse(atLimit.discharge, "must stop draining at the limit")
        suite.assertTrue(atLimit.inhibitCharging)
        suite.assertEqual(atLimit.state, .pause)

        let above = ChargePolicy.decide(PolicyInput(
            percent: 91, limit: 90, automaticDischarge: true))
        suite.assertTrue(above.discharge, "one point above the limit still drains")
    }

    func testDipBelowLimitResumesCharging() {
        // Natural use drops the pack a point below the limit; it should top up
        // rather than sit there, since sailing is off.
        let d = ChargePolicy.decide(PolicyInput(percent: 89, limit: 90))
        suite.assertFalse(d.inhibitCharging)
        suite.assertEqual(d.state, .charging)
        suite.assertEqual(d.ceiling, 90)
    }
}
