// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine
import IOKit.ps
import IOKit.pwr_mgt
import os

/// Keep Awake: sessions held by IOKit power assertions, automatic sessions,
/// battery protection, and closed-lid mode (`pmset disablesleep` through a
/// passwordless sudoers rule) with optional dimming while the lid is shut.
final class KeepAwakeManager: ObservableObject {
    static let shared = KeepAwakeManager()
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "bento",
                                    category: "keep-awake")

    enum EndReason { case manual, timer, battery, heat, quit }
    enum SessionTrigger { case manual, launch, automation }

    @Published private(set) var isActive = false
    @Published private(set) var endDate: Date? // nil = indefinite
    @Published private(set) var sessionTrigger: SessionTrigger?
    /// The preset the session started from; nil for an end time or automation.
    @Published private(set) var sessionMinutes: Int?
    @Published private(set) var runningAppBundleIDs: [String] = []
    @Published private(set) var activeAutomationConditions = Set<KeepAwakeAutomationCondition>()
    /// Conditions that no longer hold and keep the session only for their grace time.
    @Published private(set) var waitingFor = Set<KeepAwakeAutomationCondition>()
    var waitingForPower: Bool { waitingFor.contains(.power) }
    // Bento: agents-awake. The turns running now, while the agent rule is on.
    @Published private(set) var workingAgents: [AgentWork] = []
    @Published private(set) var clamshellActive = false {
        didSet { if clamshellActive != oldValue { syncLidDimming() } }
    }
    @Published private(set) var passwordlessClamshell = false
    @Published private(set) var clamshellSetupInProgress = false
    @Published private(set) var clamshellSetupFailed = false

    /// While on, every session also disables lid sleep until it ends.
    @Published var clamshellPreferred: Bool {
        didSet {
            guard clamshellPreferred != oldValue else { return }
            UserDefaults.standard.set(clamshellPreferred, forKey: DefaultsKey.clamshellPreferred)
            clamshellSetupFailed = false
            clamshellSetupAllowed = clamshellPreferred
            syncClamshell()
        }
    }

    /// Dims the built-in display while closed-lid mode is on and the lid is shut.
    @Published var dimScreenOnLidClose: Bool {
        didSet {
            guard dimScreenOnLidClose != oldValue else { return }
            UserDefaults.standard.set(dimScreenOnLidClose, forKey: DefaultsKey.dimScreenOnLidClose)
            syncLidDimming()
        }
    }

    var onSessionEnded: ((EndReason) -> Void)?

    private var systemAssertion: IOPMAssertionID?
    private var displayAssertion: IOPMAssertionID?
    private var endTimer: Timer?
    private var batteryTimer: Timer?
    private var mouseJiggleTimer: Timer?
    private var defaultsObserver: AnyCancellable?
    private var screenParametersObserver: NSObjectProtocol?
    private var screenLockObservers: [NSObjectProtocol] = []
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var chargeStateObserver: AnyCancellable?
    private var runningAppsObservation: NSKeyValueObservation?
    private var automationEvaluationWorkItem: DispatchWorkItem?
    private var agentMonitoring: (agents: [AgentProvider], subscription: AnyCancellable)?
    private let lidGuard = ClosedLidGuard()
    private var grace = KeepAwakeGrace()
    private var graceEvaluation: (deadline: ContinuousClock.Instant, task: Task<Void, Never>)?
    private var lastExternalDisplayConnected: Bool?
    private var screenLocked = false
    private var sessionPausedForScreenLock = false
    private var automationStop: KeepAwakeStop?
    private var recoveryCompleted = false
    private var launchActivationPending = true
    private var isTerminating = false
    /// A `pmset` write or launch recovery is running; closed-lid changes wait for it.
    private var clamshellBusy = false
    /// One rule setup per session or switch-on, so a rule that keeps failing cannot loop.
    private var clamshellSetupAllowed = false
    private var lidSleepRetry: (attempts: Int, work: DispatchWorkItem)?
    private var lidDimmingNotificationPort: IONotificationPortRef?
    private var lidDimmingNotification: io_object_t = 0
    private var lidClosedForDimming: Bool?
    private var savedDisplayBrightness: Double?

    private init() {
        clamshellPreferred = UserDefaults.standard.bool(forKey: DefaultsKey.clamshellPreferred)
        dimScreenOnLidClose = UserDefaults.standard.bool(forKey: DefaultsKey.dimScreenOnLidClose)
        refreshPasswordlessStatus()
        // A burst of settings writes folds into one pass on the next run loop turn.
        defaultsObserver = NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .zero, scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncWithPreferences() }
    }

    /// Refreshes (in the background) whether the closed-lid sudoers rule works.
    func refreshPasswordlessStatus() {
        guard !isTerminating, !clamshellBusy else { return }
        DispatchQueue.global(qos: .utility).async {
            let configured = Sudoers.isConfigured()
            DispatchQueue.main.async {
                guard !self.isTerminating, !self.clamshellBusy else { return }
                self.passwordlessClamshell = configured
            }
        }
    }

    /// Clearing permissions, or an uninstall that stopped, restored lid sleep
    /// directly and may have removed the rule. A rule that is still installed
    /// rearms the session; a removed one is asked for by the next session.
    func resumeAfterSystemTeardown() {
        clamshellActive = false
        passwordlessClamshell = false
        clamshellSetupAllowed = false
        DispatchQueue.global(qos: .utility).async {
            // Only a report that sleep is on again lets the recovery marker go.
            let report = Shell.run("/usr/bin/pmset", ["-g"])
            let sleepRestored = report.status == 0 && !SudoersSupport.sleepDisabled(inPmsetOutput: report.output)
            let configured = Sudoers.isConfigured()
            DispatchQueue.main.async {
                guard !self.isTerminating else { return }
                if sleepRestored, !self.clamshellBusy, !self.clamshellActive {
                    self.noteSleepRestored()
                }
                self.passwordlessClamshell = configured
                self.syncClamshell()
            }
        }
    }

    // MARK: - Session

    func toggle() {
        if isActive {
            // Stopping a session the automation still wants keeps it stopped
            // until its conditions clear.
            holdAutomation()
            deactivate(reason: .manual)
        } else {
            startLastPick()
        }
    }

    /// Keep Awake leaving the hub ends any session; its settings stay.
    func syncWithFeatures() {
        guard AppFeature.keepAwake.isAvailable else {
            launchActivationPending = false
            stopAutomationMonitoring()
            if isActive { deactivate(reason: .manual) }
            UserDefaults.standard.removeObject(forKey: DefaultsKey.keepAwakeSessionEnd)
            return
        }
        syncWithPreferences()
    }

    func syncWithPreferences() {
        guard !isTerminating else { return }
        syncAutomationMonitoring()
        if isActive, !sessionPausedForScreenLock { applyAssertions() }
        syncMouseJiggleTimer()
    }

    /// A deliberate automation change lets the automation act again after a manual stop.
    func automationPreferencesDidChange() {
        automationStop = nil
        syncWithPreferences()
    }

    /// `minutes <= 0` activates indefinitely.
    func activate(minutes: Int, trigger: SessionTrigger = .manual) {
        let minutes = Defaults.sanitizedDefaultDuration(minutes)
        let end = minutes > 0 ? Date().addingTimeInterval(TimeInterval(minutes) * 60) : nil
        activate(end: end, trigger: trigger, minutes: minutes)
        guard isActive, trigger == .manual else { return }
        // The switch restarts whichever pick was made last.
        UserDefaults.standard.set(minutes, forKey: DefaultsKey.defaultDuration)
        UserDefaults.standard.set(false, forKey: DefaultsKey.keepAwakeSwitchUsesUntil)
    }

    /// A Home routine's step (`minutes <= 0` until stopped). It keeps the saved
    /// pick and never shortens a session that already runs longer.
    func activateForRoutine(minutes: Int) {
        switch KeepAwakeCoordination.routineAction(minutes: min(max(minutes, 0), 720), now: Date(),
                                                   isActive: isActive && sessionTrigger != .automation, currentEnd: endDate) {
        case .keep:
            return
        case .start(let end):
            let preset = end == nil ? 0 : (Defaults.allowedDurations.contains(minutes) ? minutes : nil)
            activate(end: end, trigger: .manual, minutes: preset)
        case .extend(let end):
            setEnd(end)
            sessionMinutes = end == nil ? 0 : nil
            if sessionTrigger == .manual { saveManualSession() }
        }
    }

    func activate(until date: Date) {
        guard date > Date() else { return }
        activate(end: date, trigger: .manual)
        guard isActive else { return }
        UserDefaults.standard.set(true, forKey: DefaultsKey.keepAwakeSwitchUsesUntil)
        UserDefaults.standard.set(date.timeIntervalSinceReferenceDate, forKey: DefaultsKey.keepAwakeUntilTime)
    }

    /// Restarts the last pick: the saved end time while it is still ahead,
    /// otherwise the saved duration, never a session rolling into tomorrow.
    func startLastPick() {
        let defaults = UserDefaults.standard
        let end = Date(timeIntervalSinceReferenceDate: defaults.double(forKey: DefaultsKey.keepAwakeUntilTime))
        if defaults.bool(forKey: DefaultsKey.keepAwakeSwitchUsesUntil), end > Date() {
            activate(until: end)
        } else {
            activate(minutes: defaults.integer(forKey: DefaultsKey.defaultDuration))
        }
    }

    private func activate(end: Date?, trigger: SessionTrigger, minutes: Int? = nil) {
        guard !isTerminating, AppFeature.keepAwake.isAvailable else { return }
        if trigger != .automation {
            automationStop = nil
            activeAutomationConditions.removeAll()
        }
        clearGrace()
        cancelLidSleepRetry()
        syncScreenLockMonitoring()
        sessionPausedForScreenLock = screenLocked
            && UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakePauseWhenLocked)
        sessionTrigger = trigger
        sessionMinutes = minutes
        isActive = true
        setEnd(end)
        if trigger == .manual {
            saveManualSession()
        } else {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.keepAwakeSessionEnd)
        }
        resumeSession()
    }

    /// Takes everything a running, unpaused session holds.
    private func resumeSession() {
        guard !sessionPausedForScreenLock else { return }
        applyAssertions()
        startBatteryWatch() // may end the session at once
        guard isActive else { return }
        syncMouseJiggleTimer()
        clamshellSetupAllowed = true
        syncClamshell()
    }

    func activateOnLaunchIfNeeded() {
        guard launchActivationPending, !isTerminating else { return }
        launchActivationPending = false
        guard !isActive else { return }
        let defaults = UserDefaults.standard
        guard AppFeature.keepAwake.isAvailable else {
            defaults.removeObject(forKey: DefaultsKey.keepAwakeSessionEnd)
            return
        }
        // A restored session wins, even one that battery protection ends at once.
        guard !restoreSessionIfNeeded(), defaults.bool(forKey: DefaultsKey.keepAwakeAutoStart) else { return }
        activate(minutes: defaults.integer(forKey: DefaultsKey.defaultDuration), trigger: .launch)
    }

    private func saveManualSession() {
        var record: [String: Any] = ["end": endDate?.timeIntervalSinceReferenceDate ?? 0.0]
        if let sessionMinutes { record["minutes"] = sessionMinutes }
        UserDefaults.standard.set(record, forKey: DefaultsKey.keepAwakeSessionEnd)
    }

    /// Resumes the manual session running when the app last quit or crashed,
    /// with the time it has left; one whose end passed meanwhile stays ended.
    private func restoreSessionIfNeeded() -> Bool {
        let defaults = UserDefaults.standard
        guard let saved = defaults.object(forKey: DefaultsKey.keepAwakeSessionEnd) else { return false }
        guard let record = saved as? [String: Any], let stored = record["end"] as? Double,
              stored == 0 || stored > Date.timeIntervalSinceReferenceDate else {
            defaults.removeObject(forKey: DefaultsKey.keepAwakeSessionEnd)
            return false
        }
        let end = stored == 0 ? nil : Date(timeIntervalSinceReferenceDate: stored)
        activate(end: end, trigger: .manual, minutes: end == nil ? 0 : record["minutes"] as? Int)
        return true
    }

    func extend(minutes: Int) {
        guard isActive, let current = endDate else { return }
        setEnd(max(current, Date()).addingTimeInterval(TimeInterval(minutes) * 60))
        if sessionTrigger == .manual { saveManualSession() }
    }

    func deactivate(reason: EndReason) {
        // A stop during launch recovery also cancels start at launch.
        launchActivationPending = false
        let hadSession = isActive
        clearGrace()
        if reason == .quit {
            isTerminating = true
            stopAutomationMonitoring()
        } else {
            // Only quitting keeps the record, so the next launch resumes the session.
            UserDefaults.standard.removeObject(forKey: DefaultsKey.keepAwakeSessionEnd)
        }
        setEnd(nil)
        releaseAssertions()
        sessionTrigger = nil
        sessionMinutes = nil
        activeAutomationConditions.removeAll()
        isActive = false
        sessionPausedForScreenLock = false
        clamshellSetupAllowed = false
        stopBatteryWatch()
        stopMouseJiggleTimer()
        if reason == .quit { restoreSleepBeforeQuit() } else { syncClamshell() }
        if hadSession, reason == .timer || reason == .battery || reason == .heat {
            onSessionEnded?(reason)
        }
    }

    private func setEnd(_ end: Date?) {
        endTimer?.invalidate()
        endTimer = nil
        endDate = end
        guard let end else { return }
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            guard let self, !self.continueAutomaticallyAfterTimerIfNeeded() else { return }
            self.deactivate(reason: .timer)
        }
        RunLoop.main.add(timer, forMode: .common)
        endTimer = timer
    }

    // MARK: - Automatic sessions

    private func syncAutomationMonitoring() {
        let defaults = UserDefaults.standard
        let available = AppFeature.keepAwake.isAvailable
        let selectedApps = Defaults.sanitizedBundleIdentifierList(
            defaults.stringArray(forKey: DefaultsKey.keepAwakeRunningAppBundleIDs) ?? [])
        if runningAppBundleIDs != selectedApps { runningAppBundleIDs = selectedApps }
        syncScreenLockMonitoring()
        setScreenMonitoringEnabled(available && defaults.bool(forKey: DefaultsKey.keepAwakeExternalDisplay))
        setRunningAppsMonitoringEnabled(available && defaults.bool(forKey: DefaultsKey.keepAwakeRunningApps)
                                        && !runningAppBundleIDs.isEmpty)
        setMonitoredAgents(KeepAwakeAgents.tracked())
        // Any rule may wait out a low battery, so each hears of the charger.
        setPowerMonitoringEnabled(available && !currentEnabledAutomationConditions().isEmpty)
        evaluateAutomation()
    }

    private func syncScreenLockMonitoring() {
        let enabled = AppFeature.keepAwake.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakePauseWhenLocked)
        guard enabled == screenLockObservers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()
        if enabled {
            screenLockObservers = [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)]
                .map { name, locked in
                    center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                        self?.screenLockStateDidChange(locked: locked)
                    }
                }
            screenLocked = KeepAwakeAutomationSupport.isScreenLocked(
                sessionDictionary: CGSessionCopyCurrentDictionary() as? [String: Any])
        } else {
            removeScreenLockObservers()
        }
        syncSessionWithScreenLock()
    }

    private func removeScreenLockObservers() {
        for observer in screenLockObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        screenLockObservers.removeAll()
        screenLocked = false
    }

    private func screenLockStateDidChange(locked: Bool) {
        guard screenLocked != locked else { return }
        screenLocked = locked
        syncSessionWithScreenLock()
        evaluateAutomation()
    }

    /// Pausing on screen lock lets go of everything the session holds.
    /// Unlocking resumes it, unless its end time or its automation ran out meanwhile.
    private func syncSessionWithScreenLock() {
        let shouldPause = isActive && screenLocked
            && UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakePauseWhenLocked)
        guard shouldPause != sessionPausedForScreenLock else { return }
        sessionPausedForScreenLock = shouldPause
        if shouldPause {
            releaseAssertions()
            stopBatteryWatch()
            stopMouseJiggleTimer()
            syncClamshell()
        } else if let endDate, endDate <= Date() {
            if !continueAutomaticallyAfterTimerIfNeeded() { deactivate(reason: .timer) }
        } else if sessionTrigger == .automation, !automationConditionsHold(includingGrace: true) {
            deactivate(reason: .manual)
        } else {
            resumeSession()
        }
    }

    private func setScreenMonitoringEnabled(_ enabled: Bool) {
        if enabled, screenParametersObserver == nil {
            screenParametersObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.scheduleAutomationEvaluation(after: 0.35) }
        } else if !enabled, let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
            lastExternalDisplayConnected = nil
        }
    }

    private func setPowerMonitoringEnabled(_ enabled: Bool) {
        if enabled, powerSourceRunLoopSource == nil {
            let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
            powerSourceRunLoopSource = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                let manager = Unmanaged<KeepAwakeManager>.fromOpaque(context).takeUnretainedValue()
                // With a disconnect delay, read the source now so a brief
                // reconnect between two drops starts a fresh deadline.
                if manager.powerDisconnectDelay > 0 {
                    manager.evaluateAutomation()
                } else {
                    manager.scheduleAutomationEvaluation(after: 0.1)
                }
            }, context)?.takeRetainedValue()
            if let powerSourceRunLoopSource {
                CFRunLoopAddSource(CFRunLoopGetMain(), powerSourceRunLoopSource, .commonModes)
            }
            observeChargeState(true)
        } else if !enabled, let powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSourceRunLoopSource, .commonModes)
            self.powerSourceRunLoopSource = nil
            observeChargeState(false)
        }
    }

    /// Unplugging during Bento's own discharge changes no reported power
    /// source; the charge control noticing the adapter is gone does.
    private func observeChargeState(_ enabled: Bool) {
        chargeStateObserver = enabled ? PowerControlService.shared.$state.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleAutomationEvaluation(after: 0.1) } : nil
    }

    private func setRunningAppsMonitoringEnabled(_ enabled: Bool) {
        if enabled, runningAppsObservation == nil {
            // The list rather than launch notifications: macOS posts none for
            // some helper apps nested in another app's bundle.
            runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
                DispatchQueue.main.async { self?.scheduleAutomationEvaluation(after: 0.1) }
            }
        } else if !enabled {
            runningAppsObservation?.invalidate()
            runningAppsObservation = nil
        }
    }

    /// Bento: agents-awake. Starts or stops the session tracking the rule
    /// needs; the services keep running for any other surface that uses them.
    private func setMonitoredAgents(_ agents: [AgentProvider]) {
        guard agents != agentMonitoring?.agents ?? [] else { return }
        agentMonitoring = nil
        if !workingAgents.isEmpty { workingAgents = [] }
        // Quitting settles both services elsewhere.
        guard !isTerminating else { return }
        AgentUsageService.shared.syncWithPreferences()
        AgentSessionCenter.shared.syncWithPreferences()
        guard !agents.isEmpty else { return }
        agentMonitoring = (agents, AgentSessionCenter.shared.$working.receive(on: DispatchQueue.main)
            .sink { [weak self] working in
                guard let self, self.agentMonitoring != nil, self.workingAgents != working else { return }
                self.workingAgents = working
                self.evaluateAutomation()
            })
    }

    func setAgentRule(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: DefaultsKey.keepAwakeAgents)
        automationPreferencesDidChange()
    }

    private func scheduleAutomationEvaluation(after delay: TimeInterval) {
        automationEvaluationWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.evaluateAutomation() }
        automationEvaluationWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func stopAutomationMonitoring() {
        automationEvaluationWorkItem?.cancel()
        setScreenMonitoringEnabled(false)
        setPowerMonitoringEnabled(false)
        setRunningAppsMonitoringEnabled(false)
        setMonitoredAgents([])
        removeScreenLockObservers()
        sessionPausedForScreenLock = false
        activeAutomationConditions.removeAll()
    }

    private func evaluateAutomation() {
        guard recoveryCompleted, !isTerminating else { return }
        let enabled = currentEnabledAutomationConditions()
        let matches = currentMatchingAutomationConditions(enabled: enabled)
        let requireAll = automationRequiresAllConditions()
        let satisfied = KeepAwakeAutomationSupport.conditionsSatisfied(
            matching: matches, enabled: enabled, requireAll: requireAll)

        if automationStop != nil {
            if sessionTrigger == .automation { deactivate(reason: .manual) }
            let withoutAgents = KeepAwakeAutomationSupport.conditionsSatisfied(
                matching: matches.subtracting([.agents]), enabled: enabled, requireAll: requireAll)
            guard automationStop?.isOver(satisfied: satisfied, withoutAgents: withoutAgents, agentsGrace: agentsGrace) == true
            else { return }
            automationStop = nil
            guard satisfied else { return }
        }

        let available = AppFeature.keepAwake.isAvailable
        let automaticSessionActive = isActive && sessionTrigger == .automation
        let effectiveMatches = available && automaticSessionActive
            ? activeAutomationMatches(matches, enabled: enabled) : matches
        if screenLocked, UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakePauseWhenLocked) {
            waitingFor = []
            return
        }
        if graceEvaluation != nil, batteryProtectionPercent() != nil {
            deactivate(reason: .battery)
            return
        }
        switch KeepAwakeAutomationSupport.action(featureAvailable: available,
                                                 matchingConditions: effectiveMatches,
                                                 enabledConditions: enabled,
                                                 requireAll: requireAll,
                                                 sessionActive: isActive,
                                                 automaticSessionActive: automaticSessionActive) {
        case .none:
            // An automatic session outlives its real match only through a grace time.
            if automaticSessionActive { waitingFor = satisfied ? [] : effectiveMatches.subtracting(matches) }
        case .activate:
            guard batteryProtectionPercent() == nil else { return }
            activeAutomationConditions = matches
            activate(end: nil, trigger: .automation)
        case .deactivate:
            deactivate(reason: .manual)
        }
    }

    private var powerDisconnectDelay: Int {
        Defaults.sanitizedKeepAwakePowerDisconnectDelay(
            UserDefaults.standard.integer(forKey: DefaultsKey.keepAwakePowerDisconnectDelay))
    }

    private var agentsGrace: Int {
        KeepAwakeAgents.sanitizedGrace(UserDefaults.standard.integer(forKey: DefaultsKey.keepAwakeAgentsGrace)) * 60
    }

    /// Ending a session its rules still ask for keeps them from starting it again.
    private func holdAutomation() {
        let holds = automationConditionsHold(), waits = waitingFor.contains(.agents)
        automationStop = holds || waits ? KeepAwakeStop(agents: waits || !workingAgents.isEmpty, idleSince: holds ? nil : .now) : nil
    }

    /// The matches an automatic session runs on: Power and agents still count
    /// until their grace time runs out.
    private func activeAutomationMatches(_ matches: Set<KeepAwakeAutomationCondition>,
                                         enabled: Set<KeepAwakeAutomationCondition>)
        -> Set<KeepAwakeAutomationCondition> {
        let deadlines = grace.deadlines(
            enabled: enabled, previous: activeAutomationConditions, matching: matches,
            seconds: [.power: powerDisconnectDelay, .agents: agentsGrace])
        let deadline = deadlines.values.min()
        activeAutomationConditions = matches
        if graceEvaluation?.deadline != deadline {
            graceEvaluation?.task.cancel()
            graceEvaluation = deadline.map { deadline in
                let task = Task { @MainActor [weak self] in
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    guard !Task.isCancelled else { return }
                    self?.evaluateAutomation()
                }
                return (deadline, task)
            }
        }
        return matches.union(deadlines.keys)
    }

    private func clearGrace() {
        waitingFor = []
        grace = KeepAwakeGrace()
        graceEvaluation?.task.cancel()
        graceEvaluation = nil
    }

    private func automationRequiresAllConditions() -> Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakeAutomationRequireAll)
    }

    private func currentEnabledAutomationConditions() -> Set<KeepAwakeAutomationCondition> {
        KeepAwakeAutomationSupport.enabledConditions(
            externalDisplayEnabled: UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakeExternalDisplay),
            powerEnabled: UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakeConnectedToPower),
            runningAppsEnabled: UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakeRunningApps),
            hasSelectedApps: !runningAppBundleIDs.isEmpty,
            agentsTracked: agentMonitoring != nil)
    }

    /// Whether the automation asks for a session, in either match mode.
    private func automationConditionsHold(includingGrace: Bool = false) -> Bool {
        let enabled = currentEnabledAutomationConditions()
        let matches = currentMatchingAutomationConditions(enabled: enabled)
        return KeepAwakeAutomationSupport.conditionsSatisfied(
            matching: includingGrace ? activeAutomationMatches(matches, enabled: enabled) : matches,
            enabled: enabled,
            requireAll: automationRequiresAllConditions())
    }

    private func currentMatchingAutomationConditions(enabled: Set<KeepAwakeAutomationCondition>)
        -> Set<KeepAwakeAutomationCondition> {
        // An unreadable display list keeps the last answer.
        if enabled.contains(.externalDisplay), let connected = Self.hasExternalDisplay() {
            lastExternalDisplayConnected = connected
        }
        let running = enabled.contains(.runningApps)
            ? NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier) : []
        return KeepAwakeAutomationSupport.matchingConditions(
            externalDisplayEnabled: enabled.contains(.externalDisplay),
            externalDisplayConnected: lastExternalDisplayConnected ?? false,
            powerEnabled: enabled.contains(.power),
            connectedToPower: enabled.contains(.power) && KeepAwakeCoordination.onExternalPower(
                reported: SystemInfo.batterySnapshot()?.isOnExternalPower == true,
                bentoDischargeOnAdapter: Self.bentoDischargeOnAdapter()),
            runningAppsEnabled: enabled.contains(.runningApps),
            selectedAppsRunning: KeepAwakeAutomationSupport.selectedAppsAreRunning(
                selectedBundleIDs: runningAppBundleIDs, runningBundleIDs: running),
            agentsWorking: enabled.contains(.agents) && !workingAgents.isEmpty)
    }

    private static func hasExternalDisplay() -> Bool? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return KeepAwakeAutomationSupport.hasExternalDisplay(
            builtInFlags: ids.prefix(Int(count)).map { CGDisplayIsBuiltin($0) != 0 })
    }

    /// A timed manual or launch session that runs out hands over to an
    /// automation whose conditions fully hold, in the automation's own match mode.
    private func continueAutomaticallyAfterTimerIfNeeded() -> Bool {
        guard sessionTrigger == .manual || sessionTrigger == .launch,
              AppFeature.keepAwake.isAvailable,
              automationStop == nil,
              batteryProtectionPercent() == nil else { return false }
        let enabled = currentEnabledAutomationConditions()
        let matches = currentMatchingAutomationConditions(enabled: enabled)
        guard KeepAwakeAutomationSupport.conditionsSatisfied(
                matching: matches,
                enabled: enabled,
                requireAll: automationRequiresAllConditions()) else { return false }
        activeAutomationConditions = matches
        activate(end: nil, trigger: .automation)
        return true
    }

    // MARK: - IOKit assertions

    private func applyAssertions() {
        if systemAssertion == nil {
            systemAssertion = Self.assertion("PreventUserIdleSystemSleep", named: "Bento: keep the Mac awake")
        }
        let allowDisplaySleep = UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakeAllowDisplaySleep)
        if allowDisplaySleep, let displayAssertion {
            IOPMAssertionRelease(displayAssertion)
            self.displayAssertion = nil
        } else if !allowDisplaySleep, displayAssertion == nil {
            displayAssertion = Self.assertion("PreventUserIdleDisplaySleep", named: "Bento: keep the display on")
        }
    }

    private func releaseAssertions() {
        for id in [systemAssertion, displayAssertion].compactMap({ $0 }) { IOPMAssertionRelease(id) }
        systemAssertion = nil
        displayAssertion = nil
    }

    private static func assertion(_ type: String, named name: String) -> IOPMAssertionID? {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 name as CFString, &id)
        return result == kIOReturnSuccess ? id : nil
    }

    // MARK: - Closed lid (pmset disablesleep)

    private var wantsClamshell: Bool {
        isActive && clamshellPreferred && !sessionPausedForScreenLock && !isTerminating
    }

    /// Moves closed-lid mode toward what the session wants, one system change
    /// at a time. Each change calls back here when it finishes.
    private func syncClamshell() {
        guard !isTerminating, !clamshellBusy, !clamshellSetupInProgress else { return }
        if wantsClamshell {
            guard !clamshellActive else { return }
            if passwordlessClamshell {
                enableClamshell()
            } else if clamshellSetupAllowed {
                setUpClamshell()
            }
        } else if clamshellActive || UserDefaults.standard.bool(forKey: DefaultsKey.sleepDisabledFlag) {
            disableClamshell()
        } else if clamshellPreferred, !passwordlessClamshell, clamshellSetupAllowed {
            setUpClamshell() // switched on outside a session
        }
    }

    /// Installs the passwordless rule (one administrator prompt) unless it already works.
    private func setUpClamshell() {
        clamshellSetupAllowed = false
        clamshellSetupInProgress = true
        clamshellSetupFailed = false
        DispatchQueue.global(qos: .userInitiated).async {
            let configured = Sudoers.isConfigured()
            DispatchQueue.main.async {
                guard !self.isTerminating else { return }
                if configured {
                    self.finishClamshellSetup(ok: true)
                } else {
                    Sudoers.install { ok in
                        DispatchQueue.main.async { self.finishClamshellSetup(ok: ok) }
                    }
                }
            }
        }
    }

    private func finishClamshellSetup(ok: Bool) {
        guard !isTerminating else { return }
        clamshellSetupInProgress = false
        passwordlessClamshell = ok
        if ok { syncClamshell() } else { markClamshellSetupFailed() }
    }

    /// Turns the preference off and shows the error. The preference's `didSet`
    /// clears the error, so it is raised afterwards.
    private func markClamshellSetupFailed() {
        guard clamshellPreferred else { return }
        clamshellPreferred = false
        clamshellSetupFailed = true
    }

    /// Lid sleep is confirmed on again: nothing is left to recover.
    private func noteSleepRestored() {
        UserDefaults.standard.set(false, forKey: DefaultsKey.sleepDisabledFlag)
        lidGuard.disarm()
    }

    /// Someone who works with the lid shut at a desk may keep sleep off
    /// themselves. That setting is theirs: a session then has nothing to
    /// change, and nothing to turn back on when it ends.
    private func enableClamshell() {
        guard !UserDefaults.standard.bool(forKey: DefaultsKey.sleepDisabledFlag) else { return turnLidSleepOff() }
        clamshellBusy = true
        Sudoers.sleepIsOff { off in
            DispatchQueue.main.async {
                guard !self.isTerminating else { return }
                self.clamshellBusy = false
                guard self.wantsClamshell else { return self.syncClamshell() }
                guard let off else { return self.markClamshellSetupFailed() }
                if off {
                    self.clamshellActive = true
                    return
                }
                self.turnLidSleepOff()
            }
        }
    }

    private func turnLidSleepOff() {
        // Without something to turn sleep back on after a crash, it stays on.
        guard lidGuard.arm() else { return markClamshellSetupFailed() }
        clamshellBusy = true
        // Recorded first: a crash before the reply must not leave sleep off unrecorded.
        UserDefaults.standard.set(true, forKey: DefaultsKey.sleepDisabledFlag)
        Sudoers.pmsetDisableSleep(true) { ok in
            DispatchQueue.main.async {
                guard !self.isTerminating else { return }
                self.clamshellBusy = false
                self.passwordlessClamshell = ok
                if ok {
                    self.clamshellActive = true
                } else if self.wantsClamshell, !self.clamshellSetupAllowed {
                    // The rule was already set up once for this attempt.
                    self.markClamshellSetupFailed()
                }
                self.syncClamshell()
            }
        }
    }

    private func disableClamshell() {
        clamshellActive = false
        guard UserDefaults.standard.bool(forKey: DefaultsKey.sleepDisabledFlag) else { return }
        restoreSleep(prompt: L10n.shared.s.adminPromptClamshellOff)
    }

    /// Turns lid sleep back on through the rule, or with the administrator
    /// password once the rule no longer works. Success clears the recovery
    /// marker, then asks for the sleep a lid closed meanwhile is owed; a
    /// failure keeps the marker, so the next launch tries again.
    private func restoreSleep(prompt: String, then done: (() -> Void)? = nil) {
        clamshellBusy = true
        let finish: (Bool) -> Void = { ok in
            DispatchQueue.main.async {
                guard !self.isTerminating else { return }
                self.clamshellBusy = false
                if ok { self.noteSleepRestored() }
                done?()
                guard ok else { return }
                if self.wantsClamshell { self.syncClamshell() } else { self.sleepIfLidAlreadyClosed() }
            }
        }
        Sudoers.pmsetDisableSleep(false) { ok in
            guard !ok else { return finish(true) }
            DispatchQueue.main.async {
                guard !self.isTerminating else { return }
                self.passwordlessClamshell = false
                // Never wait for a prompt on Sudoers' queue: quitting drains it.
                Sudoers.restoreSleepWithAuthorization(prompt: prompt, shouldProceed: { !self.isTerminating },
                                                      completion: finish)
            }
        }
    }

    /// Quitting cannot wait for replies, so sleep is restored synchronously,
    /// after any write already queued. A failure keeps the recovery marker.
    private func restoreSleepBeforeQuit() {
        let pendingSleepAttempts = lidSleepRetry?.attempts
        cancelLidSleepRetry()
        clamshellActive = false
        if UserDefaults.standard.bool(forKey: DefaultsKey.sleepDisabledFlag) {
            guard Sudoers.pmsetDisableSleep(false) else { return }
            noteSleepRestored()
            sleepIfLidAlreadyClosed(synchronous: true)
        } else if let pendingSleepAttempts {
            sleepIfLidAlreadyClosed(attempts: pendingSleepAttempts, synchronous: true)
        }
    }

    /// Clearing `disablesleep` does not make macOS look at the lid again, so a
    /// lid closed during the session would keep the Mac awake until the battery
    /// dies. This requests that sleep. powerd refuses it until the cleared flag
    /// reaches the kernel, so a refusal is retried a few times.
    private func sleepIfLidAlreadyClosed(attempts: Int = 10, synchronous: Bool = false) {
        cancelLidSleepRetry()
        guard !isActive || sessionPausedForScreenLock, !clamshellActive,
              BrightnessService.lidClosed() == true, Self.lidSleepIsAllowed() else { return }
        let rootDomain = IOPMFindPowerManagement(kIOMainPortDefault)
        guard rootDomain != 0 else { return }
        let result = IOPMSleepSystem(rootDomain)
        IOServiceClose(rootDomain)
        guard result != kIOReturnSuccess, attempts > 1 else { return }
        if synchronous {
            Thread.sleep(forTimeInterval: 0.5)
            sleepIfLidAlreadyClosed(attempts: attempts - 1, synchronous: true)
        } else {
            let work = DispatchWorkItem { [weak self] in self?.sleepIfLidAlreadyClosed(attempts: attempts - 1) }
            lidSleepRetry = (attempts - 1, work)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    private func cancelLidSleepRetry() {
        lidSleepRetry?.work.cancel()
        lidSleepRetry = nil
    }

    private static func lidSleepIsAllowed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let allowsSleep = IORegistryEntryCreateCFProperty(
            service, kAppleClamshellCausesSleepKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
        // The published lid policy lags behind assertions, so read those too.
        var snapshot: Unmanaged<CFDictionary>?
        guard allowsSleep == true, IOPMCopyAssertionsByProcess(&snapshot) == kIOReturnSuccess,
              let assertions = snapshot?.takeRetainedValue() as? [AnyHashable: [[String: Any]]]
        else { return false }
        return KeepAwakeAutomationSupport.lidSleepIsAllowed(
            systemAllowsSleep: allowsSleep, externalDisplayConnected: hasExternalDisplay(),
            connectedToPower: SystemInfo.batterySnapshot().map { !$0.isOnBattery },
            assertions: assertions.values.flatMap { $0 })
    }

    /// If the app died while lid sleep was disabled, restores it on the next
    /// launch. A session started meanwhile waits for this to finish.
    func recoverIfNeeded(completion: (() -> Void)? = nil) {
        guard !isTerminating else { return }
        recoverDimmedDisplayIfNeeded()
        guard UserDefaults.standard.bool(forKey: DefaultsKey.sleepDisabledFlag) else {
            finishRecovery(completion)
            return
        }
        // A stale marker (sleep already back on) must not cost a password prompt.
        DispatchQueue.global(qos: .utility).async {
            let report = Shell.run("/usr/bin/pmset", ["-g"])
            let sleepOn = report.status == 0 && !SudoersSupport.sleepDisabled(inPmsetOutput: report.output)
            DispatchQueue.main.async {
                guard !self.isTerminating else { return }
                if sleepOn {
                    UserDefaults.standard.set(false, forKey: DefaultsKey.sleepDisabledFlag)
                    self.finishRecovery(completion)
                } else {
                    self.restoreSleep(prompt: L10n.shared.s.adminPromptRecover) { self.finishRecovery(completion) }
                }
            }
        }
    }

    private func finishRecovery(_ completion: (() -> Void)?) {
        recoveryCompleted = true
        completion?()
        syncWithPreferences()
    }

    // MARK: - Closed-lid screen dimming

    private var lidDimmingArmed: Bool {
        clamshellActive && dimScreenOnLidClose
    }

    private func syncLidDimming() {
        if !lidDimmingArmed { restoreDimmedDisplay() }
        updateLidObserver()
    }

    /// A crash or force quit while dimmed leaves the panel dark; the level
    /// was written down first, so the next launch brings it back.
    private func recoverDimmedDisplayIfNeeded() {
        guard let saved = UserDefaults.standard.object(forKey: DefaultsKey.dimmedDisplaySavedBrightness) as? Double
        else { return }
        savedDisplayBrightness = saved
        restoreDimmedDisplay()
        updateLidObserver()
    }

    /// Watches the lid while dimming is armed or a restore is still owed.
    private func updateLidObserver() {
        guard lidDimmingArmed || savedDisplayBrightness != nil else {
            if lidDimmingNotification != 0 { IOObjectRelease(lidDimmingNotification) }
            lidDimmingNotification = 0
            if let lidDimmingNotificationPort { IONotificationPortDestroy(lidDimmingNotificationPort) }
            lidDimmingNotificationPort = nil
            lidClosedForDimming = nil
            return
        }
        guard lidDimmingNotificationPort == nil else { return }
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return }
        defer { IOObjectRelease(root) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        let result = IOServiceAddInterestNotification(
            port, root, kIOGeneralInterest, { context, _, _, _ in
                guard let context else { return }
                let manager = Unmanaged<KeepAwakeManager>.fromOpaque(context).takeUnretainedValue()
                DispatchQueue.main.async { [weak manager] in manager?.lidStateMayHaveChanged() }
            }, Unmanaged.passUnretained(self).toOpaque(), &lidDimmingNotification)
        guard result == KERN_SUCCESS else {
            IONotificationPortDestroy(port)
            return
        }
        lidDimmingNotificationPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        lidStateMayHaveChanged() // the lid may already be shut
    }

    /// General interest fires for far more than the lid, so the state is
    /// compared with the last one seen. A callback queued before the observer
    /// went away finds no port and does nothing.
    private func lidStateMayHaveChanged() {
        guard lidDimmingNotificationPort != nil else { return }
        let closed = BrightnessService.lidClosed() ?? false
        guard closed != lidClosedForDimming else { return }
        lidClosedForDimming = closed
        if !closed {
            restoreDimmedDisplay()
        } else if lidDimmingArmed, savedDisplayBrightness == nil,
                  let brightness = LidDisplayDimmer.currentBrightness(), brightness > 0 {
            // A panel that already reads zero is asleep; saving that would restore it to black.
            savedDisplayBrightness = brightness
            UserDefaults.standard.set(brightness, forKey: DefaultsKey.dimmedDisplaySavedBrightness)
            LidDisplayDimmer.setBrightness(0)
            Self.log.log("lid closed: dimmed the built-in display, saved \(brightness)")
        }
    }

    /// The saved level and its marker stay until a write succeeds: right as the
    /// lid opens the panel can take a few seconds to come back. Retries cover
    /// about three seconds, and the lid observer stays armed so the next lid
    /// opening tries again.
    private func restoreDimmedDisplay(attemptsLeft: Int = 6) {
        guard let saved = savedDisplayBrightness else { return }
        if LidDisplayDimmer.setBrightness(saved) {
            savedDisplayBrightness = nil
            UserDefaults.standard.removeObject(forKey: DefaultsKey.dimmedDisplaySavedBrightness)
            Self.log.log("restored the built-in display to \(saved)")
            updateLidObserver()
        } else if attemptsLeft > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.restoreDimmedDisplay(attemptsLeft: attemptsLeft - 1)
            }
        }
    }

    // MARK: - Battery and heat protection

    private func startBatteryWatch() {
        stopBatteryWatch()
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.checkBattery() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        batteryTimer = timer
        checkBattery()
    }

    private func stopBatteryWatch() {
        batteryTimer?.invalidate()
        batteryTimer = nil
    }

    private func checkBattery() {
        guard isActive else { return }
        // Every closed-lid session, however it started. A rule that still holds
        // must not start it again as soon as the Mac has cooled in a bag. A
        // docked Mac is on a desk, and macOS keeps it on either way.
        if clamshellActive, BrightnessService.lidClosed() == true,
           FanControlResumePolicy.defersResume(thermalState: ProcessInfo.processInfo.thermalState),
           !(Self.hasExternalDisplay() == true && SystemInfo.batterySnapshot()?.isOnBattery == false) {
            holdAutomation()
            deactivate(reason: .heat)
        } else if batteryProtectionPercent() != nil {
            deactivate(reason: .battery)
        }
    }

    /// The battery level while battery protection would end any session at
    /// once (on battery, at or below the limit); nil when a session can run.
    func batteryProtectionPercent() -> Int? {
        let limit = Defaults.sanitizedBatteryLimit(UserDefaults.standard.integer(forKey: DefaultsKey.batteryLimit))
        guard limit > 0,
              let battery = SystemInfo.batterySnapshot(),
              KeepAwakeCoordination.onBattery(reported: battery.isOnBattery,
                                              bentoDischargeOnAdapter: Self.bentoDischargeOnAdapter()),
              battery.percent <= limit else { return nil }
        return battery.percent
    }

    /// Bento's charge limit or calibration draining the battery on the adapter
    /// makes macOS report Battery Power. Keep Awake's own rules don't count
    /// that as unplugging; lid sleep still follows what macOS reports.
    private static func bentoDischargeOnAdapter() -> Bool {
        let power = PowerControlService.shared
        return KeepAwakeCoordination.isBentoDischargeOnAdapter(
            state: power.state, adapterPresent: power.battery?.adapterPresent == true)
    }

    // MARK: - Optional pointer activity

    private func syncMouseJiggleTimer() {
        let defaults = UserDefaults.standard
        guard isActive, !sessionPausedForScreenLock,
              defaults.bool(forKey: DefaultsKey.keepAwakeMouseJiggleEnabled) else {
            stopMouseJiggleTimer()
            return
        }
        let interval = TimeInterval(Defaults.sanitizedKeepAwakeMouseJiggleInterval(
            defaults.integer(forKey: DefaultsKey.keepAwakeMouseJiggleInterval)) * 60)
        guard mouseJiggleTimer?.timeInterval != interval else { return }
        stopMouseJiggleTimer()
        let timer = Timer(timeInterval: interval, repeats: true) { _ in Self.jiggleMousePointer() }
        timer.tolerance = min(10, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        mouseJiggleTimer = timer
    }

    private func stopMouseJiggleTimer() {
        mouseJiggleTimer?.invalidate()
        mouseJiggleTimer = nil
    }

    /// Nudges the pointer one point and straight back: activity for apps
    /// that watch idle time, without visibly moving it.
    private static func jiggleMousePointer() {
        guard let point = CGEvent(source: nil)?.location else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        for x in [point.x >= 1 ? point.x - 1 : point.x + 1, point.x] {
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                    mouseCursorPosition: CGPoint(x: x, y: point.y), mouseButton: .left)?.post(tap: .cghidEventTap)
        }
    }
}
