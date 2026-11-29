// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// One feature must never silently undo another: Focus sessions and Do Not
/// Disturb, Home routines and Keep Awake, Bento's own battery discharge and
/// everything that watches the power source.
enum CrossFeatureConflictTests {
    static func run(_ suite: TestSuite) {
        dndOwnership(suite)
        routineKeepAwake(suite)
        dischargeOnAdapter(suite)
    }

    private static func dndOwnership(_ suite: TestSuite) {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

        var plain = FocusDNDOwnership()
        suite.expect(plain.begin(start: " DND On ", end: " DND Off ", now: now) == "DND On",
                     "a session with no other Focus runs its start shortcut")
        suite.expect(plain.begin(start: "DND On", end: "DND Off", now: now) == nil,
                     "an owned Do Not Disturb is not started twice")
        suite.expect(plain.release() == "DND Off", "a pause undoes the Focus the session set")
        suite.expect(plain.release() == nil && plain.sessionEnded() == nil,
                     "the end shortcut runs once per start shortcut")

        var never = FocusDNDOwnership()
        suite.expect(never.release() == nil && never.sessionEnded() == nil,
                     "a session that never ran its start shortcut never runs the end shortcut")
        suite.expect(never.begin(start: "  ", end: "DND Off", now: now) == nil && never.sessionEnded() == nil,
                     "no start shortcut means no end shortcut either")

        var noEnd = FocusDNDOwnership()
        _ = noEnd.begin(start: "DND On", end: "", now: now)
        suite.expect(noEnd.release() == nil, "an empty end shortcut runs nothing")

        var before = FocusDNDOwnership()
        before.noteFocusSetElsewhere(at: now, sessionLive: false)
        suite.expect(before.begin(start: "DND On", end: "DND Off", now: now.addingTimeInterval(60)) == nil,
                     "a session starting after a routine's Focus step leaves that Focus alone")
        suite.expect(before.release() == nil, "pausing does not switch off a routine's Focus")
        suite.expect(before.begin(start: "DND On", end: "DND Off", now: now.addingTimeInterval(9 * 3600)) == nil,
                     "the claim holds for the whole session it overlapped, past its lifetime")
        suite.expect(before.sessionEnded() == nil, "ending does not switch off a routine's Focus")
        suite.expect(before.begin(start: "DND On", end: "DND Off", now: now.addingTimeInterval(10 * 3600)) == "DND On",
                     "the next session owns Do Not Disturb again")

        var during = FocusDNDOwnership()
        _ = during.begin(start: "DND On", end: "DND Off", now: now)
        during.noteFocusSetElsewhere(at: now.addingTimeInterval(60), sessionLive: true)
        suite.expect(during.release() == nil,
                     "a routine's Focus step mid-session is not undone by a pause")
        suite.expect(during.begin(start: "DND On", end: "DND Off", now: now.addingTimeInterval(120)) == nil,
                     "resuming does not run the start shortcut over a routine's Focus")
        suite.expect(during.sessionEnded() == nil, "ending leaves the routine's Focus on")

        var stale = FocusDNDOwnership()
        stale.noteFocusSetElsewhere(at: now, sessionLive: false)
        suite.expect(stale.focusSetElsewhere(at: now.addingTimeInterval(FocusDNDOwnership.claimLifetime - 1))
                     && !stale.focusSetElsewhere(at: now.addingTimeInterval(FocusDNDOwnership.claimLifetime)),
                     "a routine's Focus outside any session stops blocking after its lifetime")
        suite.expect(stale.begin(start: "DND On", end: "DND Off", now: now.addingTimeInterval(9 * 3600)) == "DND On",
                     "a session long after an unrelated routine still sets Do Not Disturb")
    }

    private static func routineKeepAwake(_ suite: TestSuite) {
        typealias Coordination = KeepAwakeCoordination
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func minutes(_ value: Int) -> Date { now.addingTimeInterval(TimeInterval(value) * 60) }

        suite.expect(Coordination.routineAction(minutes: 45, now: now, isActive: false, currentEnd: nil)
                     == .start(end: minutes(45)),
                     "a routine keeps the step's exact length, not a preset")
        suite.expect(Coordination.routineAction(minutes: 0, now: now, isActive: false, currentEnd: nil)
                     == .start(end: nil), "a step of 0 minutes keeps awake until stopped")
        suite.expect(Coordination.routineAction(minutes: 30, now: now, isActive: true, currentEnd: nil) == .keep,
                     "a routine never puts an end on a session without one")
        suite.expect(Coordination.routineAction(minutes: 30, now: now, isActive: true, currentEnd: minutes(240)) == .keep,
                     "a routine never shortens a longer timed session")
        suite.expect(Coordination.routineAction(minutes: 120, now: now, isActive: true, currentEnd: minutes(30))
                     == .extend(to: minutes(120)), "a routine extends a shorter session to its own length")
        suite.expect(Coordination.routineAction(minutes: 0, now: now, isActive: true, currentEnd: minutes(30))
                     == .extend(to: nil), "an until-stopped step lifts a running session's end")
        suite.expect(Coordination.routineAction(minutes: 30, now: now, isActive: true, currentEnd: minutes(30)) == .keep,
                     "an equal end changes nothing")

        // The production session code, run against the Keep Awake fixture.
        typealias C = KeepAwakeLidSleepContract
        let prefs = C.UserDefaults.standard
        func saved(_ service: C.Service) -> Bool {
            prefs.integer(forKey: C.DefaultsKey.defaultDuration) == 60
                && prefs.bool(forKey: C.DefaultsKey.keepAwakeSwitchUsesUntil)
        }
        func userSetup() -> C.Service {
            let service = C.reset()
            service.clamshellPreferred = false
            prefs.set(60, forKey: C.DefaultsKey.defaultDuration)
            prefs.set(true, forKey: C.DefaultsKey.keepAwakeSwitchUsesUntil)
            return service
        }

        let idle = userSetup()
        idle.activateForRoutine(minutes: 45)
        let idleEnd = idle.endDate.map { $0.timeIntervalSinceNow } ?? 0
        suite.expect(idle.isActive && (44 * 60...45 * 60).contains(idleEnd) && saved(idle),
                     "a routine's 45-minute step runs 45 minutes and leaves the saved pick alone")
        idle.deactivate(reason: .manual)

        let open = userSetup()
        open.activate(until: Date().addingTimeInterval(8 * 3600))
        let openEnd = open.endDate
        prefs.set(60, forKey: C.DefaultsKey.defaultDuration)
        open.activateForRoutine(minutes: 30)
        suite.expect(open.isActive && open.endDate == openEnd && saved(open),
                     "a routine never shortens a longer session the user started")
        open.deactivate(reason: .manual)

        let automatic = userSetup()
        automatic.recoveryCompleted = true
        automatic.enabledConditions = [.power]
        automatic.matchingConditions = [.power]
        automatic.evaluateAutomation()
        automatic.activateForRoutine(minutes: 45)
        automatic.matchingConditions = []
        automatic.evaluateAutomation()
        suite.expect(automatic.isActive && automatic.assertionsHeld && automatic.sessionTrigger == .manual
                     && (automatic.endDate?.timeIntervalSinceNow ?? 0) > 44 * 60 && saved(automatic),
                     "a routine keeps its 45 minutes when the automatic power condition clears")
        automatic.deactivate(reason: .manual)

        let indefinite = userSetup()
        indefinite.activateForRoutine(minutes: 0)
        indefinite.activateForRoutine(minutes: 30)
        suite.expect(indefinite.isActive && indefinite.endDate == nil && saved(indefinite),
                     "a routine never puts an end on a session until stopped")
        indefinite.deactivate(reason: .manual)

        let short = userSetup()
        short.activate(until: Date().addingTimeInterval(10 * 60))
        prefs.set(60, forKey: C.DefaultsKey.defaultDuration)
        short.activateForRoutine(minutes: 120)
        let shortEnd = short.endDate.map { $0.timeIntervalSinceNow } ?? 0
        suite.expect(short.isActive && (119 * 60...120 * 60).contains(shortEnd) && saved(short),
                     "a routine lengthens a shorter session without recording a pick")
        short.deactivate(reason: .manual)
    }

    private static func dischargeOnAdapter(_ suite: TestSuite) {
        typealias Coordination = KeepAwakeCoordination
        for state in [ChargeEngineState.discharging, .calibration] {
            suite.expect(Coordination.isBentoDischargeOnAdapter(state: state, adapterPresent: true),
                         "\(state.rawValue) with the adapter connected is Bento's own discharge")
            suite.expect(!Coordination.isBentoDischargeOnAdapter(state: state, adapterPresent: false),
                         "\(state.rawValue) without an adapter is real battery use")
        }
        for state in [ChargeEngineState.charging, .pause, .sailing, .topUp, .heatProtect, .intelMode, .exit] {
            suite.expect(!Coordination.isBentoDischargeOnAdapter(state: state, adapterPresent: true),
                         "\(state.rawValue) is not a discharge")
        }
        suite.expect(Coordination.onExternalPower(reported: false, bentoDischargeOnAdapter: true)
                     && !Coordination.onBattery(reported: true, bentoDischargeOnAdapter: true),
                     "Bento draining on the adapter counts as external power, not battery")
        suite.expect(!Coordination.onExternalPower(reported: false, bentoDischargeOnAdapter: false)
                     && Coordination.onBattery(reported: true, bentoDischargeOnAdapter: false),
                     "a real unplug stays battery")
        suite.expect(!Coordination.onExternalPower(reported: false, bentoDischargeOnAdapter: false)
                     && !Coordination.onBattery(reported: false, bentoDischargeOnAdapter: false),
                     "an unknown source answers neither")

        // The production automation and battery protection, run against the fixture.
        typealias C = KeepAwakeLidSleepContract
        defer { C.Service.bentoDischarge = false }
        let powered = C.reset()
        powered.clamshellPreferred = false
        powered.recoveryCompleted = true
        powered.enabledConditions = [.power]
        powered.matchingConditions = [.power]
        powered.evaluateAutomation()
        C.Service.bentoDischarge = true
        powered.matchingConditions = []
        powered.evaluateAutomation()
        suite.expect(powered.isActive && powered.sessionTrigger == .automation,
                     "Bento's own discharge on the adapter does not end Keep Awake while on power")
        C.Service.bentoDischarge = false
        powered.evaluateAutomation()
        suite.expect(!powered.isActive, "a real unplug still ends Keep Awake while on power")

        let calibrating = C.reset()
        calibrating.clamshellPreferred = false
        C.UserDefaults.standard.set(10, forKey: C.DefaultsKey.batteryLimit)
        C.SystemInfo.battery = (isOnBattery: true, percent: 8)
        C.Service.bentoDischarge = true
        calibrating.activate(minutes: 0)
        suite.expect(calibrating.isActive && calibrating.batteryProtectionPercent() == nil,
                     "a calibration draining below the battery limit on the adapter leaves Keep Awake on")
        C.Service.bentoDischarge = false
        suite.expect(calibrating.batteryProtectionPercent() == 8,
                     "battery protection still applies once really on battery")
        calibrating.deactivate(reason: .manual)
        C.SystemInfo.battery = nil
    }
}
