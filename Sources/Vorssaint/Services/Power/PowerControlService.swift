// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Darwin
import Combine
import Foundation
import IOKit.ps
import ServiceManagement

/// The AlForno policy and calibration state machine, driven by Bento's
/// unprivileged readings and one lease on its existing SMC helper.
final class PowerControlService: ObservableObject {
    enum Access: Equatable { case setup, approval, ready, update }

    struct Calibration: Codable, Equatable {
        var phase = CalibrationPhase.chargingToFull
        var phaseDeadline: Date?
    }

    static let shared = PowerControlService()

    @Published private(set) var preferences: ChargingPreferences
    @Published private(set) var enabled: Bool
    @Published private(set) var access: Access = .setup
    @Published private(set) var state = ChargeEngineState.exit
    @Published private(set) var capabilities = PowerControlCapabilities()
    @Published private(set) var conflict: ExternalSMCController?
    @Published private(set) var failure: PowerControlFailure?
    @Published private(set) var verifiedHelper = false
    @Published private(set) var battery: BatteryTelemetry?
    @Published private(set) var schedule: [ScheduledTask]
    @Published private(set) var scheduleLog: [ScheduleLogEntry]
    @Published private(set) var calibration: Calibration?
    @Published private(set) var lastCalibration: Date?
    @Published private(set) var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var hasOverride = false

    private let defaults = UserDefaults.standard
    private let worker = DispatchQueue(label: "com.sachinmitra.bento.power.read", qos: .utility)
    private let helper = PowerHelperClient()
    private let modeHelper = PowerHelperClient()
    private let probeHelper = PowerHelperClient()
    private var timer: Timer?
    private var reading = false
    private var writing = false
    private var writingMode = false
    private var verifyingHelper = false
    private var generation = 0
    private var sleeping = false
    private var lastScheduleCheck: Date?
    private var lastScheduledPowerMode: (PowerModeScope, Bool)?
    private var scheduledPowerMode: Bool?
    private var manualModeSource: PowerModeScope?
    private var topUp = false
    private var pausedAt: Int?
    private var discharge = false
    private var sailing = false
    private var heatPaused = false
    /// Bento: the last request the helper accepted, re-sent as the Mac sleeps.
    private var lastRequest: PowerControlRequest?

    private init() {
        enabled = defaults.bool(forKey: DefaultsKey.powerChargingEnabled)
        preferences = ChargingPreferences.decode(defaults.data(forKey: DefaultsKey.powerChargingPreferences))
        schedule = Self.load([ScheduledTask].self, DefaultsKey.powerSchedule) ?? []
        scheduleLog = Self.load([ScheduleLogEntry].self, DefaultsKey.powerScheduleLog) ?? []
        calibration = Self.load(Calibration.self, DefaultsKey.powerCalibration)
        lastCalibration = defaults.object(forKey: DefaultsKey.powerLastCalibration) as? Date
        if lastCalibration == .distantPast { lastCalibration = nil }

        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(powerModeDidChange),
                                               name: .NSProcessInfoPowerStateDidChange, object: nil)
    }

    static func syncFeature() {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.powerChargingEnabled) else { return }
        shared.sync()
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, to key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    private var canRun: Bool {
        #if VORSSAINT_DEVELOPMENT
        if SnapshotRenderer.isRequested(by: CommandLine.arguments) { return false }
        #endif
        return AppFeature.monitorPower.isAvailable && PowerSampler.hasInternalBattery
    }

    var canControl: Bool {
        canRun && enabled && access == .ready && verifiedHelper && conflict == nil && capabilities.backend != nil
    }

    var canUseAdapterActions: Bool { canControl && battery?.adapterPresent == true }
    var percent: Int? { battery?.rawCharge ?? battery?.charge }

    func sync() {
        guard canRun, enabled else {
            timer?.invalidate()
            timer = nil
            stopControl()
            return
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
            timer?.tolerance = 0.25
        }
        refresh()
    }

    func setEnabled(_ value: Bool) {
        guard canRun else { return }
        enabled = value
        defaults.set(value, forKey: DefaultsKey.powerChargingEnabled)
        if !value {
            clearOverrides()
            setCalibration(nil)
            lastScheduleCheck = nil
            lastScheduledPowerMode = nil
            scheduledPowerMode = nil
            manualModeSource = nil
        }
        sync()
    }

    func update(_ change: (inout ChargingPreferences) -> Void) {
        var updated = preferences
        change(&updated)
        preferences = updated
        save(updated, to: DefaultsKey.powerChargingPreferences)
        refresh()
    }

    /// Only the setup button invokes registration. Opening a panel, launching
    /// the app and running automation never ask for administrator credentials.
    func authorize() {
        updateAccess()
        switch access {
        case .approval:
            SMAppService.openSystemSettingsLoginItems()
        case .ready:
            refresh()
        case .update:
            replaceHelper()
        case .setup:
            registerHelper()
        }
    }

    private func registerHelper() {
        do {
            try PowerHelperClient.service.register()
            UserDefaults.standard.set(FanControlService.helperVersion, forKey: DefaultsKey.fanControlHelperVersion)
            access = .setup
            verifiedHelper = false
            failure = nil
        } catch {
            failure = .writeFailed
        }
        updateAccess()
        if access == .approval { SMAppService.openSystemSettingsLoginItems() }
        refresh()
    }

    private func replaceHelper() {
        // Fan control's existing reservation also checks that charging has
        // handed off. Stop this connection before reserving the daemon.
        stopControl()
        FanControlService.reserveHelperForPowerUpdate { [weak self] reservation in
            guard let self else { reservation?.invalidate(); return }
            guard let reservation else {
                // Bento: a registration whose daemon cannot start at all
                // (launchd keeps failing to spawn it, e.g. a stale record
                // after a reinstall) holds no lease or lock to protect, and
                // would otherwise leave "Update…" stuck forever. Re-register.
                if Self.helperProcessIsRunning() { self.failure = .busy } else { self.reregisterStalledHelper() }
                return
            }
            PowerHelperClient.service.unregister { error in
                DispatchQueue.main.async {
                    reservation.invalidate()
                    guard error == nil else { self.failure = .writeFailed; return }
                    self.registerHelper()
                }
            }
        }
    }

    private func reregisterStalledHelper() {
        PowerHelperClient.service.unregister { error in
            DispatchQueue.main.async {
                guard error == nil else { self.failure = .writeFailed; return }
                self.registerHelper()
            }
        }
    }

    /// Whether any process runs the helper's executable. Unprivileged
    /// `proc_pidpath` also sees root daemons, so no subprocess is needed.
    static func helperProcessIsRunning() -> Bool {
        let capacity = Int(proc_listallpids(nil, 0)) + 128
        guard capacity > 128 else { return false }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(Int(max(0, count))) where pid > 0 {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            if (String(cString: path) as NSString).lastPathComponent == FanControlIdentifiers.helperID {
                return true
            }
        }
        return false
    }

    /// Reads the shared helper's registration state on its own, for Set Up:
    /// it must be right even with Monitor Power off or no internal battery.
    func refreshHelperStatus() { updateAccess() }

    private func updateAccess() {
        let status = PowerHelperClient.service.status
        if status == .enabled {
            if access != .update { access = .ready }
        } else {
            verifiedHelper = false
            access = status == .requiresApproval ? .approval : .setup
        }
    }

    func refresh() {
        guard canRun, !reading, !sleeping, !suspendedForRemoval else { return }
        updateAccess()
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        reading = true
        worker.async {
            let smc = SMCClient()
            let sample = BatteryTelemetry.read(smc: smc)
            let detected = ExternalSMCController.active(in: .charging)
            let available = PowerControlCapabilities.detect(smc: smc, hasBattery: sample != nil)
            DispatchQueue.main.async {
                self.reading = false
                self.battery = sample
                self.updateConflict(detected)
                self.capabilities = available
                guard self.canRun, !self.sleeping else { return }
                if self.access == .ready && !self.verifiedHelper {
                    self.verifyPowerProtocol()
                } else if self.enabled {
                    self.tick()
                }
            }
        }
    }

    private func verifyPowerProtocol() {
        guard !verifyingHelper else { return }
        verifyingHelper = true
        probeHelper.send({ $0.powerStatus(withReply: $1) }) { [weak self] reply in
            guard let self else { return }
            self.verifyingHelper = false
            self.probeHelper.disconnect()
            self.verifiedHelper = reply != nil
            if reply == nil {
                self.access = .update
                self.stopControl()
                return
            }
            if let conflict = reply?.conflict { self.updateConflict(conflict) }
            if self.canRun, self.enabled, !self.sleeping { self.tick() }
            else { self.stopControl() }
        }
    }

    private func tick() {
        guard !suspendedForRemoval else { stopControl(); return }
        guard !writing else { return }
        guard canRun, enabled, access == .ready, verifiedHelper else { stopControl(); return }
        runSchedule()
        syncPowerMode()
        guard canControl else { stopControl(); return }
        guard let battery, battery.adapterPresent, let percent else {
            clearOverrides()
            if calibration != nil { setCalibration(nil) }
            stopControl()
            return
        }
        let request = calibrationRequest(percent: percent, full: battery.isFull)
            ?? normalRequest(percent: percent, battery: battery)
        apply(request)
    }

    /// Bento: the limit the hardware can actually hold. macOS's own limiter
    /// (the native backend) only accepts 80–100%.
    var effectiveLimit: Int {
        ChargeLimitRange.clamp(preferences.limit, backend: capabilities.backend)
    }

    private func normalRequest(percent: Int, battery: BatteryTelemetry) -> PowerControlRequest {
        let policyPercent = topUp && battery.isFull && percent >= 95 ? 100 : percent
        let result = ChargePolicy.decide(PolicyInput(
            percent: policyPercent, temperature: battery.temperature, externalConnected: battery.adapterPresent,
            limit: effectiveLimit, automaticDischarge: preferences.automaticDischarge,
            sailingEnabled: preferences.sailing && capabilities.backend != .intel, sailingLevel: preferences.sailingBand,
            heatProtectionEnabled: preferences.heatProtection, maxTemperature: preferences.maximumTemperature,
            topUpActive: topUp, pausedAtPercent: pausedAt,
            manualDischargeTarget: discharge ? effectiveLimit : nil,
            sailingActive: sailing && preferences.sailing, heatPaused: heatPaused,
            canDischarge: capabilities.canDischarge))
        sailing = result.sailingActive
        heatPaused = result.heatPaused
        if result.topUpFinished { topUp = false }
        if result.dischargeFinished { discharge = false }
        updateOverrideState()
        state = result.state
        // Intel cannot directly inhibit a single charge cycle. BCLM applies
        // the ceiling, just as Apple's native backend does on recent Macs.
        return PowerControlRequest(
            ceiling: max(20, result.ceiling), inhibitCharging: result.inhibitCharging,
            discharge: result.discharge, keepAwake: result.discharge
                || (preferences.keepAwakeUntilLimit && (result.state == .charging || result.state == .topUp)),
            led: led(for: result.state))
    }

    private func calibrationRequest(percent: Int, full: Bool) -> PowerControlRequest? {
        guard var calibration else { return nil }
        let target = capabilities.backend == .native ? 20 : 10
        // Bento: heat protection still applies while calibrating. A hot battery
        // pauses the charge and hold phases, and a timed hold waits it out.
        heatPaused = CalibrationHeat.paused(phase: calibration.phase, temperature: battery?.temperature,
                                            enabled: preferences.heatProtection,
                                            maximum: preferences.maximumTemperature, wasPaused: heatPaused)
        if heatPaused {
            if let deadline = calibration.phaseDeadline {
                calibration.phaseDeadline = max(deadline, Date().addingTimeInterval(5 * 60))
                setCalibration(calibration)
            }
            state = .heatProtect
            return PowerControlRequest(ceiling: max(20, min(percent, 100)), inhibitCharging: true,
                                       discharge: false, keepAwake: true, led: led(for: .heatProtect),
                                       minimumCharge: target)
        }
        let result = CalibrationMachine.step(CalibrationInput(
            phase: calibration.phase, percent: percent,
            dischargeTo: target, restoreLimit: effectiveLimit,
            deadlinePassed: calibration.phaseDeadline.map { $0 <= Date() } ?? false,
            canDischarge: capabilities.canDischarge, fullyCharged: full))
        if result.completed || result.aborted {
            if result.completed {
                let date = Date()
                defaults.set(date, forKey: DefaultsKey.powerLastCalibration)
                lastCalibration = date
            }
            setCalibration(nil)
            return nil
        }
        if calibration.phase != result.nextPhase {
            calibration.phase = result.nextPhase
            calibration.phaseDeadline = result.startsHoldTimer || result.startsRestTimer
                ? Date().addingTimeInterval(3600) : nil
            setCalibration(calibration)
        }
        state = .calibration
        return PowerControlRequest(ceiling: max(20, result.ceiling), inhibitCharging: result.inhibitCharging,
                                   discharge: result.discharge, keepAwake: true,
                                   led: led(for: result.discharge ? .discharging : .charging), minimumCharge: target)
    }

    private func led(for state: ChargeEngineState) -> MagSafeLED? {
        guard capabilities.magSafeLED else { return nil }
        switch preferences.ledMode {
        case .system: return .system
        case .off: return .off
        case .state:
            switch state {
            case .pause, .sailing, .heatProtect: return .green
            case .discharging: return .off
            default: return .orange
            }
        }
    }

    private func apply(_ request: PowerControlRequest) {
        guard !writing, let data = try? JSONEncoder().encode(request) else { return }
        writing = true
        let requestGeneration = generation
        helper.send({ $0.applyPowerControl(data, withReply: $1) }) { [weak self] response in
            guard let self, requestGeneration == self.generation else { return }
            self.writing = false
            guard let response else {
                self.verifiedHelper = false
                self.access = .update
                self.stopControl()
                return
            }
            if let conflict = response.conflict { self.updateConflict(conflict) }
            self.failure = response.failure
            self.lastRequest = response.failure == nil ? request : nil
            if response.failure != nil {
                self.stopControl()
                // Do not restart a control loop the firmware repeatedly overrides.
                if response.failure == .overridden { self.setEnabled(false) }
            }
        }
    }

    /// In-app uninstall: stop renewing the helper lease so the helper can be
    /// unregistered. `sync()` takes control back if the removal fails.
    func suspendForRemoval() {
        suspendedForRemoval = true
        timer?.invalidate()
        timer = nil
        stopControl()
    }

    /// A teardown ended with Bento still running (a failed uninstall, or
    /// clearing permissions): take control back.
    func resumeAfterFailedRemoval() {
        suspendedForRemoval = false
        sync()
    }

    /// While set, nothing may take the helper lease again, including a
    /// telemetry read or helper check already in flight.
    private var suspendedForRemoval = false

    private func stopControl() {
        generation += 1
        lastRequest = nil
        helper.disconnect()
        writing = false
        state = .exit
        sailing = false
        heatPaused = false
    }

    @objc private func willSleep() {
        sleeping = true
        guard canUseAdapterActions, let percent, !writing, !suspendedForRemoval else { return }
        // Bento: hand the helper what to hold while asleep instead of letting
        // control lapse. A discharge stops (nobody can watch it), a top-up,
        // pause or calibration keeps going, and "pause while asleep" only
        // applies when nothing else was asked for.
        let pauseForSleep = preferences.pauseWhileSleeping && calibration == nil && !hasOverride
        guard let request = SleepHoldRequest.make(
            last: lastRequest, pauseForSleep: pauseForSleep,
            pauseCeiling: max(20, min(effectiveLimit, percent)), pauseLED: led(for: .pause)) else { return }
        apply(request)
    }

    @objc private func didWake() {
        sleeping = false
        if enabled { refresh() }
    }

    @discardableResult
    func perform(_ action: ScheduledActionKind) -> Bool {
        if action == .enableLowPowerMode || action == .disableLowPowerMode {
            return setLowPowerMode(action == .enableLowPowerMode)
        }
        if action == .resumeChargeLimit {
            guard canControl, calibration == nil else { return false }
            clearOverrides()
            refresh()
            return true
        }
        guard canUseAdapterActions, calibration == nil, let percent else { return false }
        switch action {
        case .topUp:
            clearOverrides()
            topUp = true
        case .pauseCharging:
            // macOS's own limiter cannot hold below 80%, so a pause there
            // would quietly keep charging to 80.
            guard ChargeLimitRange.range(for: capabilities.backend).contains(percent) else { return false }
            clearOverrides()
            pausedAt = max(20, percent)
        case .discharge:
            guard capabilities.canDischarge, percent > effectiveLimit else { return false }
            clearOverrides()
            discharge = true
        case .calibrate:
            guard capabilities.canDischarge else { return false }
            clearOverrides()
            setCalibration(Calibration())
        case .setChargeLimit, .enableLowPowerMode, .disableLowPowerMode, .resumeChargeLimit:
            return false
        }
        updateOverrideState()
        refresh()
        return true
    }

    func resumeChargeLimit() {
        clearOverrides()
        setCalibration(nil)
        refresh()
    }

    private func updateConflict(_ detected: ExternalSMCController?) {
        if detected != nil, conflict == nil {
            clearOverrides()
            if calibration != nil { setCalibration(nil) }
        }
        conflict = detected
    }

    @objc private func powerModeDidChange() {
        DispatchQueue.main.async {
            self.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func clearOverrides() {
        topUp = false
        pausedAt = nil
        discharge = false
        updateOverrideState()
    }

    private func updateOverrideState() { hasOverride = topUp || pausedAt != nil || discharge }

    private func setCalibration(_ value: Calibration?) {
        calibration = value
        save(value, to: DefaultsKey.powerCalibration)
    }

    @discardableResult
    func setLowPowerMode(_ value: Bool) -> Bool {
        updateAccess()
        guard canRun, access == .ready, !writingMode, let source = currentPowerModeScope,
              let physical = physicalPowerModeScope else { return false }
        manualModeSource = physical
        sendLowPowerMode(value, scope: source)
        return true
    }

    private var currentPowerModeScope: PowerModeScope? {
        // pmset follows the source macOS is using. A connected adapter can
        // still be cut off during a controlled discharge.
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
            return (source as String) == kIOPSACPowerValue ? .adapter : .battery
        }
        return battery.map { $0.adapterPresent ? .adapter : .battery }
    }

    /// Bento: during Bento's own discharge macOS reports battery power, but
    /// the adapter is still connected; settings follow the physical source.
    private var physicalPowerModeScope: PowerModeScope? {
        guard let source = currentPowerModeScope else { return nil }
        return KeepAwakeCoordination.isBentoDischargeOnAdapter(
            state: state, adapterPresent: battery?.adapterPresent == true) ? .adapter : source
    }

    private func syncPowerMode() {
        guard !writingMode, let source = currentPowerModeScope, let physical = physicalPowerModeScope else { return }
        // During Bento's own discharge macOS's battery profile is the live
        // one, but the Mac is really plugged in: leave Low Power Mode alone
        // rather than write the adapter choice into the battery profile.
        if physical != source { return }
        if let scheduledPowerMode {
            self.scheduledPowerMode = nil
            _ = setLowPowerMode(scheduledPowerMode)
            return
        }
        if manualModeSource == physical { return }
        manualModeSource = nil
        let preference = physical == .adapter ? preferences.adapterMode : preferences.batteryMode
        guard let wanted = preference.enabled else { lastScheduledPowerMode = nil; return }
        if let lastScheduledPowerMode,
           lastScheduledPowerMode.0 == source, lastScheduledPowerMode.1 == wanted { return }
        lastScheduledPowerMode = (source, wanted)
        sendLowPowerMode(wanted, scope: source)
    }

    private func sendLowPowerMode(_ value: Bool, scope: PowerModeScope) {
        guard !writingMode else { return }
        writingMode = true
        modeHelper.send({ $0.setLowPowerMode(value, scope: scope.rawValue, withReply: $1) }) { [weak self] response in
            guard let self else { return }
            self.writingMode = false
            self.modeHelper.disconnect()
            guard let response else {
                self.verifiedHelper = false
                self.access = .update
                self.stopControl()
                return
            }
            self.failure = response.failure
            if response.failure == nil {
                self.lowPowerMode = self.currentPowerModeScope == scope
                    ? value : ProcessInfo.processInfo.isLowPowerModeEnabled
            } else {
                self.lastScheduledPowerMode = nil
            }
        }
    }

    func upsert(_ task: ScheduledTask) {
        if let index = schedule.firstIndex(where: { $0.id == task.id }) { schedule[index] = task }
        else { schedule.append(task) }
        save(schedule, to: DefaultsKey.powerSchedule)
    }

    func removeSchedule(_ id: UUID) {
        schedule.removeAll { $0.id == id }
        save(schedule, to: DefaultsKey.powerSchedule)
    }

    private func runSchedule(now: Date = Date()) {
        let previous = lastScheduleCheck
        lastScheduleCheck = now
        for task in schedule where task.enabled && task.fireDate <= now {
            var next = task
            let age = now.timeIntervalSince(task.fireDate)
            let crossed = previous.map { task.fireDate > $0 } ?? true
            // Bento: charging tasks still matter after the Mac slept through
            // them (a lid closed at 05:00 cannot run "Top up"), so they catch
            // up for half a day even with catch-up off.
            let withinWindow = crossed && (age <= 900 || preferences.catchUp
                || (ScheduleCatchUp.isChargingTask(task.action) && age <= ScheduleCatchUp.chargingWindow))
            let outcome: String
            if !withinWindow {
                outcome = "Missed"
            } else if executeScheduledTask(task) {
                outcome = age > 900 ? "Caught up" : "Started"
            } else {
                outcome = "Action unavailable"
            }
            scheduleLog.append(ScheduleLogEntry(date: now, taskName: task.name, outcome: outcome))
            if scheduleLog.count > 20 { scheduleLog.removeFirst(scheduleLog.count - 20) }
            save(scheduleLog, to: DefaultsKey.powerScheduleLog)
            if let date = ScheduleMath.nextFireDate(after: task.fireDate, rule: task.repeatRule.rawValue, reference: now) {
                next.fireDate = date
            } else {
                next.enabled = false
            }
            upsert(next)
        }
    }

    private func executeScheduledTask(_ task: ScheduledTask) -> Bool {
        switch task.action {
        case .setChargeLimit:
            guard calibration == nil else { return false }
            update { $0.limit = min(100, max(20, task.limitValue)) }
            return true
        case .enableLowPowerMode, .disableLowPowerMode:
            scheduledPowerMode = task.action == .enableLowPowerMode
            return true
        default:
            return perform(task.action)
        }
    }
}
