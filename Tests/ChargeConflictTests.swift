// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento: charging features must not undo each other — calibration vs the
/// limit and heat protection, sleep vs top-up and discharge, schedules vs
/// sleep, and the macOS limiter's 80–100% range.
enum ChargeConflictTests {
    static func run(_ suite: TestSuite) {
        // macOS's own limiter only holds 80–100%.
        suite.assertEqual(ChargeLimitRange.range(for: .native), 80...100)
        suite.assertEqual(ChargeLimitRange.range(for: .smc), 20...100)
        suite.assertEqual(ChargeLimitRange.clamp(60, backend: .native), 80, "native lifts a low limit to 80")
        suite.assertEqual(ChargeLimitRange.clamp(89, backend: .native), 89, "native keeps any 80–100 value")
        suite.assertEqual(ChargeLimitRange.clamp(60, backend: .smc), 60)
        // macOS turns its limiter off at 100%, so 100% must be "off" for the
        // read-back to match.
        suite.assertEqual(PowerHardware.macOSLimit(for: 100), .absent, "100% turns macOS's limit off")
        suite.assertEqual(PowerHardware.macOSLimit(for: 47), .integer(80), "a pause below 80 holds at macOS's floor")
        suite.assertEqual(PowerHardware.macOSLimit(for: 89), .integer(89))
        suite.assertEqual(PowerHardware.macOSLimit(for: PowerControlRequest(
            ceiling: 89, inhibitCharging: true, discharge: true, keepAwake: true)), .absent,
                          "macOS's limit is off during a discharge so it can't hold the adapter off afterwards")

        // Calibration asks for 100%, whatever the limit is.
        let charging = CalibrationMachine.step(CalibrationInput(phase: .chargingToFull, percent: 90, restoreLimit: 90))
        suite.assertEqual(charging.ceiling, 100, "calibration ceiling is not capped by a 90% limit")
        suite.assertFalse(charging.inhibitCharging)

        // Heat protection pauses calibration's charge and hold phases only.
        suite.assertTrue(CalibrationHeat.paused(phase: .chargingToFull, temperature: 36, enabled: true,
                                                maximum: 35, wasPaused: false))
        suite.assertFalse(CalibrationHeat.paused(phase: .dischargingToLow, temperature: 40, enabled: true,
                                                 maximum: 35, wasPaused: false), "draining cools, so it continues")
        suite.assertFalse(CalibrationHeat.paused(phase: .holdingAtFull, temperature: 40, enabled: false,
                                                 maximum: 35, wasPaused: false), "off means off")
        suite.assertTrue(CalibrationHeat.paused(phase: .holdingAtFull, temperature: 34, enabled: true,
                                                maximum: 35, wasPaused: true), "stays paused inside the hysteresis")
        suite.assertFalse(CalibrationHeat.paused(phase: .holdingAtFull, temperature: 32.5, enabled: true,
                                                 maximum: 35, wasPaused: true), "resumes once cooled")
        suite.assertTrue(CalibrationHeat.paused(phase: .rechargingToFull, temperature: nil, enabled: true,
                                                maximum: 35, wasPaused: true), "no reading keeps a pause")

        let atLow = CalibrationInput(phase: .dischargingToLow, percent: 20, dischargeTo: 20, canHoldAtLow: false)
        suite.assertEqual(CalibrationMachine.step(atLow).nextPhase, .rechargingToFull,
                          "the native limiter starts recharging at 20%; it cannot rest there")
        var storedRest = atLow
        storedRest.phase = .waitingAtLow
        suite.assertEqual(CalibrationMachine.step(storedRest).ceiling, 100, "resume a legacy native rest")
        let hotStart = Date(timeIntervalSince1970: 10_000)
        var deadline: Date? = hotStart.addingTimeInterval(3000)
        var remaining: TimeInterval?
        CalibrationHeat.updateHold(deadline: &deadline, remaining: &remaining, paused: true, now: hotStart)
        let cooled = hotStart.addingTimeInterval(3600)
        CalibrationHeat.updateHold(deadline: &deadline, remaining: &remaining, paused: true, now: cooled)
        CalibrationHeat.updateHold(deadline: &deadline, remaining: &remaining, paused: false, now: cooled)
        suite.assertEqual(deadline, cooled.addingTimeInterval(3000), "hot time does not count toward the full hold")

        // Sleep: a discharge becomes a hold, a top-up keeps charging, and
        // "pause while asleep" never replaces an explicit request.
        let draining = PowerControlRequest(ceiling: 80, inhibitCharging: true, discharge: true, keepAwake: true, led: nil)
        let held = SleepHoldRequest.make(last: draining, pauseForSleep: false, pauseCeiling: 85, pauseLED: nil)
        suite.assertEqual(held?.discharge, false, "no unsupervised discharge while asleep")
        suite.assertEqual(held?.inhibitCharging, true, "the hold keeps charging off")
        suite.assertEqual(held?.keepAwake, false, "sleep handoff releases the maintenance assertion")
        suite.assertEqual(held?.holdThroughSleep, true)
        let toppingUp = PowerControlRequest(ceiling: 100, inhibitCharging: false, discharge: false, keepAwake: false, led: nil)
        let topUpSleep = SleepHoldRequest.make(last: toppingUp, pauseForSleep: false, pauseCeiling: 60, pauseLED: nil)
        suite.assertEqual(topUpSleep?.ceiling, 100, "a top-up continues through sleep")
        suite.assertEqual(topUpSleep?.inhibitCharging, false)
        let pause = SleepHoldRequest.make(last: toppingUp, pauseForSleep: true, pauseCeiling: 60, pauseLED: nil)
        suite.assertEqual(pause?.ceiling, 60, "with nothing else asked for, pause-while-asleep applies")
        suite.assertTrue(SleepHoldRequest.make(last: nil, pauseForSleep: false, pauseCeiling: 60, pauseLED: nil) == nil)
        let encoded = try? JSONEncoder().encode(PowerControlRequest(ceiling: 80, inhibitCharging: true, discharge: false,
                                                                    keepAwake: false, led: nil))
        let legacy = encoded.flatMap { try? JSONDecoder().decode(PowerControlRequest.self, from: $0) }
        suite.assertEqual(legacy?.holdThroughSleep, nil, "requests without the new field still decode")

        // The helper keeps the limit while Bento is asleep, through dark
        // wakes, and lets a hung Bento go after half a day.
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let normal = PowerControlRequest(ceiling: 80, inhibitCharging: true, discharge: false, keepAwake: false, led: nil)
        var hold = PowerSleepHold()
        suite.assertFalse(hold.keeps(now: t0))
        hold.willSleep(at: t0)
        suite.assertTrue(hold.keeps(now: t0.addingTimeInterval(3600)), "asleep: missing heartbeats are expected")
        hold.didPowerOn()
        suite.assertTrue(hold.keeps(now: t0.addingTimeInterval(4 * 3600)), "a dark wake keeps holding")
        suite.assertFalse(hold.keeps(now: t0.addingTimeInterval(PowerSleepHold.cap + 1)), "a hung Bento is let go")
        // A request sent just before the lid closed arrives while asleep.
        hold.willSleep(at: t0)
        let late = hold.adjusted(draining)
        suite.assertEqual(late.discharge, false, "a late request cannot restart a discharge while asleep")
        suite.assertFalse(late.keepAwake, "a queued discharge cannot recreate an idle-sleep assertion")
        hold.applied(late, at: t0)
        suite.assertTrue(hold.keeps(now: t0.addingTimeInterval(60)), "a late request does not end the hold")
        hold.didPowerOn()
        suite.assertEqual(hold.adjusted(normal), normal, "awake requests pass through")
        hold.applied(normal, at: t0)
        suite.assertFalse(hold.keeps(now: t0.addingTimeInterval(60)), "the first awake request ends the hold")

        // Heat protection's old 35 °C default tripped on a battery resting on
        // the charger; it moves to 40 once, and a later 35 is kept.
        func prefs(_ json: String) -> ChargingPreferences { ChargingPreferences.decode(Data(json.utf8)) }
        suite.assertEqual(ChargingPreferences().maximumTemperature, 40)
        suite.assertEqual(prefs(#"{"limit":89,"maximumTemperature":35}"#.replacingOccurrences(of: "}", with: #","sailing":false,"sailingBand":5,"automaticDischarge":false,"heatProtection":true,"ledMode":"system","keepAwakeUntilLimit":false,"pauseWhileSleeping":false,"batteryMode":"system","adapterMode":"system","catchUp":false}"#)).maximumTemperature, 40,
                          "the untouched old default moves to 40")
        var chosen = ChargingPreferences.decode(nil)
        chosen.maximumTemperature = 35
        let kept = (try? JSONEncoder().encode(chosen)).map { ChargingPreferences.decode($0) }
        suite.assertEqual(kept?.maximumTemperature, 35, "a 35 picked after the update is kept")
        suite.assertEqual(kept?.limit, 80, "other preferences survive the round trip")

        // The adapter must stay "present" while Bento cuts its input to
        // discharge: AC-W is si8, -1 unplugged and >0 with an adapter.
        suite.assertEqual(SMCValueCodec.decode([255], type: "si8 "), -1, "unplugged reads -1")
        suite.assertEqual(SMCValueCodec.decode([3], type: "si8 "), 3, "a cut adapter still reads its wattage index")

        let full = ChargePolicy.decide(PolicyInput(percent: 99, limit: 100, fullyCharged: true))
        suite.assertEqual(full.state, .pause, "the full battery no longer needs keep-awake at a 100% limit")
        let hotTopUp = ChargePolicy.decide(PolicyInput(percent: 96, temperature: 45, limit: 100,
                                                       heatProtectionEnabled: true, topUpActive: true, fullyCharged: true))
        suite.assertEqual(hotTopUp.ceiling, 96, "reported full does not raise the native heat-protection ceiling")
        let above = ChargePolicy.decide(PolicyInput(percent: 81, limit: 80, sailingEnabled: true))
        let below = ChargePolicy.decide(PolicyInput(percent: 79, limit: 80, sailingEnabled: true,
                                                   sailingActive: above.sailingActive))
        suite.assertEqual(below.state, .sailing, "a sample can cross the limit between five-second ticks")

        let hot = BatteryTelemetry(properties: ["VirtualTemperature": 0, "Temperature": 4200], smc: nil)
        suite.assertEqual(hot.temperature, 42, "an invalid virtual reading must not hide a valid hot battery")

        suite.assertFalse(BatteryTelemetry.adapterPresent(wattage: -1, properties: ["ExternalConnected": true]),
                          "a stale registry flag cannot keep a physically unplugged adapter attached")
        suite.assertTrue(BatteryTelemetry.adapterPresent(wattage: 3, properties: ["ExternalConnected": false]))
        suite.assertEqual(ChargeLimitRange.sailingBand(10, limit: 85, backend: .native), 5)
        suite.assertEqual(ChargeLimitRange.sailingBand(5, limit: 80, backend: .native), 0)
        hold.willSleep(at: t0)
        hold.released()
        suite.assertFalse(hold.adjusted(draining).discharge, "releasing a lease does not wake the Mac")

        // Charging tasks the Mac slept through still run.
        suite.assertTrue(ScheduleCatchUp.isChargingTask(.topUp))
        suite.assertTrue(ScheduleCatchUp.isChargingTask(.calibrate))
        suite.assertTrue(ScheduleCatchUp.isChargingTask(.resumeChargeLimit))
        suite.assertFalse(ScheduleCatchUp.isChargingTask(.enableLowPowerMode))
        suite.assertEqual(ScheduledActionKind(rawValue: 7), .resumeChargeLimit, "stored actions keep their numbers")
        suite.assertEqual(ScheduledActionKind(rawValue: 2), .pauseCharging)
    }
}
