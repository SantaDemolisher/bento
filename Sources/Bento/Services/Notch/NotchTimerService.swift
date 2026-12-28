// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine

/// Session state is intentionally memory-only: a settings restore or relaunch
/// must never resurrect a timer from a different day or another Mac.
final class NotchTimerService: ObservableObject {
    static let shared = NotchTimerService()
    @Published private(set) var session = NotchTimerSession()
    private let origin = ContinuousClock.now
    private var completionTask: Task<Void, Never>?
    /// Wakes for the last seconds of a countdown, which the companion watches.
    private var countdownTask: Task<Void, Never>?
    private var suspended = true
    private var launchedFromCommandBar = false
    private let alert = NotchTimerAlert()
    private init() {}

    #if BENTO_DEVELOPMENT
    static func focusSnapshot() -> NotchTimerService {
        let timer = NotchTimerService()
        timer.session.start(mode: .pomodoro, minutes: 25, now: timer.now - 420, focusOwned: true)
        return timer
    }
    #endif

    var now: TimeInterval {
        let parts = origin.duration(to: .now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    private var runsWithoutIsland: Bool { launchedFromCommandBar && AppFeature.commandBar.isAvailable }

    func syncWithPreferences() {
        guard NotchTimerSupport.isEnabled() || session.isFocusOwned || runsWithoutIsland else { stop(); return }
        suspended = false
        finishIfDue(at: now)
        if session.completed { alert.start(enabled: NotchTimerSupport.isSoundEnabled()) }
        scheduleCompletion()
    }

    @discardableResult
    func start(mode: NotchTimerMode, minutes: Int, seconds: Int? = nil, fromLauncher: Bool = false) -> Bool {
        guard fromLauncher ? AppFeature.commandBar.isAvailable : (!suspended && NotchTimerSupport.isEnabled()) else { return false }
        finishIfDue(at: now)
        // A new launcher timer can dismiss a finished countdown, but a
        // running or paused session (including Focus) must be ended explicitly.
        if fromLauncher, session.completed, session.mode == .timer, !session.isFocusOwned { cancel() }
        guard !session.hasSession else { return false }
        launchedFromCommandBar = fromLauncher
        suspended = false
        alert.stop()
        session.start(mode: mode, minutes: minutes, seconds: seconds, now: now, configuration: .load())
        scheduleCompletion()
        askToNotify()
        NotchService.shared.reactMascot(.ready)
        return true
    }

    /// The end falls back to a notification where the island cannot show it.
    private func askToNotify() {
        if session.mode != .stopwatch, runsWithoutIsland || NotchSupport.routes(.timer) { Notifier.requestPermission() }
    }

    /// `resuming` picks up a block already under way, as at launch, which asks for nothing.
    @discardableResult
    func startFocus(pomodoro: Bool, minutes: Int, lockedSeconds: TimeInterval? = nil, resuming: Bool = false) -> Bool {
        finishIfDue(at: now)
        guard !session.hasSession || (session.isFocusOwned && session.completed && !session.canStartNext),
              lockedSeconds.map({ $0.isFinite && $0 > 0 }) ?? true else { return false }
        if session.completed { cancel() }
        alert.stop()
        suspended = false
        let saved = NotchPomodoroConfiguration.load()
        let configuration = NotchPomodoroConfiguration(
            focusMinutes: minutes, shortBreakMinutes: saved.shortBreakMinutes,
            longBreakMinutes: saved.longBreakMinutes, longBreakInterval: saved.longBreakInterval,
            totalSessions: saved.totalSessions
        )
        session.start(mode: pomodoro ? .pomodoro : .timer, minutes: minutes, now: now,
                      configuration: configuration, focusOwned: true, lockedSeconds: lockedSeconds)
        scheduleCompletion()
        if !resuming { askToNotify() }
        if NotchSupport.isEnabled() { NotchService.shared.reactMascot(.ready) }
        return true
    }

    func pauseOrResume() {
        guard !session.isFocusLocked, !suspended,
              NotchTimerSupport.isEnabled() || session.isFocusOwned || runsWithoutIsland else { return }
        let time = now
        finishIfDue(at: time)
        if session.isRunning { session.pause(at: time) }
        else if session.isPaused { session.resume(at: time) }
        scheduleCompletion()
    }

    func startNext() {
        guard !suspended, NotchTimerSupport.isEnabled() || session.isFocusOwned || runsWithoutIsland else { return }
        guard session.canStartNext else { return }
        alert.stop()
        session.startNext(at: now)
        scheduleCompletion()
        NotchService.shared.reactMascot(.ready)
    }

    func cancel() {
        guard !session.isFocusLocked || session.completed else { return }
        alert.stop()
        completionTask?.cancel(); completionTask = nil
        countdownTask?.cancel(); countdownTask = nil
        NotchService.shared.endMascotCountdown(retreating: false)
        session.cancel()
        launchedFromCommandBar = false
    }

    func suspend() {
        guard !session.isFocusOwned, !runsWithoutIsland else { return }
        suspended = true
        alert.suspend()
        completionTask?.cancel(); completionTask = nil
        countdownTask?.cancel(); countdownTask = nil
        NotchService.shared.endMascotCountdown(retreating: false)
    }

    func stop() {
        guard !session.isFocusOwned, !runsWithoutIsland else { return }
        suspend()
        cancel()
    }

    func stopLauncherSession() {
        if launchedFromCommandBar { cancel() }
    }

    private func finishIfDue(at time: TimeInterval) {
        let endedAgo = time - (session.deadline ?? time)
        guard session.finishIfDue(at: time) else { return }
        alert.stop()
        // The notice takes the strip it watched from.
        NotchService.shared.endMascotCountdown(retreating: false)
        let text = FeatureStrings.notchActivities(L10n.shared.language)
        let reaction = NotchMascotSupport.timerReaction(finishing: session.phase)
        let title = session.cycleFinished ? text.pomodoroFinished : text.finished
        let detail = text.phase(session.phase)
        let notch = NotchService.shared
        if !notch.show(NotchNotice(event: .timer, title: title, detail: detail, symbol: "timer", mascot: reaction)),
           !notch.isShowing(.timer) {
            if runsWithoutIsland, WindowPreviewProvider.screenIsInView() { QuickToolHUD.show(icon: "timer", message: title) }
            // Behind a lock screen, say, neither can tell.
            else if runsWithoutIsland || NotchSupport.routes(.timer) { Notifier.post(title: title, body: detail) }
        }
        // It takes the news in the notice, or where it is when the notice cannot show.
        NotchService.shared.reactMascot(reaction)
        alert.start(enabled: NotchTimerSupport.isSoundEnabled(), endedAgo: endedAgo)
    }

    private func scheduleCompletion() {
        completionTask?.cancel(); completionTask = nil
        scheduleCountdown()
        guard !suspended, let deadline = session.deadline else { return }
        let remaining = max(0, deadline - now)
        completionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(remaining), clock: .continuous) }
            catch { return }
            guard let self, !Task.isCancelled, !self.suspended,
                  self.session.isFocusOwned || self.runsWithoutIsland || NotchTimerSupport.isEnabled() else { return }
            self.completionTask = nil
            self.finishIfDue(at: self.now)
        }
    }

    /// The companion comes out for a countdown's last seconds.
    private func scheduleCountdown() {
        countdownTask?.cancel(); countdownTask = nil
        guard !suspended, let deadline = session.deadline else {
            NotchService.shared.endMascotCountdown(retreating: true)
            return
        }
        let remaining = deadline - now
        guard remaining > 1.5 else { return }
        let wait = max(0, remaining - NotchMascotMotion.countdownLead)
        countdownTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(wait), clock: .continuous) }
            catch { return }
            guard let self, !Task.isCancelled, !self.suspended, let deadline = self.session.deadline else { return }
            self.countdownTask = nil
            NotchService.shared.watchMascotCountdown(remaining: deadline - self.now)
        }
    }
}
