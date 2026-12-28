// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import CoreGraphics

struct FocusInterruption: Identifiable {
    let id = UUID()
    let name: String
    let preview: String
    let opens: Int
    let countedUsage: Bool
    let readyAt: ContinuousClock.Instant
    let pauseSeconds: Int
    let accessMinutes: Int
}

final class FocusService: ObservableObject {
    static let shared = FocusService()
    static func syncAvailability() { shared.sync() }
    static func stopIfLoaded() {
        guard AppFeature.focus.isAvailable else { return }
        shared.stop()
        shared.shortcuts.finishBeforeTermination()
    }

    @Published private(set) var configuration = FocusConfiguration()
    @Published private(set) var interruption: FocusInterruption?
    @Published private(set) var historyRevision = 0
    @Published var message: String?
    @Published var settingsTab: FocusSettingsTab = .session

    let agenda = FocusAgenda()
    private let shortcuts = FocusShortcuts()
    private lazy var browser = FocusBrowserMonitor { [weak self] pid, url in self?.browserDidChange(pid: pid, url: url) }
    private let timer = NotchTimerService.shared
    private var lifecycle = Set<AnyCancellable>()
    private var observers = Set<AnyCancellable>()
    private var running = false
    private var inactive = false
    private var idle = false
    private let idleThreshold: TimeInterval = 300
    private var idleInput: Any?
    private var idleCheck: DispatchWorkItem?
    private var boundary: DispatchWorkItem?
    private var nextScheduleBoundary: Date?
    private var checkpoint: DispatchWorkItem?
    private var app: NSRunningApplication?
    private var browserURL: URL?
    private var activeRules: [FocusRule] = []
    private var grants: [Pass: ContinuousClock.Instant] = [:]
    private var attempts: [FocusUsageKey: Int] = [:]
    private var attemptDay = ""
    private var pending: Pending?
    private var history: FocusHistory?
    private var ledger = FocusUsageLedger()
    private var eyeBreak = FocusEyeBreakClock()
    private var eyeBreakPanel: FocusEyeBreakPanel?
    private var eyeBreakEnd: Task<Void, Never>?
    private var capture: Capture?
    private var runningFocus = false
    private var appliesSessionRules = false
    private var dnd = FocusDNDOwnership()
    private var focusSessionLive = false

    private struct Pass: Hashable {
        let rule: UUID
        let target: FocusUsageKey
    }

    private struct Pending {
        let pass: Pass
        let app: NSRunningApplication
        let redirectedURL: URL?
    }

    private struct Capture {
        var date: Date
        var began: TimeInterval?
        var seconds: TimeInterval = 0
        var pomodoro: Bool
    }

    private init() {}

    #if BENTO_DEVELOPMENT
    static func snapshot(configuration: FocusConfiguration, history: FocusHistory,
                         events: [NotchCalendarEvent], tab: FocusSettingsTab) -> FocusService {
        let service = FocusService()
        service.configuration = configuration
        service.history = history
        service.settingsTab = tab
        service.agenda.useSnapshot(events)
        return service
    }
    #endif

    func sync() {
        guard AppFeature.focus.isAvailable else { stop(); return }
        let config = FocusConfiguration.decode(UserDefaults.standard.string(forKey: DefaultsKey.focusConfiguration))
        let starting = !running
        if starting {
            running = true
            installLifecycle()
        }
        let updateAgenda = starting || configuration.showsAgenda != config.showsAgenda
        if config != configuration {
            let previous = configuration
            configuration = config
            if previous.schedules != config.schedules { nextScheduleBoundary = nil }
            if previous.retentionDays != config.retentionDays { pruneHistory() }
            if previous.eyeBreakMinutes != config.eyeBreakMinutes {
                dismissEyeBreak()
                eyeBreak = FocusEyeBreakClock()
            }
            if previous.tracksApps != config.tracksApps || previous.tracksWebsites != config.tracksWebsites
                || previous.eyeBreakMinutes != config.eyeBreakMinutes {
                if !config.tracksApps { updateVisit(.app, target: nil, at: Date()) }
                if !config.tracksWebsites { updateVisit(.website, target: nil, at: Date()) }
                if !observers.isEmpty, !inactive {
                    idle = false
                    stopIdleMonitor()
                    scheduleIdleCheck()
                }
            }
        }
        if updateAgenda { agenda.sync(enabled: config.showsAgenda) }
        reevaluate()
    }

    func update(_ change: (inout FocusConfiguration) -> Void) {
        var next = configuration
        change(&next)
        guard next != configuration, let encoded = next.encode() else { return }
        UserDefaults.standard.set(encoded, forKey: DefaultsKey.focusConfiguration)
        sync()
    }

    func start(pomodoro: Bool, minutes: Int? = nil) {
        message = nil
        guard running, FocusHardBlockClient.shared.endsAt == nil else { return }
        if !timer.startFocus(pomodoro: pomodoro, minutes: minutes ?? configuration.focusMinutes) {
            message = "Finish or dismiss the current timer before starting Focus."
        }
    }

    func startHard(minutes: Int, domains: [String]) {
        guard running, !domains.isEmpty, Set(domains).isSubset(of: configuration.hardDomains),
              !timer.session.hasSession || (timer.session.isFocusOwned && timer.session.completed
                                             && !timer.session.canStartNext) else {
            message = "Confirm the current website list and dismiss any other timer first."
            return
        }
        FocusHardBlockClient.shared.start(domains: domains, minutes: minutes) { [weak self] seconds in
            guard let self, self.running else { return }
            _ = self.timer.startFocus(pomodoro: false, minutes: minutes, lockedSeconds: seconds)
        }
    }

    func resumeOrPause() { if timer.session.isFocusOwned { timer.pauseOrResume() } }
    func nextPhase() { if timer.session.isFocusOwned { timer.startNext() } }
    func dismissSession() { if timer.session.isFocusOwned { timer.cancel() } }

    func dismissInterruption() {
        pending = nil
        interruption = nil
        FocusPausePanel.shared.close()
    }

    func allowInterruption() {
        guard let pending, let interruption, ContinuousClock.now >= interruption.readyAt else { return }
        guard pending.pass.rule != Self.limitID || dailyLimitReached(for: pending.pass.target.target) else {
            dismissInterruption()
            return
        }
        grants[pending.pass] = .now + .seconds(interruption.accessMinutes * 60)
        dismissInterruption()
        if let url = pending.redirectedURL, let bundleURL = pending.app.bundleURL {
            let options = NSWorkspace.OpenConfiguration()
            options.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: bundleURL, configuration: options)
        } else {
            pending.app.unhide()
            pending.app.activate()
        }
        scheduleBoundary()
    }

    func historySnapshot(at now: Date = .now) -> FocusHistory {
        loadHistory()
        return ledger.snapshot(at: now, history: history ?? FocusHistory())
    }

    func clearUsage() {
        loadHistory()
        history?.clearUsage()
        ledger = FocusUsageLedger()
        attempts = [:]
        browser.stop()
        app = nil
        browserURL = nil
        saveHistory()
        reevaluate()
    }

    private func stop() {
        guard running else { return }
        running = false
        if timer.session.isFocusOwned, !timer.session.isFocusLocked {
            timer.cancel()
            recordCapture(completed: false)
        }
        runDNDEnd(dnd.sessionEnded())
        focusSessionLive = false
        agenda.sync(enabled: false)
        dismissInterruption()
        dismissEyeBreak()
        stopObserving(at: accountingTime())
        lifecycle.removeAll()
        boundary?.cancel(); boundary = nil
        nextScheduleBoundary = nil
        eyeBreak = FocusEyeBreakClock()
        checkpoint?.cancel(); checkpoint = nil
        grants = [:]; attempts = [:]; activeRules = []
        runningFocus = false
        appliesSessionRules = false
        saveHistory()
        history = nil
    }

    private func installLifecycle() {
        let center = NotificationCenter.default
        center.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.running,
                      self.configuration != FocusConfiguration.decode(
                        UserDefaults.standard.string(forKey: DefaultsKey.focusConfiguration)) else { return }
                self.sync()
            }.store(in: &lifecycle)
        for event in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            center.publisher(for: event).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.calendarChanged() }.store(in: &lifecycle)
        }
        timer.$session.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.timerDidChange($0) }.store(in: &lifecycle)
        let hard = FocusHardBlockClient.shared
        hard.$endsAt.compactMap { $0 }.receive(on: DispatchQueue.main)
            .sink { [weak self] end in
                guard let self, self.running else { return }
                _ = self.timer.startFocus(pomodoro: false, minutes: 1, lockedSeconds: end.timeIntervalSinceNow, resuming: true)
            }.store(in: &lifecycle)
        if UserDefaults.standard.bool(forKey: DefaultsKey.focusRequestsHelper) { hard.refresh() }
    }

    private func timerDidChange(_ session: NotchTimerSession) {
        guard running else { return }
        let focused = session.isFocusOwned && session.phase == .focus && !session.completed
        if focused {
            if capture == nil {
                capture = Capture(date: Date(), began: nil, pomodoro: session.mode == .pomodoro)
            }
            if session.isRunning, capture?.began == nil { capture?.began = timer.now }
            if session.isPaused { checkpointCapture() }
        } else if capture != nil {
            recordCapture(completed: session.isFocusOwned && session.phase == .focus && session.completed,
                          duration: session.duration)
        }
        let nowRunning = focused && session.isRunning
        let appliesRules = nowRunning && !session.isFocusLocked
        if nowRunning != runningFocus {
            runningFocus = nowRunning
            if nowRunning { beginDND() } else { runDNDEnd(dnd.release()) }
        }
        // Running, paused or between Pomodoro phases: still the same session.
        let live = session.isFocusOwned && session.hasSession && (!session.completed || session.canStartNext)
        if live != focusSessionLive {
            focusSessionLive = live
            if !live { runDNDEnd(dnd.sessionEnded()) }
        }
        if appliesRules != appliesSessionRules {
            appliesSessionRules = appliesRules
            reevaluate()
        }
    }

    /// A Home routine's Focus step set the Focus: no session may switch it
    /// off (or on again over it) on the routine's behalf.
    static func focusSetElsewhere() {
        guard AppFeature.focus.isAvailable else { return }
        shared.dnd.noteFocusSetElsewhere(at: Date(), sessionLive: shared.focusSessionLive)
    }

    private func beginDND() {
        guard let start = dnd.begin(start: configuration.flipDNDOn, end: configuration.flipDNDOff, now: Date()) else { return }
        shortcuts.run(start) { [weak self] in self?.message = "The Focus start shortcut didn’t complete." }
    }

    private func runDNDEnd(_ shortcut: String?) {
        guard let shortcut else { return }
        shortcuts.run(shortcut) { [weak self] in self?.message = "The Focus end shortcut didn’t complete." }
    }

    private func checkpointCapture() {
        guard let began = capture?.began else { return }
        capture?.seconds += max(0, timer.now - began)
        capture?.began = nil
    }

    private func recordCapture(completed: Bool, duration: TimeInterval = 0) {
        checkpointCapture()
        guard let capture else { return }
        self.capture = nil
        loadHistory()
        history?.recordSession(FocusCompletedSession(
            startedAt: capture.date, seconds: completed ? duration : capture.seconds,
            completed: completed, pomodoro: capture.pomodoro
        ))
        saveHistory()
    }

    private func reevaluate() {
        guard running else { return }
        let now = Date()
        let calendar = Calendar.autoupdatingCurrent
        if nextScheduleBoundary.map({ $0 <= now }) ?? true {
            nextScheduleBoundary = configuration.schedules
                .filter { !$0.ruleIDs.isEmpty }
                .compactMap { $0.nextBoundary(after: now, calendar: calendar) }.min()
        }
        activeRules = configuration.activeRules(at: now, calendar: calendar, session: appliesSessionRules)
        grants = grants.filter { $0.value > ContinuousClock.now }
        if let pending {
            let pass = pending.pass
            let isRestricted = pass.rule == Self.limitID
                ? dailyLimitReached(for: pass.target.target, at: now)
                : activeRules.contains { $0.id == pass.rule }
            if !isRestricted || (pass.target.kind == .website && configuration.isAllowed(pass.target.target)) {
                dismissInterruption()
            }
        }
        let watches = watchesIdleTime || !activeRules.isEmpty
        if watches {
            if observers.isEmpty { startObserving() }
            if !inactive && !idle {
                foregroundDidChange(NSWorkspace.shared.frontmostApplication, countOpen: false)
            }
        } else if !observers.isEmpty {
            stopObserving(at: accountingTime())
        }
        updateEyeBreak(at: now)
        scheduleBoundary(at: now)
    }

    private func startObserving() {
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                guard let self, self.running, !self.inactive else { return }
                if self.idle {
                    self.becameActive()
                    return
                }
                let activated = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self.foregroundDidChange(activated, countOpen: true)
                self.scheduleBoundary()
            }.store(in: &observers)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.setInactive(true) }.store(in: &observers)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.setInactive(false) }.store(in: &observers)
        }
        scheduleIdleCheck()
    }

    private func stopObserving(at now: Date) {
        observers.removeAll()
        browser.stop()
        idleCheck?.cancel(); idleCheck = nil
        stopIdleMonitor()
        updateVisit(.app, target: nil, at: now)
        updateVisit(.website, target: nil, at: now)
        app = nil; browserURL = nil; inactive = false; idle = false
    }

    private func setInactive(_ value: Bool) {
        guard inactive != value else { return }
        inactive = value
        if value {
            dismissInterruption()
            dismissEyeBreak()
            let lastActive = accountingTime()
            eyeBreak.pause(at: lastActive)
            flushVisits(at: lastActive)
            app = nil; browserURL = nil
            browser.stop()
            idleCheck?.cancel(); idleCheck = nil
            stopIdleMonitor()
        } else {
            idle = false
            scheduleIdleCheck()
            reevaluate()
            return
        }
        updateEyeBreak(at: Date())
        scheduleBoundary()
    }

    private func foregroundDidChange(_ front: NSRunningApplication?, countOpen: Bool) {
        guard front?.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let now = Date()
        guard let front, let bundleID = front.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier, front.activationPolicy == .regular else {
            updateVisit(.app, target: nil, at: now)
            updateVisit(.website, target: nil, at: now)
            app = nil; browserURL = nil
            browser.stop()
            return
        }
        let didChange = app?.processIdentifier != front.processIdentifier
        app = front
        if didChange {
            browserURL = nil
            updateVisit(.website, target: nil, at: now)
        }
        if configuration.tracksApps {
            updateVisit(.app, target: bundleID, name: front.localizedName ?? bundleID, at: now, countOpen: countOpen)
        }
        let wantsBrowser = configuration.tracksWebsites || activeRules.contains { $0.kind == .website }
        if wantsBrowser { browser.watch(front) } else { browser.stop() }
        if configuration.tracksWebsites, let browserURL, let host = FocusDomain.normalize(browserURL.absoluteString) {
            updateVisit(.website, target: host, name: host, at: now)
        }
        enforce(for: front, url: browserURL)
    }

    private func browserDidChange(pid: pid_t, url: URL?) {
        guard !inactive, !idle, let app, app.processIdentifier == pid else { return }
        let host = url.flatMap { FocusDomain.normalize($0.absoluteString) }
        let oldHost = browserURL.flatMap { FocusDomain.normalize($0.absoluteString) }
        browserURL = url
        if configuration.tracksWebsites {
            updateVisit(.website, target: host, name: host ?? "", at: Date(), countOpen: oldHost != host)
        }
        enforce(for: app, url: url)
    }

    private func enforce(for app: NSRunningApplication, url: URL?) {
        guard let bundleID = app.bundleIdentifier,
              app.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let host = url.flatMap { FocusDomain.normalize($0.absoluteString) }
        if let host, configuration.isAllowed(host) { return }
        let rule: FocusRule
        let target: FocusUsageKey
        if let matched = activeRules.first(where: { $0.matches(bundleID: bundleID, host: host) }) {
            rule = matched
            target = FocusUsageKey(kind: rule.kind == .app ? .app : .website,
                                   target: rule.kind == .app ? bundleID : host ?? rule.target)
        } else if Self.canBlockApp(bundleID), dailyLimitReached(for: bundleID) {
            rule = FocusRule(id: Self.limitID, kind: .app, target: bundleID, name: app.localizedName ?? bundleID)
            target = FocusUsageKey(kind: .app, target: bundleID)
        } else { return }
        let pass = Pass(rule: rule.id, target: target)
        guard grants[pass].map({ $0 <= ContinuousClock.now }) ?? true else { return }

        var redirectedURL: URL?
        if rule.kind == .website {
            guard let host, let confirmed = browser.confirmedURL(for: app.processIdentifier),
                  FocusDomain.normalize(confirmed.absoluteString) == host else { return }
            if let browser = FocusBrowser(rawValue: bundleID), browser.redirect(from: confirmed) {
                redirectedURL = confirmed
            } else {
                guard app.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                      let latest = browser.confirmedURL(for: app.processIdentifier),
                      FocusDomain.normalize(latest.absoluteString) == host, app.hide() else { return }
            }
        } else {
            guard Self.canBlockApp(bundleID) else { return }
            if rule.action == .quit {
                _ = app.terminate()
            } else if !app.hide() { return }
        }
        guard rule.action == .pause || (rule.action == .redirect && redirectedURL == nil) else { return }
        // Another pause can stay on screen while enforcing every activation.
        // Keep its original deadline and destination if the app is reopened.
        guard interruption == nil else { return }
        let day = FocusHistory.dayKey(Date())
        if day != attemptDay { attempts = [:]; attemptDay = day }
        attempts[target, default: 0] += 1
        let tracks = target.kind == .app ? configuration.tracksApps : configuration.tracksWebsites
        let observed = tracks ? historySnapshot().days[day]?[target]?.opens ?? 0 : 0
        let item = FocusInterruption(name: target.kind == .website ? target.target : rule.displayName,
                                     preview: configuration.intention, opens: max(observed, attempts[target] ?? 0),
                                     countedUsage: tracks, readyAt: .now + .seconds(configuration.pauseSeconds),
                                     pauseSeconds: configuration.pauseSeconds, accessMinutes: configuration.accessMinutes)
        pending = Pending(pass: pass, app: app, redirectedURL: redirectedURL)
        interruption = item
        FocusPausePanel.shared.present(item, allow: { [weak self] in self?.allowInterruption() },
                                      dismiss: { [weak self] in self?.dismissInterruption() })
    }

    static func canBlockApp(_ id: String) -> Bool {
        !id.isEmpty && id != Bundle.main.bundleIdentifier && FocusBrowser(rawValue: id) == nil
            && !["com.apple.finder", "com.apple.loginwindow", "com.apple.systempreferences",
                 "com.apple.SecurityAgent", "com.apple.dock", "com.apple.controlcenter"].contains(id)
    }

    private static let limitID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    private func scheduleBoundary(at now: Date = .now) {
        boundary?.cancel(); boundary = nil
        var delays = nextScheduleBoundary.map { [$0.timeIntervalSince(now)] } ?? []
        if let next = grants.values.min() {
            let duration = ContinuousClock.now.duration(to: next).components
            delays.append(Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
        }
        if configuration.tracksApps, let id = ledger.app?.key.target,
           let limit = configuration.dailyLimitMinutes[id] {
            let remaining = Double(limit) * 60 - todaySeconds(bundleID: id, at: now)
            if remaining > 0 { delays.append(remaining + 0.05) }
        }
        if let minutes = configuration.eyeBreakMinutes, eyeBreakPanel == nil, !inactive, !idle {
            delays.append(Double(minutes * 60) - eyeBreak.elapsed(at: accountingTime()))
        }
        guard let delay = delays.min() else { return }
        let work = DispatchWorkItem { [weak self] in self?.reevaluate() }
        boundary = work
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(0.05, delay), execute: work)
    }

    private func todaySeconds(bundleID: String, at now: Date = .now) -> TimeInterval {
        historySnapshot(at: now).days[FocusHistory.dayKey(now)]?[FocusUsageKey(kind: .app, target: bundleID)]?.seconds ?? 0
    }

    private func dailyLimitReached(for bundleID: String, at now: Date = .now) -> Bool {
        configuration.dailyLimitReached(for: bundleID, trackedSeconds: todaySeconds(bundleID: bundleID, at: now))
    }

    private var inputIdleTime: TimeInterval {
        [CGEventType.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    private func accountingTime() -> Date {
        Date().addingTimeInterval(-max(0, inputIdleTime - idleThreshold))
    }

    private var watchesIdleTime: Bool {
        configuration.tracksApps || configuration.tracksWebsites || configuration.eyeBreakMinutes != nil
    }

    private func updateEyeBreak(at now: Date) {
        guard let minutes = configuration.eyeBreakMinutes, eyeBreakPanel == nil, !inactive, !idle else { return }
        eyeBreak.resume(at: now)
        guard eyeBreak.elapsed(at: accountingTime()) >= Double(minutes * 60) else { return }
        eyeBreak = FocusEyeBreakClock()
        let seconds = configuration.eyeBreakSeconds ?? 20
        let end = ContinuousClock.now + .seconds(seconds)
        let panel = FocusEyeBreakPanel(end: end, seconds: seconds, strict: configuration.strictEyeBreaks == true,
                                      skip: { [weak self] in self?.finishEyeBreak(snoozed: false) },
                                      snooze: { [weak self] in self?.finishEyeBreak(snoozed: true) })
        if let panel {
            eyeBreakPanel = panel
            eyeBreakEnd = Task { @MainActor [weak self] in
                do { try await ContinuousClock().sleep(until: end) }
                catch { return }
                self?.finishEyeBreak(snoozed: false)
            }
            return
        }
        let title = "Rest your eyes"
        let detail = "Look 20 feet away for \(seconds) seconds."
        if !NotchSupport.isEnabled()
            || !NotchService.shared.show(NotchNotice(event: .timer, title: title, detail: detail, symbol: "eye")) {
            Notifier.post(title: title, body: detail)
        }
        eyeBreak.resume(at: now)
    }

    private func dismissEyeBreak() {
        eyeBreakEnd?.cancel()
        eyeBreakEnd = nil
        eyeBreakPanel?.close()
        eyeBreakPanel = nil
    }

    private func finishEyeBreak(snoozed: Bool) {
        dismissEyeBreak()
        if snoozed, let minutes = configuration.eyeBreakMinutes {
            eyeBreak.snooze(for: 5 * 60, interval: Double(minutes * 60))
        }
        updateEyeBreak(at: Date())
        scheduleBoundary()
    }

    private func scheduleIdleCheck() {
        idleCheck?.cancel(); idleCheck = nil
        guard !inactive, watchesIdleTime else { return }
        let elapsed = inputIdleTime
        if elapsed >= idleThreshold {
            idle = true
            dismissEyeBreak()
            let lastActive = accountingTime()
            eyeBreak.pause(at: lastActive)
            flushVisits(at: lastActive)
            app = nil; browserURL = nil
            browser.stop()
            if idleInput == nil {
                idleInput = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .keyDown, .scrollWheel]) {
                    [weak self] _ in self?.becameActive()
                }
            }
            // Global keyboard events require Accessibility. Check the input
            // age while idle so typing in the same app can resume accounting.
            scheduleIdlePoll()
            scheduleBoundary()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.scheduleIdleCheck() }
        idleCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleThreshold - elapsed + 0.1, execute: work)
    }

    private func scheduleIdlePoll() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.idle, !self.inactive else { return }
            if self.inputIdleTime < self.idleThreshold { self.becameActive() }
            else { self.scheduleIdlePoll() }
        }
        idleCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func becameActive() {
        guard idle, !inactive else { return }
        stopIdleMonitor()
        idle = false
        scheduleIdleCheck()
        if !idle { foregroundDidChange(NSWorkspace.shared.frontmostApplication, countOpen: false) }
        updateEyeBreak(at: Date())
        scheduleBoundary()
    }

    private func stopIdleMonitor() {
        if let idleInput { NSEvent.removeMonitor(idleInput) }
        idleInput = nil
    }

    private func flushVisits(at now: Date) {
        updateVisit(.app, target: nil, at: now)
        updateVisit(.website, target: nil, at: now)
        saveHistory()
    }

    private func updateVisit(_ kind: FocusUsageKind, target: String?, name: String = "",
                             at now: Date, countOpen: Bool = false) {
        let previous = kind == .app ? ledger.app : ledger.website
        guard previous?.key.target != target else { return }
        loadHistory()
        guard var existing = history else { return }
        ledger.update(kind, target: target, name: name, at: now, countOpen: countOpen, history: &existing)
        history = existing
        historyRevision += 1
        scheduleCheckpoint()
    }

    private func scheduleCheckpoint() {
        guard checkpoint == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.checkpoint = nil
            guard var history = self.history else { return }
            self.ledger.checkpoint(at: self.accountingTime(), history: &history)
            self.history = history
            self.saveHistory()
            if self.ledger.app != nil || self.ledger.website != nil { self.scheduleCheckpoint() }
        }
        checkpoint = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: work)
    }

    private var historyURL: URL? {
        PrivateFileStore.containerURL?.appendingPathComponent("Focus", isDirectory: true)
            .appendingPathComponent("History.json")
    }

    private func loadHistory() {
        guard history == nil else { return }
        let data = historyURL.flatMap { try? Data(contentsOf: $0) }
        history = data.flatMap { try? JSONDecoder().decode(FocusHistory.self, from: $0) } ?? FocusHistory()
        history?.prune(days: configuration.retentionDays, at: Date())
    }

    private func calendarChanged() {
        nextScheduleBoundary = nil
        if let limit = ledger.app, limit.since > Date() { flushVisits(at: Date()) }
        pruneHistory()
        reevaluate()
    }

    private func pruneHistory() {
        guard history != nil || historyURL.map({ FileManager.default.fileExists(atPath: $0.path) }) == true else { return }
        loadHistory()
        saveHistory()
    }

    private func saveHistory() {
        history?.prune(days: configuration.retentionDays, at: Date())
        guard let history, let url = historyURL, let data = try? JSONEncoder().encode(history),
              PrivateFileStore.createDirectory(at: url.deletingLastPathComponent()) else { return }
        if !PrivateFileStore.write(data, to: url) { message = "Bento couldn’t save local Focus history." }
        historyRevision += 1
    }
}
