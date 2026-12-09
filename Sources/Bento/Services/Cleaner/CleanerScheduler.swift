// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine

/// Cleans what a manual scan would pre-check, on the user's schedule.
/// Nothing exists while the schedule is off.
final class CleanerScheduler: ObservableObject {
    static let shared = CleanerScheduler()

    @Published private(set) var nextFire: Date?

    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var clockObservers: [NSObjectProtocol] = []
    private var runObserver: AnyCancellable?

    private init() {}

    func syncWithPreferences() {
        let frequency = CleanerSchedule.Frequency.sanitized(
            UserDefaults.standard.string(forKey: DefaultsKey.cleanerScheduleFrequency) ?? "off")
        guard AppFeature.cleaner.isAvailable, frequency != .off else {
            stop()
            return
        }
        installWakeObserver()
        scheduleNext()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        wakeObserver = nil
        for observer in clockObservers { NotificationCenter.default.removeObserver(observer) }
        clockObservers = []
        runObserver = nil
        if nextFire != nil { nextFire = nil }
    }

    private func installWakeObserver() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
            self?.rescheduleAfterWake()
        }
        // The chosen time is wall-clock time.
        clockObservers = [NSNotification.Name.NSSystemTimeZoneDidChange,
                          NSNotification.Name.NSSystemClockDidChange].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil,
                                                   queue: .main) { [weak self] _ in
                self?.scheduleNext()
            }
        }
    }

    private var settings: (frequency: CleanerSchedule.Frequency, hour: Int, minute: Int, weekday: Int) {
        let defaults = UserDefaults.standard
        return (CleanerSchedule.Frequency.sanitized(
                    defaults.string(forKey: DefaultsKey.cleanerScheduleFrequency) ?? "off"),
                defaults.integer(forKey: DefaultsKey.cleanerScheduleHour),
                defaults.integer(forKey: DefaultsKey.cleanerScheduleMinute),
                defaults.integer(forKey: DefaultsKey.cleanerScheduleWeekday))
    }

    private func rescheduleAfterWake() {
        guard let timer, timer.isValid else { return }
        schedule(at: CleanerSchedule.wakeFireDate(armedFire: timer.fireDate, now: Date()))
    }

    private func scheduleNext() {
        let current = settings
        guard current.frequency != .off else { return }

        let defaults = UserDefaults.standard
        let lastRunStamp = defaults.double(forKey: DefaultsKey.cleanerLastAutoRun)
        let lastRun = lastRunStamp > 0 ? Date(timeIntervalSince1970: lastRunStamp) : nil

        let fireDate: Date
        if CleanerSchedule.missedRun(now: Date(), lastRun: lastRun,
                                     frequency: current.frequency,
                                     hour: current.hour, minute: current.minute,
                                     weekday: current.weekday) {
            // Missed while off: run soon, but not during launch.
            fireDate = Date().addingTimeInterval(CleanerSchedule.catchUpDelay)
        } else if let next = CleanerSchedule.nextFireDate(after: Date(),
                                                          frequency: current.frequency,
                                                          hour: current.hour, minute: current.minute,
                                                          weekday: current.weekday) {
            fireDate = next
        } else {
            return
        }
        schedule(at: fireDate)
    }

    private func schedule(at fireDate: Date) {
        timer?.invalidate()
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            self?.runAutomaticCleanup()
        }
        // A minute late reads as broken.
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if nextFire != fireDate { nextFire = fireDate }
    }

    /// Scan, clean what the scan pre-checked, record the outcome.
    private func runAutomaticCleanup() {
        let cleaner = JunkCleaner.shared
        guard cleaner.phase == .idle, runObserver == nil else {
            // A manual session wins; retry in ten minutes.
            schedule(at: Date().addingTimeInterval(600))
            return
        }

        // dropFirst skips the replayed current value (.idle).
        runObserver = cleaner.$phase
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                guard let self else { return }
                switch phase {
                case .results:
                    if cleaner.selectedCount > 0 {
                        cleaner.cleanSelected(escalate: false)
                    } else {
                        self.finishRun(freed: 0, failed: 0)
                    }
                case let .done(freed, failed):
                    self.finishRun(freed: freed, failed: failed)
                case .idle:
                    // The user (or a reset) interrupted the automatic pass.
                    self.runObserver = nil
                    self.scheduleNext()
                default:
                    break
                }
            }
        cleaner.scan(attended: false)
    }

    private func finishRun(freed: Int64, failed: Int) {
        runObserver = nil
        JunkCleaner.shared.reset()
        let defaults = UserDefaults.standard
        defaults.set(Date().timeIntervalSince1970, forKey: DefaultsKey.cleanerLastAutoRun)
        defaults.set(freed, forKey: DefaultsKey.cleanerLastAutoFreed)
        defaults.set(failed, forKey: DefaultsKey.cleanerLastAutoFailed)
        notifyIfWanted(freed: freed, failed: failed)
        scheduleNext()
    }

    /// Posts even when nothing was found, as proof of life.
    private func notifyIfWanted(freed: Int64, failed: Int) {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.cleanerScheduleNotify) else { return }
        let strings = L10n.shared.s
        var sentences: [String] = []
        if freed > 0 {
            sentences.append(String(format: strings.cleanerAutoNotificationFormat,
                                    ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)))
        }
        // An unattended pass never escalates, so say what it left behind.
        if failed > 0 {
            sentences.append(strings.uninstallerSomeFailed)
        }
        if sentences.isEmpty { sentences.append(strings.cleanerNothingFound) }
        Notifier.post(title: strings.cleanerScheduleTitle, body: sentences.joined(separator: " "))
    }
}
