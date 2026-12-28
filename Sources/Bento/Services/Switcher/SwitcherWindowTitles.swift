// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices

/// Reports an app when one of its listed windows changes its title.
final class SwitcherWindowTitles {
    private struct App {
        let windows: [CGWindowID: AXUIElement]
        /// Set until the observer below covers `windows`.
        var registration: Operation?
        var observer: AXObserver?
        var observed: Set<CGWindowID> = []
    }

    private var apps: [pid_t: App] = [:]
    private let queue = OperationQueue()
    var onChange: ((pid_t) -> Void)?

    init() {
        queue.name = "com.sachinmitra.bento.switcher.titles"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 1
    }

    func update(_ current: [CGWindowID: AXUIElement]) {
        var grouped: [pid_t: [CGWindowID: AXUIElement]] = [:]
        for (id, element) in current {
            if let pid = element.axPID { grouped[pid, default: [:]][id] = element }
        }
        for pid in Set(apps.keys).subtracting(grouped.keys) { remove(pid) }
        for (pid, windows) in grouped where apps[pid]?.windows != windows {
            let previous = apps[pid]
            previous?.registration?.cancel()
            let registration = BlockOperation()
            registration.addExecutionBlock { [self, unowned registration] in
                let (observer, accepted) = observe(windows, of: pid) { registration.isCancelled }
                DispatchQueue.main.async { [self] in finish(pid, registration, observer: observer, accepted: accepted) }
            }
            apps[pid] = App(windows: windows, registration: registration, observer: previous?.observer,
                            observed: previous?.observed ?? [])
            queue.addOperation(registration)
        }
    }

    private func finish(_ pid: pid_t, _ registration: Operation, observer: AXObserver?, accepted: Set<CGWindowID>) {
        guard let app = apps[pid], app.registration === registration else { return }
        detach(app)
        apps[pid] = App(windows: app.windows, observer: accepted.isEmpty ? nil : observer, observed: accepted)
        guard let observer, !accepted.isEmpty else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        // A newly covered window may have been renamed since the snapshot.
        if !accepted.isSubset(of: app.observed) { onChange?(pid) }
    }

    /// A busy app gets one more chance to answer each request.
    private func observe(_ windows: [CGWindowID: AXUIElement], of pid: pid_t,
                         isCancelled: () -> Bool) -> (AXObserver?, Set<CGWindowID>) {
        let port = AccessibilityPort.current
        func make() -> (error: AXError, observer: AXObserver?) {
            port.makeObserver(pid) { observer, element, _, context in
                guard let context, let pid = element.axPID else { return }
                let titles = Unmanaged<SwitcherWindowTitles>.fromOpaque(context).takeUnretainedValue()
                if titles.apps[pid]?.observer === observer { titles.onChange?(pid) }
            }
        }
        var made = make()
        if made.error == .cannotComplete, !isCancelled() { made = make() }
        guard let observer = made.observer else { return (nil, []) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        return (observer, Set(windows.filter { _, element in
            guard !isCancelled() else { return false }
            element.axTimeout(0.1)
            var error = port.observe(observer, element, kAXTitleChangedNotification, context)
            if error == .cannotComplete, !isCancelled() { error = port.observe(observer, element, kAXTitleChangedNotification, context) }
            return error == .success || error == .notificationAlreadyRegistered
        }.keys))
    }

    /// WindowServer can list a window before AX supplies an element for it.
    func refreshUnobserved(in items: [SwitcherItem]) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let owners = items.filter { item in
            guard let id = item.windowID, item.pid != ownPID, item.windowOwnerPID != ownPID else { return false }
            let app = apps[item.windowOwnerPID]
            return app?.registration != nil || app?.observed.contains(id) != true
        }.map(\.windowOwnerPID)
        for pid in Set(owners) { onChange?(pid) }
    }

    func stop() {
        for pid in Array(apps.keys) { remove(pid) }
    }

    private func remove(_ pid: pid_t) {
        guard let app = apps.removeValue(forKey: pid) else { return }
        app.registration?.cancel()
        detach(app)
    }

    private func detach(_ app: App) {
        guard let observer = app.observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}
