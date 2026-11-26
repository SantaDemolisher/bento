// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Drives the whole calibration cycle deterministically.
struct CalibrationMachineTests {

    let suite: TestSuite

    static func run(_ suite: TestSuite) {
        let tests = Self(suite: suite)
        tests.testChargesToFullFirst()
        tests.testAdvancesToHoldAtHundred()
        tests.testHoldWaitsForTimer()
        tests.testDischargesToTarget()
        tests.testRestThenRecharge()
        tests.testReturnsToUserLimitAtEnd()
        tests.testUnplugAbortsFromEveryActivePhase()
        tests.testMachineWithoutDischargeHardwareStillCompletes()
        tests.testFullCycleReachesCompletion()
        tests.testNeverChargesAndDischargesAtOnce()
        tests.testFullChargeDetectedWhenRawSoCTopsOutBelow100()
        tests.testStillChargesWhenNotYetFull()
        tests.testRechargePhaseAlsoAcceptsReportedFull()
        tests.testNearlyFullButNotReportedFullKeepsCharging()
        tests.testTricklingAtDisplayedFullCountsAsFull()
    }


    func testChargesToFullFirst() {
        let d = CalibrationMachine.step(CalibrationInput(phase: .chargingToFull, percent: 62))
        suite.assertEqual(d.nextPhase, .chargingToFull)
        suite.assertFalse(d.inhibitCharging)
        suite.assertEqual(d.ceiling, 100, "calibration must override the user's limit")
    }

    func testAdvancesToHoldAtHundred() {
        let d = CalibrationMachine.step(CalibrationInput(phase: .chargingToFull, percent: 100))
        suite.assertEqual(d.nextPhase, .holdingAtFull)
        suite.assertTrue(d.startsHoldTimer)
    }

    func testHoldWaitsForTimer() {
        let waiting = CalibrationMachine.step(
            CalibrationInput(phase: .holdingAtFull, percent: 100, deadlinePassed: false))
        suite.assertEqual(waiting.nextPhase, .holdingAtFull)

        let done = CalibrationMachine.step(
            CalibrationInput(phase: .holdingAtFull, percent: 100, deadlinePassed: true))
        suite.assertEqual(done.nextPhase, .dischargingToLow)
        suite.assertTrue(done.discharge)
        suite.assertTrue(done.inhibitCharging)
    }

    func testDischargesToTarget() {
        let running = CalibrationMachine.step(
            CalibrationInput(phase: .dischargingToLow, percent: 45, dischargeTo: 10))
        suite.assertTrue(running.discharge)
        suite.assertEqual(running.nextPhase, .dischargingToLow)

        let reached = CalibrationMachine.step(
            CalibrationInput(phase: .dischargingToLow, percent: 10, dischargeTo: 10))
        suite.assertEqual(reached.nextPhase, .waitingAtLow)
        suite.assertFalse(reached.discharge, "stop draining once the target is hit")
        suite.assertTrue(reached.startsRestTimer)
    }

    func testRestThenRecharge() {
        let resting = CalibrationMachine.step(
            CalibrationInput(phase: .waitingAtLow, percent: 10, deadlinePassed: false))
        suite.assertEqual(resting.nextPhase, .waitingAtLow)
        suite.assertTrue(resting.inhibitCharging)

        let done = CalibrationMachine.step(
            CalibrationInput(phase: .waitingAtLow, percent: 10, deadlinePassed: true))
        suite.assertEqual(done.nextPhase, .rechargingToFull)
        suite.assertFalse(done.inhibitCharging)
    }

    func testReturnsToUserLimitAtEnd() {
        // Above the limit after the final full charge → drain back down.
        let draining = CalibrationMachine.step(
            CalibrationInput(phase: .returningToLimit, percent: 100, restoreLimit: 80))
        suite.assertTrue(draining.discharge)
        suite.assertEqual(draining.ceiling, 80)
        suite.assertFalse(draining.completed)

        // At the limit → finished.
        let finished = CalibrationMachine.step(
            CalibrationInput(phase: .returningToLimit, percent: 80, restoreLimit: 80))
        suite.assertEqual(finished.nextPhase, .idle)
        suite.assertTrue(finished.completed)
        suite.assertFalse(finished.discharge)
    }

    func testUnplugAbortsFromEveryActivePhase() {
        for phase in CalibrationPhase.allCases where phase != .idle {
            let d = CalibrationMachine.step(CalibrationInput(
                phase: phase, percent: 50, externalConnected: false))
            suite.assertTrue(d.aborted, "\(phase) should abort when unplugged")
            suite.assertEqual(d.nextPhase, .idle)
            suite.assertFalse(d.discharge, "\(phase) must not keep draining unplugged")
            suite.assertFalse(d.inhibitCharging, "\(phase) must hand control back")
        }
    }

    func testMachineWithoutDischargeHardwareStillCompletes() {
        // No adapter-cut key: the drain phase relies on natural use, but the
        // cycle must not deadlock or request an impossible discharge.
        let d = CalibrationMachine.step(CalibrationInput(
            phase: .dischargingToLow, percent: 60, dischargeTo: 10, canDischarge: false))
        suite.assertFalse(d.discharge)
        suite.assertTrue(d.inhibitCharging, "still refuse to charge while draining")
    }

    /// End-to-end simulation of a full cycle with a moving battery.
    func testFullCycleReachesCompletion() {
        var phase = CalibrationPhase.chargingToFull
        var percent = 55
        var ticks = 0
        var sawHold = false, sawDrain = false, sawRest = false, sawRecharge = false
        var completed = false

        while ticks < 5000 && !completed {
            ticks += 1
            // Timers elapse immediately in simulation.
            let input = CalibrationInput(
                phase: phase, percent: percent, dischargeTo: 10,
                restoreLimit: 80, deadlinePassed: true)
            let d = CalibrationMachine.step(input)

            switch d.nextPhase {
            case .holdingAtFull: sawHold = true
            case .dischargingToLow: sawDrain = true
            case .waitingAtLow: sawRest = true
            case .rechargingToFull: sawRecharge = true
            default: break
            }

            // Move the battery according to the decision.
            if d.discharge {
                percent = max(0, percent - 1)
            } else if !d.inhibitCharging {
                percent = min(100, percent + 1)
            }

            phase = d.nextPhase
            completed = d.completed
            suite.assertFalse(d.aborted, "cycle should not abort while plugged in")
        }

        suite.assertTrue(completed, "calibration must terminate (took \(ticks) ticks)")
        suite.assertTrue(sawHold && sawDrain && sawRest && sawRecharge,
                      "every phase should be visited: hold=\(sawHold) drain=\(sawDrain) rest=\(sawRest) recharge=\(sawRecharge)")
        suite.assertEqual(phase, .idle)
        suite.assertLessThanOrEqual(percent, 81, "should settle at the restored limit")
    }

    func testNeverChargesAndDischargesAtOnce() {
        for phase in CalibrationPhase.allCases {
            for percent in stride(from: 0, through: 100, by: 10) {
                for deadline in [true, false] {
                    let d = CalibrationMachine.step(CalibrationInput(
                        phase: phase, percent: percent, deadlinePassed: deadline))
                    if d.discharge {
                        suite.assertTrue(d.inhibitCharging,
                                      "\(phase)@\(percent)% discharges without inhibiting charge")
                    }
                }
            }
        }
    }

    // MARK: - Regressions

    func testFullChargeDetectedWhenRawSoCTopsOutBelow100() {
        // Real hardware reports a raw state of charge of 99 while macOS shows
        // 100% and the battery has stopped taking current. Waiting for a
        // literal 100 left the cycle stuck on "charging to 100%" forever.
        let d = CalibrationMachine.step(CalibrationInput(
            phase: .chargingToFull, percent: 99, fullyCharged: true))
        suite.assertEqual(d.nextPhase, .holdingAtFull)
        suite.assertTrue(d.startsHoldTimer)
    }

    func testStillChargesWhenNotYetFull() {
        let d = CalibrationMachine.step(CalibrationInput(
            phase: .chargingToFull, percent: 99, fullyCharged: false))
        suite.assertEqual(d.nextPhase, .chargingToFull, "99% and still charging is not full")
    }

    func testRechargePhaseAlsoAcceptsReportedFull() {
        let d = CalibrationMachine.step(CalibrationInput(
            phase: .rechargingToFull, percent: 99, fullyCharged: true))
        suite.assertEqual(d.nextPhase, .returningToLimit)
    }

    func testNearlyFullButNotReportedFullKeepsCharging() {
        let d = CalibrationMachine.step(CalibrationInput(
            phase: .chargingToFull, percent: 94, fullyCharged: true))
        suite.assertEqual(d.nextPhase, .chargingToFull,
                       "a 'fully charged' flag at 94% is stale, not a real top-up")
    }

    func testTricklingAtDisplayedFullCountsAsFull() {
        // macOS shows 100%, the raw gauge reads 99 and never climbs higher, and
        // the pack keeps trickling. That is the finish line in practice.
        let d = CalibrationMachine.step(CalibrationInput(
            phase: .chargingToFull, percent: 99, fullyCharged: true))
        suite.assertEqual(d.nextPhase, .holdingAtFull)
    }
}
