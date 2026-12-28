// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import EventKit

/// Fills every display shortly before an event. While it is on it holds one
/// timer and watches the calendar, the clock and the lock screen; while it is
/// off, or without calendar access, it holds no timer. Previews work either way.
final class EventAlertService: ObservableObject {
    static let shared = EventAlertService(outside: Outside())

    /// Everything a test replaces.
    struct Outside {
        var defaults = UserDefaults.standard
        var now: () -> Date = { Date() }
        var isAvailable: () -> Bool = { AppFeature.menuBarClock.isAvailable }
        /// Nil without calendar access. Answers on the main thread.
        var read: (DateInterval, @escaping ([TodayEvent]?) -> Void) -> Void = TodayCalendarService.read
        var isAway: () -> Bool = EventAlertService.isLockedOrSwitchedAway
        /// Whether a full screen would land in front of an audience.
        var isWatched: () -> Bool = EventAlertService.isMirroredOrRecording
        var present: ([TodayEvent]) -> Void = { EventAlertPresenter.shared.show($0) }
        var notify: (_ title: String, _ detail: String) -> Void = EventAlertService.postNotice
        var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    }

    @Published private(set) var mutedUntil: Date?
    private(set) var timer: Timer?
    private(set) var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private(set) var showing: [TodayEvent] = []

    private let outside: Outside
    private var access: AnyCancellable?
    private var rules = EventAlertRules()
    private var state = EventAlertState(since: .distantPast)
    private var events: [TodayEvent] = []
    private var readAt: Date?
    private var generation = 0
    private var preview: TodayEvent?
    private var running = false

    /// Read a day ahead, and again well before it runs out.
    private static let horizon: TimeInterval = 86400
    private static let rereadEvery: TimeInterval = 6 * 3600

    init(outside: Outside) { self.outside = outside }

    var isOn: Bool { outside.isAvailable() && outside.defaults.bool(forKey: DefaultsKey.eventAlertsEnabled) }

    // MARK: On and off

    func syncWithPreferences() {
        guard isOn else { return stop() }
        let now = outside.now()
        let latest = EventAlertRules(outside.defaults)
        if running {
            // Choosing a calendar must not fill the screen for a class already under way.
            for event in events where event.start <= now && latest.covers(event) && !rules.covers(event) {
                state.closed.insert(event.id)
            }
        } else {
            running = true
            state = EventAlertState(since: now)
            watch()
        }
        rules = latest
        state.mutedUntil = outside.defaults.object(forKey: DefaultsKey.eventAlertsMutedUntil) as? Date ?? .distantPast
        readAt == nil ? refresh() : update()
    }

    private func stop() {
        running = false
        generation += 1
        observers.forEach { $0.removeObserver($1) }
        observers = []
        access = nil
        events = []
        readAt = nil
        if mutedUntil != nil { mutedUntil = nil }
        update()
    }

    private func watch() {
        func on(_ center: NotificationCenter, _ names: [Notification.Name], _ work: @escaping (EventAlertService) -> Void) {
            for name in names {
                observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    if let self { work(self) }
                }))
            }
        }
        on(.default, [.EKEventStoreChanged, .NSSystemTimeZoneDidChange]) { $0.refresh() }
        on(.default, [.NSSystemClockDidChange]) {
            // Set back, the clock would leave today's events "before" alerts were turned on.
            $0.state.since = min($0.state.since, $0.outside.now())
            $0.refresh()
        }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.didWakeNotification]) { $0.refresh() }
        on(NSWorkspace.shared.notificationCenter, [NSWorkspace.sessionDidResignActiveNotification,
                                                   NSWorkspace.sessionDidBecomeActiveNotification]) { $0.update() }
        on(DistributedNotificationCenter.default(), [.init("com.apple.screenIsLocked"),
                                                     .init("com.apple.screenIsUnlocked")]) { $0.update() }
        access = Permissions.shared.$calendarAccess.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }
    }

    // MARK: Looking

    private func refresh() {
        guard running else { return }
        generation += 1
        let current = generation
        let now = outside.now()
        // A little back, for a deadline that has just passed.
        outside.read(DateInterval(start: now.addingTimeInterval(-600), end: now.addingTimeInterval(Self.horizon))) { [weak self] found in
            guard let self, self.generation == current else { return }
            self.events = found ?? []
            self.readAt = found == nil ? nil : now
            self.update()
        }
    }

    /// Shows what is due and sets the one timer for the next change.
    func update() {
        timer?.invalidate()
        timer = nil
        let now = outside.now()
        if let readAt, running, abs(now.timeIntervalSince(readAt)) >= Self.rereadEvery { return refresh() }
        var times: [Date] = []
        var due: [TodayEvent] = []
        if running {
            let plan = EventAlertPlan(events: events, rules: rules, state: state, now: now)
            due = plan.due
            times = [plan.next, readAt?.addingTimeInterval(Self.rereadEvery)].compactMap { $0 }
            let muted = state.isMuted(at: now) ? state.mutedUntil : nil
            if muted != mutedUntil { mutedUntil = muted }
        }
        if !due.isEmpty || preview.map({ $0.alertEnd <= now }) == true { preview = nil }
        if let preview { times.append(preview.alertEnd) }

        if outside.isAway() {
            due = [] // Nothing over a lock screen. Unlocking looks again.
        } else if let last = due.last, outside.isWatched() {
            state.closed.formUnion(due.map(\.id))
            let countdown = last.countdown(at: now)
            outside.notify(due.map(\.title).joined(separator: ", "), "\(countdown.label) \(countdown.value)")
            return update()
        }
        let shown = due.isEmpty ? preview.map { [$0] } ?? [] : due
        if shown != showing {
            showing = shown
            outside.present(shown)
        }
        guard let next = times.min() else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.update() }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Displays came, went or began mirroring while the alert was up.
    func displaysChanged() {
        update()
        if !showing.isEmpty { outside.present(showing) }
    }

    // MARK: Answers

    func dismiss() {
        state.closed.formUnion(showing.map(\.id))
        preview = nil
        update()
    }

    func snooze() {
        let until = outside.now().addingTimeInterval(EventAlertState.snoozeLength)
        for event in showing { state.snoozed[event.id] = until }
        preview = nil
        update()
    }

    /// Joining one call answers the whole card, which would only cover the call.
    func join(_ event: TodayEvent) {
        if let link = event.meeting?.url, event.id != preview?.id { outside.open(link) }
        dismiss()
    }

    /// Return does what the highlighted button says.
    static func usualJoin(_ events: [TodayEvent]) -> TodayEvent? {
        let calls = events.filter { $0.meeting != nil }
        return calls.count == 1 ? calls[0] : nil
    }

    // MARK: Mute and preview

    func setMuted(_ muted: Bool) {
        let now = outside.now()
        // "Until now" still keeps quiet about what started while muted.
        outside.defaults.set(muted ? now.addingTimeInterval(EventAlertState.muteLength) : now,
                             forKey: DefaultsKey.eventAlertsMutedUntil)
        syncWithPreferences()
    }

    func showPreview() {
        let text = EventAlertStrings.current
        let start = outside.now().addingTimeInterval(60)
        preview = TodayEvent(id: "preview", title: text.sampleTitle, start: start, end: start.addingTimeInterval(60),
                             allDay: false, location: text.samplePlace, calendarTitle: text.preview, color: .systemBlue,
                             meeting: URL(string: "https://zoom.us").map { .init(service: .zoom, url: $0) },
                             calendarItemIdentifier: "")
        update()
    }

    // MARK: One event

    func willAlert(_ event: TodayEvent) -> Bool { isOn && EventAlertRules(outside.defaults).covers(event) }

    /// Whether Today offers to add or remove just this one: nil when it
    /// already counts for another reason, or never can.
    func mark(of event: TodayEvent, now: Date) -> Bool? {
        guard isOn, !event.alertKey.isEmpty, event.start > now else { return nil }
        var rules = EventAlertRules(outside.defaults)
        if rules.marked.remove(event.alertKey) != nil { return rules.covers(event) ? nil : true }
        guard !rules.covers(event) else { return nil }
        rules.marked = [event.alertKey]
        return rules.covers(event) ? false : nil
    }

    func setMarked(_ marked: Bool, _ event: TodayEvent) {
        EventAlertRules.setMarked(marked, event, in: outside.defaults)
        objectWillChange.send()
        syncWithPreferences()
    }

    // MARK: The Mac

    private static func isLockedOrSwitchedAway() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool == true || !SessionActivitySupport.isOnConsole(session)
    }

    /// Another app sharing the screen can't be told apart; these two can.
    private static func isMirroredOrRecording() -> Bool {
        NSScreen.screens.contains { CGDisplayIsInMirrorSet($0.displayID) != 0 }
            || AppFeature.screenRecorder.isAvailable && ScreenRecorderService.shared.isRecording
    }

    private static func postNotice(_ title: String, _ detail: String) {
        if NotchSupport.isEnabled(),
           NotchService.shared.show(NotchNotice(event: .timer, title: title, detail: detail, symbol: "calendar")) { return }
        QuickToolHUD.show(icon: "calendar", message: "\(title) · \(detail)", showsFullMessage: true)
    }
}
