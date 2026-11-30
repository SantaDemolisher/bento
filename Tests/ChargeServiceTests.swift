// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
import ServiceManagement

/// The app's production send/acknowledge and sleep paths with two independent,
/// manually completed transports. No XPC connection or SMC device is opened.
enum ChargeServiceTests {
    final class Link {
        var requests: [PowerControlRequest] = []
        var modes: [PowerModeScope] = []
        var probes = 0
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
        func powerStatus(withReply: (Data) -> Void) { probes += 1 }
    }

    enum FanControlService {
        enum Reservation { case reserved(Link), busy, unavailable }
        static var result = Reservation.busy
        static let helperAwaitsRegistration = false
        static let helperVersion = "bundled"
        static func reserveHelperForPowerUpdate(_ completion: (Reservation) -> Void) { completion(result) }
    }
    enum PowerHelperClient {
        struct Registration {
            var status: SMAppService.Status { PowerHelperClient.readStatus() }
            func unregister(_ reply: @escaping (Error?) -> Void) {
                PowerHelperClient.onUnregister()
                reply(nil)
            }
            func register() throws { try PowerHelperClient.onRegister() }
        }
        static var readStatus: () -> SMAppService.Status = { .enabled }
        static var onRegister: () throws -> Void = {}
        static var onUnregister: () -> Void = {}
        static let service = Registration()
    }

    /// Keeps the registered helper's version out of the real preferences.
    enum UserDefaults {
        final class Store {
            var version: String?
            func set(_ value: String, forKey key: String) { version = value }
        }
        static let standard = Store()
    }

    class Fixture {
        enum Access { case setup, approval, ready, update }
        var approvalsOpened = 0
        func readHelperStatus() -> SMAppService.Status { PowerHelperClient.readStatus() }
        func updateAccess() {
            switch readHelperStatus() {
            case .enabled: access = .ready
            case .requiresApproval: access = .approval
            default: access = .setup
            }
        }
        var access = Access.ready, accessRevision = 0
        let worker = DispatchQueue(label: "charge-service-tests")
        var reading = false, canRun = true, verifyingHelper = false, canControl = true
        let probeHelper = Link()
        var battery: BatteryTelemetry?
        var batteryPower = BatteryPowerSupport.State.unavailable
        let testBatteryProperties: [String: Any]? = [
            "CurrentCapacity": 85, "MaxCapacity": 100, "ExternalConnected": true,
        ]
        private var refreshCompletion: (() -> Void)?
        func enqueueRefreshCompletion(_ completion: @escaping () -> Void) { refreshCompletion = completion }
        func completeRefresh() {
            let completion = worker.sync {
                let completion = refreshCompletion
                refreshCompletion = nil
                return completion
            }
            completion?()
        }
        func calibrationRequest(percent: Int, full: Bool) -> (PowerControlRequest, ChargeEngineState)? { nil }
        var replacingHelper = false, registrationRetries = 0
        static func helperProcessIsRunning() -> Bool { false }
        func reregisterStalledHelper(ticket: Int) { registrationRetries += 1 }
        func registerHelper(ticket: Int) {}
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
        var lastScheduledPowerMode: (PowerModeScope, Bool)?
        var scheduledPowerMode: (scope: PowerModeScope, enabled: Bool, logID: UUID)?
        var schedule: [ScheduledTask] = []
        var scheduleLog: [ScheduleLogEntry] = []
        func perform(_ action: ScheduledActionKind) -> Bool { false }
        func led(for state: ChargeEngineState) -> MagSafeLED? { nil }
        func setCalibration(_ value: CalibrationPhase?) { calibration = value }
        func updateConflict(_ conflict: ExternalSMCController?) {}
        func setEnabled(_ value: Bool) { enabled = value }
        func refresh() { refreshes += 1 }
        func save<T: Encodable>(_ value: T, to key: String) {}
    }

    /// macOS refuses the first attempts after the old helper is removed.
    private static func testRegistration(_ suite: TestSuite) {
        struct Refused: Error {}
        let delays = HelperRegistration.retryDelays
        let store = UserDefaults.standard
        HelperRegistration.retryDelays = [0, 0, 0]
        defer {
            HelperRegistration.retryDelays = delays
            PowerHelperClient.readStatus = { .enabled }
            PowerHelperClient.onRegister = {}
            PowerHelperClient.onUnregister = {}
        }
        func update(refusals: Int, refusedStatus: SMAppService.Status = .notRegistered,
                    during: @escaping (Service) -> Void = { _ in }) -> (service: Service, attempts: Int) {
            let service = Service()
            var attempts = 0
            var status = SMAppService.Status.notRegistered
            store.version = nil
            service.access = .update
            service.verifiedHelper = false
            PowerHelperClient.readStatus = { status }
            PowerHelperClient.onRegister = {
                attempts += 1
                if attempts <= refusals { status = refusedStatus; throw Refused() }
                status = .enabled
            }
            FanControlService.result = .reserved(Link())
            service.replaceHelper()
            let deadline = Date().addingTimeInterval(2)
            var told = false
            while service.replacingHelper, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
                if attempts > 0, !told { told = true; during(service) }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            return (service, attempts)
        }

        let once = update(refusals: 1)
        suite.expect(once.attempts == 2 && once.service.access == .ready && once.service.failure == nil
                        && !once.service.replacingHelper && store.version == "bundled",
                     "one click updates the helper even when macOS refuses the first registration")
        let always = update(refusals: .max)
        suite.expect(always.attempts == 4 && always.service.access == .setup && always.service.failure == .writeFailed
                        && !always.service.replacingHelper && store.version == nil,
                     "a helper macOS keeps refusing stops after three retries and says so")
        let approval = update(refusals: .max, refusedStatus: .requiresApproval)
        suite.expect(approval.attempts == 1 && approval.service.access == .approval && approval.service.failure == nil
                        && approval.service.approvalsOpened == 1 && store.version == "bundled",
                     "a helper waiting for approval isn't retried or shown as a failure")
        HelperRegistration.retryDelays = [0.1, 0, 0]
        let removed = update(refusals: 1) { _ in HelperRegistration.cancelPending() }
        suite.expect(removed.attempts == 1 && removed.service.access == .setup && !removed.service.replacingHelper
                        && removed.service.failure == nil && store.version == nil,
                     "removing the helper cancels a retry that would put it back")
        // Removal can finish while macOS is still removing the old helper.
        PowerHelperClient.onUnregister = { HelperRegistration.cancelPending() }
        let replaced = update(refusals: 0)
        suite.expect(replaced.attempts == 0 && replaced.service.access == .setup && !replaced.service.replacingHelper
                        && replaced.service.failure == nil && store.version == nil,
                     "removing the helper during a replacement stops the first registration too")
    }

    static func run(_ suite: TestSuite) {
        testRegistration(suite)
        testRefresh(suite)
        for (properties, policy, full, expected) in [
            (["ExternalConnected": true, "IsCharging": true], ChargeEngineState.charging, false, "Charging"),
            (["ExternalConnected": true, "IsCharging": false], .charging, false, "Power adapter"),
            (["ExternalConnected": false, "AppleRawExternalConnected": true], .charging, false, "On battery"),
            (["ExternalConnected": true, "IsCharging": false], .charging, true, "Fully charged"),
            (["ExternalConnected": true, "IsCharging": false], .pause, false, "Holding at limit"),
            (["ExternalConnected": false, "AppleRawExternalConnected": true], .discharging, false, "Discharging"),
            (["ExternalConnected": false], .exit, false, "On battery"),
            (["ExternalConnected": true], .charging, false, "Waiting for reliable battery or adapter readings."),
            (["IsCharging": false], .charging, false, "Waiting for reliable battery or adapter readings."),
        ] {
            let power = BatteryPowerSupport.state(properties: properties, hasBattery: true)
            suite.assertEqual(BatteryPowerSupport.chargeControlLabel(power: power, policy: policy,
                                                                    full: full, calibration: nil),
                              expected, "charge control describes observed power during \(policy)")
        }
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
        let now = Date()
        service.upsert(ScheduledTask(name: "Power mode", action: .enableLowPowerMode,
                                     fireDate: now, repeatRule: .once))
        service.runSchedule(now: now)
        service.physicalPowerModeScope = .battery
        service.currentPowerModeScope = .battery
        service.syncPowerMode()
        suite.assertEqual(service.modeHelper.modes.last, .adapter, "a delayed scheduled write keeps its intended profile")
        suite.expect(service.scheduleLog.map(\.outcome) == ["Started"] && service.schedule.first?.enabled == false,
                     "a once-only occurrence is logged at once, so quitting can't lose it")
        service.modeHelper.reply?(PowerControlReply(failure: .writeFailed))
        suite.assertEqual(service.scheduleLog.map(\.outcome), ["Failed"], "helper refusal fails the scheduled occurrence")
        service.runSchedule(now: now.addingTimeInterval(5))
        service.syncPowerMode()
        suite.assertEqual(service.modeHelper.modes, [.adapter, .adapter], "a failed once-only occurrence is never retried")

        service.preferences.catchUp = true
        service.upsert(ScheduledTask(name: "Later power mode", action: .disableLowPowerMode,
                                     fireDate: now.addingTimeInterval(10), repeatRule: .daily))
        service.runSchedule(now: now.addingTimeInterval(920))
        service.syncPowerMode()
        service.modeHelper.reply?(PowerControlReply())
        suite.assertEqual(service.scheduleLog.map(\.outcome), ["Failed", "Caught up"],
                          "a successful catch-up records its own outcome and preserves the earlier failure")
        suite.expect(service.schedule.last?.enabled == true && (service.schedule.last?.fireDate ?? now) > now,
                     "a recurring occurrence advances to its next date")

        let edited = Service()
        edited.runSchedule(now: now)
        edited.upsert(ScheduledTask(name: "Just saved", action: .setChargeLimit, limitValue: 85,
                                    fireDate: now.addingTimeInterval(-30), repeatRule: .once))
        edited.runSchedule(now: now.addingTimeInterval(5))
        suite.expect(edited.preferences.limit == 85 && edited.scheduleLog.map(\.outcome) == ["Started"],
                     "a task saved for the current minute still runs after an earlier scheduler pass")
        edited.runSchedule(now: now.addingTimeInterval(10))
        suite.expect(edited.schedule.first?.enabled == false && edited.scheduleLog.count == 1,
                     "persisting the completed occurrence prevents it from running again")
    }

    private static func testRefresh(_ suite: TestSuite) {
        defer { PowerHelperClient.readStatus = { .enabled } }

        for status: SMAppService.Status in [.enabled, .requiresApproval] {
            let service = RefreshService()
            var readsOnMain: [Bool] = []
            PowerHelperClient.readStatus = {
                readsOnMain.append(Thread.isMainThread)
                return status
            }
            service.refresh()
            service.completeRefresh()
            suite.assertEqual(readsOnMain, [false], "automatic refresh reads helper status once, on the worker")
            if status == .enabled {
                suite.expect(service.helper.requests.count == 1 && service.helper.disconnects == 0,
                             "approved refresh renews the charging lease")
            } else {
                suite.expect(service.access == .approval && !service.verifiedHelper && service.helper.disconnects == 1
                             && service.helper.requests.isEmpty && service.modeHelper.modes.isEmpty
                             && service.probeHelper.probes == 0,
                             "revoked approval stops control in the same refresh without sending anything")
            }
            suite.expect(!service.reading, "a completed refresh clears reading")
        }

        let superseded = RefreshService()
        PowerHelperClient.readStatus = { Thread.isMainThread ? .requiresApproval : .enabled }
        superseded.refresh()
        superseded.worker.sync {}
        superseded.updateAccess()
        superseded.completeRefresh()
        suite.expect(superseded.access == .approval && !superseded.verifiedHelper && !superseded.reading
                     && superseded.helper.disconnects == 1 && superseded.helper.requests.isEmpty
                     && superseded.probeHelper.probes == 0,
                     "a newer explicit denial wins and the in-flight refresh still stops control")

        // Neither a reply that hasn't arrived nor sleep can delay letting go.
        PowerHelperClient.readStatus = { .requiresApproval }
        let busy = RefreshService()
        busy.writing = true
        busy.refresh()
        busy.completeRefresh()
        suite.expect(busy.access == .approval && busy.helper.disconnects == 1 && !busy.writing && !busy.reading,
                     "lost approval stops control while a helper write is outstanding")
        let dozing = RefreshService()
        dozing.refresh()
        dozing.worker.sync {}
        dozing.willSleep()
        dozing.completeRefresh()
        suite.expect(dozing.access == .approval && dozing.sleeping && dozing.helper.disconnects == 1 && !dozing.reading,
                     "lost approval stops control when sleep starts during the read")

        PowerHelperClient.readStatus = { .enabled }
        let probed = RefreshService()
        probed.verifiedHelper = false
        probed.refresh()
        probed.completeRefresh()
        suite.expect(probed.probeHelper.probes == 1 && probed.helper.requests.isEmpty && !probed.reading,
                     "approved but unverified refresh probes before sending a charging request")
        PowerHelperClient.readStatus = { Thread.isMainThread ? .enabled : .requiresApproval }
        probed.refresh()
        probed.worker.sync {}
        probed.probeHelper.reply?(PowerControlReply())
        probed.completeRefresh()
        suite.expect(probed.access == .ready && probed.verifiedHelper && probed.helper.requests.count == 1
                     && !probed.reading, "a newer protocol check approves the helper and keeps the lease")

        PowerHelperClient.readStatus = { .enabled }
        let blockRefresh: [(RefreshService) -> Void] = [
            { $0.canRun = false }, { $0.willSleep() }, { $0.stopControl(); $0.replacingHelper = true },
            { $0.stopControl(); $0.suspendedForRemoval = true },
        ]
        for block in blockRefresh {
            let service = RefreshService()
            service.refresh()
            block(service)
            service.completeRefresh()
            suite.expect(!service.reading && service.helper.requests.isEmpty && service.probeHelper.probes == 0,
                         "a blocked main-thread continuation clears reading and sends nothing")
        }

        let woke = RefreshService()
        woke.refresh()
        woke.willSleep()
        woke.didWake()
        woke.completeRefresh()
        suite.expect(!woke.reading && woke.helper.requests.count == 1, "waking joins the in-flight refresh")

        let disabled = RefreshService()
        disabled.refresh()
        disabled.setEnabled(false)
        disabled.stopControl()
        disabled.completeRefresh()
        disabled.completeRefresh()
        suite.expect(!disabled.reading && disabled.helper.requests.isEmpty, "disabling during a refresh releases the lease")

        let reenabled = RefreshService()
        reenabled.refresh()
        reenabled.setEnabled(false)
        reenabled.stopControl()
        reenabled.setEnabled(true)
        reenabled.refresh()
        reenabled.completeRefresh()
        reenabled.completeRefresh()
        suite.expect(!reenabled.reading && reenabled.helper.requests.count == 1,
                     "re-enabling during a refresh still renews the lease")

        // A completed teardown changes the lease generation even if a
        // replacement or failed removal has already cleared its flag.
        let restarted = RefreshService()
        restarted.refresh()
        restarted.worker.sync {}
        restarted.stopControl()
        PowerHelperClient.readStatus = { .requiresApproval }
        restarted.completeRefresh()
        restarted.completeRefresh()
        suite.expect(restarted.access == .approval && !restarted.reading && restarted.helper.requests.isEmpty
                     && restarted.probeHelper.probes == 0,
                     "teardown followed by restart rereads status before reclaiming control")
    }
}
