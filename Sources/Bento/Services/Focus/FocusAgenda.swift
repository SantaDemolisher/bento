// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import EventKit

final class FocusAgenda: ObservableObject {
    @Published private(set) var events: [NotchCalendarEvent] = []
    @Published private(set) var authorized = false
    private var subscriptions = Set<AnyCancellable>()
    private var reader: NotchCalendarReader?
    private var task: Task<Void, Never>?

    func sync(enabled: Bool) {
        guard enabled else {
            task?.cancel(); task = nil
            subscriptions.removeAll()
            reader = nil
            events = []
            return
        }
        if reader == nil {
            reader = NotchCalendarReader()
            let notifications = NotificationCenter.default
            for name in [Notification.Name.EKEventStoreChanged, .NSCalendarDayChanged,
                         .NSSystemTimeZoneDidChange, NSApplication.didBecomeActiveNotification] {
                notifications.publisher(for: name).receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
            }
            Permissions.shared.$calendarAccess.dropFirst().receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        }
        refresh()
    }

    #if VORSSAINT_DEVELOPMENT
    func useSnapshot(_ events: [NotchCalendarEvent]) {
        self.events = events
        authorized = true
    }
    #endif

    func requestAccess() { Permissions.shared.requestCalendar() }

    func open(_ event: NotchCalendarEvent) {
        guard let calendar = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        if let url = NotchCalendarSupport.eventURL(event) {
            NSWorkspace.shared.open([url], withApplicationAt: calendar, configuration: configuration)
        } else {
            NSWorkspace.shared.openApplication(at: calendar, configuration: configuration)
        }
    }

    private func refresh() {
        task?.cancel()
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard authorized, let reader, let today = Calendar.current.dateInterval(of: .day, for: Date()) else {
            events = []
            return
        }
        task = Task { @MainActor [weak self] in
            let agenda = await reader.read(interval: today, excluded: NotchCalendarSupport.excludedCalendars())
            guard !Task.isCancelled else { return }
            self?.events = NotchCalendarSupport.ordered(agenda)
        }
    }
}

final class FocusShortcuts {
    private let pending = DispatchGroup()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Bento Focus Shortcuts"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()

    func run(_ name: String, failure: @escaping () -> Void) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        pending.enter()
        queue.addOperation { [pending] in
            defer { pending.leave() }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            // The name is literal and may start with a dash.
            process.arguments = ["run", "--", name]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let finished = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in finished.signal() }
            do {
                try process.run()
                if finished.wait(timeout: .now() + 20) == .timedOut {
                    process.terminate()
                    DispatchQueue.main.async { failure() }
                } else if process.terminationStatus != 0 {
                    DispatchQueue.main.async { failure() }
                }
            } catch {
                DispatchQueue.main.async { failure() }
            }
        }
    }

    func finishBeforeTermination() {
        // Give the queued end shortcut a chance to restore Do Not Disturb
        // without holding up quit indefinitely if Shortcuts is unresponsive.
        _ = pending.wait(timeout: .now() + 5)
    }
}
