// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices

/// Remembers which windows and applications the user actually used, most
/// recent first.
final class WindowUseTracker {
    /// Replaced only by tests, which each start with no history.
    static var shared = WindowUseTracker()

    private let lock = NSLock()
    private var windowHistory: [CGWindowID] = []
    private var appHistory: [pid_t] = []
    private var focusHistory = WindowFocusHistory()
    /// False from the moment the feature is switched off.
    private var recording = false
    private var watcher: WindowFocusWatcher?

    // MARK: - History

    /// Most recently used windows, most recent first.
    var windows: [CGWindowID] { lock.withLock { windowHistory } }

    /// Most recently used applications, most recent first.
    var apps: [pid_t] { lock.withLock { appHistory } }

    var historyRevision: UUID { lock.withLock { focusHistory.revision } }

    /// The activation the history is following now.
    var currentRequest: WindowFocusHistory.Request? { lock.withLock { recording ? focusHistory.current : nil } }

    func frontAppFocus(for pid: pid_t, appPID: pid_t? = nil) -> WindowFocusHistory.FrontAppFocus {
        lock.withLock { focusHistory.frontAppFocus(for: pid, appPID: appPID) }
    }

    func recordObservedFocus(windowID: CGWindowID, pid: pid_t) {
        lock.withLock {
            guard recording, let request = focusHistory.current, request.focusPID == pid,
                  focusHistory.focus(windowID, for: request) else { return }
            windowHistory = WindowUseOrder.promoting(windowID, in: windowHistory)
        }
    }

    func recordDestroyedWindow(_ windowID: CGWindowID) {
        lock.withLock {
            guard recording else { return }
            let index = windowHistory.firstIndex(of: windowID)
            if let index { windowHistory.remove(at: index) }
            focusHistory.destroyed(windowID, wasRanked: index != nil)
        }
    }

    /// Rank of an application; one never seen sorts after every known one.
    func rank(of pid: pid_t) -> Int { lock.withLock { appHistory.firstIndex(of: pid) ?? Int.max } }

    /// Records a switch the switcher itself performed.
    func recordSwitch(to windowID: CGWindowID?, pid: pid_t, from previous: CGWindowID?, focusPID: pid_t? = nil,
                      sourceRequest: WindowFocusHistory.Request? = nil) {
        lock.withLock {
            guard recording else { return }
            focusHistory.switched(to: windowID, pid: pid, previous: previous, focusPID: focusPID,
                                  sourceRequest: sourceRequest)
            for used in [previous, windowID].compactMap({ $0 }) {
                windowHistory = WindowUseOrder.promoting(used, in: windowHistory)
            }
        }
    }

    /// A grouped switch can commit before the source app's new window is listed.
    func confirmSwitchSource(_ window: CGWindowID, replacing previous: CGWindowID,
                             for request: WindowFocusHistory.Request) {
        lock.withLock {
            guard recording, window != previous, let anchor = windowHistory.firstIndex(of: previous),
                  focusHistory.focus(window, for: request) else { return }
            if let position = windowHistory.firstIndex(of: window) {
                guard position > anchor else { return }
                windowHistory.remove(at: position)
            }
            windowHistory.insert(window, at: anchor)
            if windowHistory.count > WindowUseOrder.limit { windowHistory.removeLast() }
        }
    }

    /// Drops what no longer exists and files windows that were never focused,
    /// using the window server's front-to-back order.
    func reconcile(existingWindows: Set<CGWindowID>, frontToBack: FrontToBack, running: Set<pid_t>, revision: UUID) {
        lock.withLock {
            guard recording else { return }
            // The window set belongs to the query that captured `revision`.
            if focusHistory.revision == revision {
                windowHistory = WindowUseOrder.reconciled(windowHistory, existing: existingWindows,
                                                          frontToBack: frontToBack.windows)
                appHistory = WindowUseOrder.reconciled(appHistory, existing: running, frontToBack: frontToBack.apps)
            }
            focusHistory.reconcile(windows: existingWindows, revision: revision)
        }
    }

    func order(_ entries: [WindowUseOrder.Entry], frontToBack: [CGWindowID]) -> [Int] {
        lock.withLock {
            focusHistory.order(entries, baseline: WindowUseOrder.order(
                entries, windowHistory: windowHistory, appHistory: appHistory, frontToBack: frontToBack))
        }
    }

    /// What is on screen, front to back.
    struct FrontToBack {
        var windows: [CGWindowID] = []
        var apps: [pid_t] = []
    }

    static func frontToBack() -> FrontToBack {
        var order = FrontToBack()
        var seen = Set<pid_t>()
        for row in WindowServerWindow.onScreen() where row.layer == 0 {
            guard let id = row.id else { continue }
            order.windows.append(id)
            if let pid = row.ownerPID, seen.insert(pid).inserted { order.apps.append(pid) }
        }
        return order
    }

    // MARK: - Lifecycle

    /// The history feeds the switcher and Window Layout's "every app" actions;
    /// with both features off in the hub, nothing observes anything.
    func syncWithFeatures() {
        if AppFeature.switcher.isAvailable || AppFeature.windowLayout.isAvailable { start() } else { stop() }
    }

    func start() {
        guard watcher == nil else { return }
        startRecording(frontmostPID: DesktopPort.current.frontmostPID())
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(workspaceChanged(_:)),
                           name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(workspaceChanged(_:)),
                           name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        // Read on main and handed over, so the watcher never has to ask AppKit
        // for the application list from its own thread.
        let running = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        watcher = WindowFocusWatcher(self) { [self] in
            // First history of the session: the window server's front-to-back order is
            // the only account of what was used before the app was even running.
            let revision = historyRevision
            reconcile(existingWindows: Set(DesktopPort.current.windows(.optionAll).compactMap(\.id)),
                      frontToBack: Self.frontToBack(), running: running, revision: revision)
        }
    }

    func stop() {
        guard let watcher else { return }
        self.watcher = nil
        lock.withLock {
            recording = false
            windowHistory = []
            appHistory = []
            focusHistory = WindowFocusHistory()
        }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        watcher.stop()
    }

    func startRecording(frontmostPID: pid_t?) {
        lock.withLock { recording = true }
        if let frontmostPID { activated(frontmostPID) }
    }

    @objc private func workspaceChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let pid = app.processIdentifier
        guard note.name == NSWorkspace.didActivateApplicationNotification else { return terminated(pid) }
        // Our own activation during a handoff is `ActivationHandoff` self-
        // activating on the way out; ranking it would put Bento ahead of the
        // app the user left.
        activated(pid, isHandoff: pid == ProcessInfo.processInfo.processIdentifier && ActivationHandoff.isHandingOff)
    }

    /// The application half is exact and free, so it lands right away; the
    /// window half needs Accessibility and happens on the watcher thread.
    func activated(_ pid: pid_t, isHandoff: Bool = false) {
        lock.withLock {
            guard recording else { return }
            if !isHandoff { appHistory = WindowUseOrder.promoting(pid, in: appHistory) }
            _ = focusHistory.activate(pid, recording: !isHandoff)
        }
        watcher?.follow(currentRequest)
    }

    func terminated(_ pid: pid_t) {
        lock.withLock {
            appHistory.removeAll { $0 == pid }
            focusHistory.terminated(pid)
        }
    }

    /// Asks the app for its focused window. False when it could not say, or
    /// when the user has moved on since.
    func readFocusedWindow(for request: WindowFocusHistory.Request) -> Bool {
        guard lock.withLock({ recording && focusHistory.beginFocusRead(for: request) }) else { return false }
        let windowID = WindowActivator.focusedWindowID(for: request.focusPID)
        return lock.withLock {
            guard recording, focusHistory.finishFocusRead(windowID, for: request), let windowID else { return false }
            windowHistory = WindowUseOrder.promoting(windowID, in: windowHistory)
            return true
        }
    }
}

/// Watches the front application's focused window from a thread of its own: an
/// app that is not servicing its run loop can hold up any request sent to it.
private final class WindowFocusWatcher {
    private let tracker: WindowUseTracker
    private let lock = NSLock()
    private var runLoop: CFRunLoop?
    private var isStopped = false

    // Touched only on the watcher's thread.
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var retryTimer: Timer?

    init(_ tracker: WindowUseTracker, prepare: @escaping () -> Void) {
        self.tracker = tracker
        let thread = Thread { [self] in
            autoreleasepool {
                lock.withLock { runLoop = CFRunLoopGetCurrent() }
                // Never signalled: it keeps the run loop alive between
                // activations without a timer waking the machine for nothing.
                RunLoop.current.add(Port(), forMode: .default)
                prepare()
                retarget(tracker.currentRequest)
                while !lock.withLock({ isStopped }) { CFRunLoopRun() }
                detach()
            }
        }
        thread.name = "Bento Window Focus"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// Never joins, so a teardown cannot deadlock against work the thread is
    /// running on the main thread.
    func stop() {
        lock.withLock { isStopped = true }
        perform { CFRunLoopStop(CFRunLoopGetCurrent()) }
    }

    /// Before its run loop exists, the watcher is about to read the current request itself.
    func follow(_ request: WindowFocusHistory.Request?) {
        perform { [self] in retarget(request) }
    }

    private func perform(_ work: @escaping () -> Void) {
        guard let runLoop = lock.withLock({ runLoop }) else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, work)
        CFRunLoopWakeUp(runLoop)
    }

    private func retarget(_ request: WindowFocusHistory.Request?, attempt: Int = 0) {
        guard !lock.withLock({ isStopped }), tracker.currentRequest == request else { return }
        detach()
        let port = AccessibilityPort.current
        guard let request, port.isTrusted() else { return }
        let application = AXUIElementCreateApplication(request.focusPID)
        // Without this, an unresponsive application holds the install for its
        // full default timeout, on this thread, once per switch.
        application.axTimeout(0.35)
        observer = port.makeObserver(request.focusPID) { observer, _, _, context in
            guard let context else { return }
            Unmanaged<WindowFocusWatcher>.fromOpaque(context).takeUnretainedValue().focusChanged(observer)
        }.observer
        var needsRetry = observer == nil
        if let observer {
            observedPID = request.focusPID
            let context = Unmanaged.passUnretained(self).toOpaque()
            for notification in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
                let error = port.observe(observer, application, notification, context)
                if error != .success, error != .notificationUnsupported { needsRetry = true }
            }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        // Activation itself posts no focus change, so the window the app came
        // back to has to be asked for once. A launch may not yet serve AX.
        if !tracker.readFocusedWindow(for: request) || needsRetry, attempt < 3 {
            retryTimer = .scheduledTimer(withTimeInterval: 0.2 * Double(attempt + 1), repeats: false) { [weak self] _ in
                self?.retarget(request, attempt: attempt + 1)
            }
        }
    }

    /// Main-window notifications may name a window that does not have focus.
    private func focusChanged(_ source: AXObserver) {
        guard let observer, CFEqual(observer, source), let request = tracker.currentRequest,
              request.focusPID == observedPID else { return }
        _ = tracker.readFocusedWindow(for: request)
    }

    private func detach() {
        retryTimer?.invalidate()
        retryTimer = nil
        guard let observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        self.observer = nil
        observedPID = nil
    }
}
