// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine

/// Open reminders for Today and the launcher. It reads only while one of them
/// shows reminders, and only a click on an Allow button asks for access.
final class ReminderService: ObservableObject {
    static let shared = ReminderService(
        store: EventKitReminderStore(),
        isOn: { AppFeature.menuBarClock.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.todayShowsReminders) })

    @Published private(set) var access: ReminderAccess = .notDetermined
    /// Open ones, and those ticked off since a surface last opened.
    @Published private(set) var items: [ReminderItem] = []
    /// False until the first answer, so nothing claims "nothing due" early.
    @Published private(set) var loaded = false
    private(set) var lists: [ReminderList] = []
    private(set) var usualList: ReminderList?

    let isOn: () -> Bool
    private let store: ReminderStoring
    private let inBackground: (@escaping () -> Void) -> Void
    private let onMain: (@escaping () -> Void) -> Void
    private var viewers: Set<UUID> = []
    private var ticked: [String: ReminderItem] = [:]
    private var saving: Set<String> = []
    private var generation = 0

    private static let queue = DispatchQueue(label: "com.sachinmitra.bento.reminders", qos: .userInitiated)

    init(store: ReminderStoring, isOn: @escaping () -> Bool,
         inBackground: @escaping (@escaping () -> Void) -> Void = { queue.async(execute: $0) },
         onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.store = store
        self.isOn = isOn
        self.inBackground = inBackground
        self.onMain = onMain
        store.onChange = { [weak self] in
            guard let self, !self.viewers.isEmpty else { return }
            self.refresh()
        }
    }

    // MARK: Reading

    func setVisible(_ visible: Bool, viewer: UUID) {
        if !visible {
            viewers.remove(viewer)
        } else if viewers.insert(viewer).inserted {
            ticked = [:]
            refresh()
        }
    }

    /// Reads access and the lists, never the reminders.
    func prepare(_ changed: (() -> Void)? = nil) {
        guard isOn() else { return }
        inBackground { [self] in
            let access = store.access
            let lists = access == .granted ? store.lists() : ([], nil)
            onMain { [self] in
                let differs = access != self.access || lists.0 != self.lists || lists.1 != usualList
                (self.lists, usualList) = lists
                if access != self.access { self.access = access }
                if differs { changed?() }
            }
        }
    }

    private func refresh() {
        generation += 1
        let current = generation
        guard isOn() else { return show([], loaded: false) }
        prepare()
        inBackground { [self] in
            guard store.access == .granted else { return onMain { self.show([], loaded: false) } }
            store.fetchOpen { found in
                self.onMain {
                    guard self.generation == current else { return }
                    self.show(found, loaded: true)
                }
            }
        }
    }

    private func show(_ open: [ReminderItem], loaded: Bool) {
        // One that is open again, here or on the phone, is no longer ticked.
        for item in open { ticked[item.id] = nil }
        let next = loaded ? ReminderSupport.sorted(open + ticked.values) : []
        if items != next { items = next }
        if self.loaded != loaded { self.loaded = loaded }
    }

    // MARK: Asking and changing

    /// Asks macOS once. After a refusal only System Settings can change it.
    func requestAccess(_ then: @escaping () -> Void = {}) {
        guard access != .denied else { return Permissions.shared.openRemindersSettings() }
        inBackground { [self] in
            store.requestAccess {
                self.onMain {
                    self.prepare()
                    self.inBackground { self.onMain(then) } // Once the new access is in.
                    if !self.viewers.isEmpty { self.refresh() }
                }
            }
        }
    }

    /// `then` gets what went wrong, or nil.
    func add(_ draft: ReminderDraft, then: @escaping (String?) -> Void) {
        change({ try $0.add(draft) }, then: then)
    }

    func toggle(_ item: ReminderItem, then: @escaping (String?) -> Void) {
        // Ticking a repeating one moves it on, so there is nothing to bring back.
        guard !(item.isDone && item.repeats), saving.insert(item.id).inserted else { return }
        var next = item
        next.isDone.toggle()
        replace(next)
        change({ try $0.setDone(item.id, next.isDone) }) { [self] error in
            saving.remove(item.id)
            // After a refusal the next answer shows it as it was.
            if error == nil { ticked[item.id] = next.isDone ? next : nil }
            then(error)
        }
    }

    func move(_ item: ReminderItem, to due: Date, then: @escaping (String?) -> Void) {
        change({ try $0.move(item.id, to: due) }, then: then)
    }

    private func replace(_ item: ReminderItem) {
        generation += 1 // An answer already on its way is out of date.
        items = items.map { $0.id == item.id ? item : $0 }
    }

    private func change(_ work: @escaping (ReminderStoring) throws -> Void, then: @escaping (String?) -> Void) {
        inBackground { [self] in
            var problem: String?
            do { try work(store) } catch { problem = error.localizedDescription }
            onMain { [self] in
                then(problem)
                if !viewers.isEmpty { refresh() }
            }
        }
    }

    static func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
