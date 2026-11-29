// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The app's production send/acknowledge and sleep paths with two independent,
/// manually completed transports. No XPC connection or SMC device is opened.
enum ChargeServiceTests {
    final class Link {
        var requests: [PowerControlRequest] = []
        var modes: [PowerModeScope] = []
        var reply: ((PowerControlReply?) -> Void)?
        var disconnects = 0

        func disconnect() { disconnects += 1 }
        func invalidate() {}
        func send(_ operation: (Link, (Data) -> Void) -> Void, completion: @escaping (PowerControlReply?) -> Void) {
            reply = completion
            operation(self, { _ in })
        }
        func applyPowerControl(_ data: Data, withReply: (Data) -> Void) {
            if let request = try? JSONDecoder().decode(PowerControlRequest.self, from: data) { requests.append(request) }
        }
        func setLowPowerMode(_ enabled: Bool, scope: String, withReply: (Data) -> Void) {
            if let scope = PowerModeScope(rawValue: scope) { modes.append(scope) }
        }
    }

    enum FanControlService {
        enum Reservation { case reserved(Link), busy, unavailable }
        static var result = Reservation.busy
        static func reserveHelperForPowerUpdate(_ completion: (Reservation) -> Void) { completion(result) }
    }
    enum PowerHelperClient {
        struct Registration { func unregister(_ reply: @escaping (Error?) -> Void) { reply(nil) } }
        static let service = Registration()
    }

    class Fixture {
        var replacingHelper = false, registrationRetries = 0
        static func helperProcessIsRunning() -> Bool { false }
        func reregisterStalledHelper() { registrationRetries += 1 }
        func registerHelper() {}
        let helper = Link(), modeHelper = Link()
        var writing = false, writingMode = false, sleeping = false, suspendedForRemoval = false
        var verifiedHelper = true, enabled = true, canUseAdapterActions = true
        var topUp = false, holdingTopUp = false, discharge = false, hasOverride = false
        var sailing = false, heatPaused = false, lowPowerMode = false, lowPowerModeFailed = false
        var generation = 0, refreshes = 0
        var calibration: CalibrationPhase?, pausedAt: Int?, percent: Int? = 85
        var lastRequest: PowerControlRequest?, failure: PowerControlFailure?
        var state = ChargeEngineState.exit
        var capabilities = PowerControlCapabilities(backend: .native, canDischarge: true)
        var preferences = ChargingPreferences()
        var effectiveLimit: Int { preferences.limit }
        var currentPowerModeScope: PowerModeScope? = .adapter
        var physicalPowerModeScope: PowerModeScope? = .adapter
        var manualModeSource: PowerModeScope?
        var lastScheduledPowerMode: (PowerModeScope, Bool)?, scheduledPowerMode: (PowerModeScope, Bool)?
        func led(for state: ChargeEngineState) -> MagSafeLED? { nil }
        func setCalibration(_ value: CalibrationPhase?) { calibration = value }
        func updateConflict(_ conflict: ExternalSMCController) {}
        func setEnabled(_ value: Bool) { enabled = value }
        func refresh() { refreshes += 1 }
        func save(_ preferences: ChargingPreferences, to key: String) {}
    }

    static func run(_ suite: TestSuite) {
        let update = Service()
        FanControlService.result = .busy
        update.replaceHelper()
        suite.expect(update.failure == .busy && update.registrationRetries == 0,
                     "a helper refusal or timeout can never unregister a busy daemon, even with no visible PID")
        FanControlService.result = .unavailable
        update.replaceHelper()
        suite.expect(update.registrationRetries == 1, "a confirmed transport failure still permits stalled-registration recovery")

        let service = Service()
        service.preferences.pauseWhileSleeping = true
        let normal = PowerControlRequest(ceiling: 90, inhibitCharging: false, discharge: false, keepAwake: true)
        service.apply(normal, state: .charging)
        service.willSleep()
        suite.assertEqual(service.state, .exit, "charging is not published before the helper accepts it")
        service.helper.reply?(PowerControlReply())
        let held = service.helper.requests.last
        suite.expect(service.helper.requests.count == 2 && held?.holdThroughSleep == true && held?.keepAwake == false
                     && held?.ceiling == service.effectiveLimit, "sleep during a write sends the hold after its ACK")
        service.didWake()
        let refreshes = service.refreshes
        service.helper.reply?(PowerControlReply())
        suite.assertEqual(service.refreshes, refreshes + 1, "wake during handoff refreshes after its late ACK")

        service.apply(normal, state: .charging)
        service.helper.reply?(nil)
        suite.expect(!service.verifiedHelper && !service.writing && service.state == .exit,
                     "a lost charge reply releases the lease for a fresh probe")
        service.apply(normal, state: .charging)
        service.stopControl()
        service.helper.reply?(PowerControlReply())
        suite.expect(service.lastRequest == nil && service.state == .exit, "a retired session ignores late success")

        service.calibration = .dischargingToLow
        service.apply(normal)
        service.helper.reply?(PowerControlReply(failure: .telemetry, adapterDisconnected: true))
        suite.expect(service.calibration == nil, "a watchdog-observed unplug cancels calibration even after replug")

        let full = BatteryTelemetry(properties: ["CurrentCapacity": 100, "MaxCapacity": 100, "ExternalConnected": true], smc: nil)
        service.preferences.automaticDischarge = true
        service.topUp = true
        _ = service.normalRequest(percent: 99, battery: full)
        let afterTopUp = service.normalRequest(percent: 99, battery: full)
        suite.expect(!afterTopUp.0.discharge && service.hasOverride, "automatic discharge preserves a trip top-up")
        service.clearOverrides()
        suite.assertTrue(service.normalRequest(percent: 99, battery: full).0.discharge, "resume restores automatic discharge")

        service.manualModeSource = .adapter
        service.update { $0.adapterMode = .lowPower }
        service.syncPowerMode()
        suite.assertEqual(service.modeHelper.modes, [.adapter], "editing the profile supersedes a manual override")
        let disconnects = service.helper.disconnects
        service.modeHelper.reply?(nil)
        suite.expect(service.helper.disconnects == disconnects && service.lastScheduledPowerMode == nil
                     && service.lowPowerModeFailed && service.failure == .telemetry,
                     "a pmset failure retries independently of the charging lease")
        service.scheduledPowerMode = (.adapter, true)
        service.physicalPowerModeScope = .battery
        service.currentPowerModeScope = .battery
        service.syncPowerMode()
        suite.assertEqual(service.modeHelper.modes.last, .adapter, "a delayed scheduled write keeps its intended profile")
    }
}
