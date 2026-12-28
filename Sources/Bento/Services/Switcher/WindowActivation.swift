// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices

/// Shared by the pending writes of one window selection: new input ends them.
final class SwitcherActivationWriteGuard {
    /// Watches keys and clicks without consuming them, until the returned
    /// closure runs.
    static var monitorInput: (@escaping (NSEvent) -> Void) -> () -> Void = { handler in
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let monitors = [NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler),
                        NSEvent.addLocalMonitorForEvents(matching: mask) { handler($0); return $0 }].compactMap { $0 }
        return { monitors.forEach(NSEvent.removeMonitor) }
    }

    private let lock = NSLock()
    private var active = true
    private var stopMonitoring: () -> Void = {}

    init() {
        let startedAt = ProcessInfo.processInfo.systemUptime
        stopMonitoring = Self.monitorInput { [weak self] event in
            // Ignore the event that selected the window and our own activation
            // or Space-travel events.
            guard event.timestamp > startedAt, let cgEvent = event.cgEvent,
                  cgEvent.getIntegerValueField(.eventSourceUnixProcessID) != Int64(WindowActivator.ownPID)
            else { return }
            self?.invalidate()
        }
    }

    var isActive: Bool { lock.withLock { active } }

    func invalidate() { lock.withLock { active = false } }

    deinit {
        if Thread.isMainThread { stopMonitoring() } else { DispatchQueue.main.async(execute: stopMonitoring) }
    }
}

/// Decides, on main, whether a delayed focus pass may still bring its window
/// forward or whether the user has moved on.
final class WindowFocusRetry {
    struct Reading {
        var isMinimized: Bool?
        var windowIDs: Set<CGWindowID> = []
        var focusedWindowID: CGWindowID?
    }

    let target: WindowActivator.Target
    let sourcePID: pid_t?
    let startedMinimized: Bool
    private let knownWindowIDs: Set<CGWindowID>
    private let stopsWhenFocused: Bool
    /// A hop travels across desktops, and the system fronts whatever sits on
    /// top of each one it passes, so only the app's own focus counts.
    private let isTravelling: Bool
    private var wasRestored: Bool
    private(set) var isActive = true

    /// `wasRestored` answers "did a read say this window is restored?"; an
    /// unanswered read is not evidence of a restored window.
    init(_ target: WindowActivator.Target, sourcePID: pid_t?, startedMinimized: Bool, wasRestored: Bool,
         knownWindowIDs: Set<CGWindowID>, stopsWhenFocused: Bool = false, isTravelling: Bool = false) {
        self.target = target
        self.sourcePID = sourcePID
        self.startedMinimized = startedMinimized
        self.wasRestored = wasRestored
        self.knownWindowIDs = knownWindowIDs.isEmpty ? [] : knownWindowIDs.union([target.windowID])
        self.stopsWhenFocused = stopsWhenFocused
        self.isTravelling = isTravelling
    }

    /// The window's own state; off main while an activation runs.
    func read() -> Reading {
        Reading(isMinimized: WindowActivator.windowMinimizedState(windowID: target.windowID, pid: target.ownerPID),
                windowIDs: WindowActivator.windowIDs(ownerPID: target.ownerPID))
    }

    /// Minimizing the window after it was restored ends the retry.
    func observe(isMinimized: Bool?) {
        if isMinimized == false { wasRestored = true }
    }

    /// Reading the focused window can wait on the app, so it happens only when
    /// the answer decides something.
    func needsFocusedWindow(_ reading: Reading, frontmost: pid_t?) -> Bool {
        guard foregroundAllows(reading, frontmost: frontmost), isInFront(frontmost) else { return false }
        return endsWhenFocused(reading) || !knownWindowIDs.isEmpty && !reading.windowIDs.isSubset(of: knownWindowIDs)
    }

    /// `frontmostAfterReading` is who was in front once the focused window had
    /// answered, so a slow answer cannot reclaim an app the user left.
    func shouldContinue(_ reading: Reading, frontmost: pid_t?, frontmostAfterReading: pid_t?? = nil) -> Bool {
        guard isActive else { return false }
        isActive = foregroundAllows(reading, frontmost: frontmost)
            && (frontmostAfterReading.map(isInFront) ?? true)
            && focusAllows(reading, frontmost: frontmost)
        observe(isMinimized: reading.isMinimized)
        return isActive
    }

    private func foregroundAllows(_ reading: Reading, frontmost: pid_t?) -> Bool {
        let isMinimized = reading.isMinimized == true
        guard !isMinimized || startedMinimized && !wasRestored else { return false }
        guard let frontmost, !isInFront(frontmost), frontmost != WindowActivator.ownPID, frontmost != sourcePID
        else { return true }
        // The window is still leaving the Dock, and no source tells us whose turn it is.
        return isMinimized && sourcePID == nil
    }

    /// Z-order cannot identify keyboard focus: a new transparent helper may sit
    /// above a real window. A window opened since the switch keeps its focus.
    private func focusAllows(_ reading: Reading, frontmost: pid_t?) -> Bool {
        guard isInFront(frontmost), let focused = reading.focusedWindowID else { return true }
        if endsWhenFocused(reading), focused == target.windowID { return false }
        return knownWindowIDs.isEmpty || knownWindowIDs.contains(focused)
    }

    private func isInFront(_ pid: pid_t?) -> Bool {
        isTravelling || pid == target.appPID || pid == target.ownerPID
    }

    /// A minimized target keeps its retry until a pass reads it as restored.
    private func endsWhenFocused(_ reading: Reading) -> Bool {
        stopsWhenFocused && !(startedMinimized && reading.isMinimized != false)
    }
}

/// One window coming forward: the first pass, its delayed repeats and the
/// source window staged behind it.
final class WindowActivation {
    private let target: WindowActivator.Target
    private let source: WindowActivator.Source?
    private let generation: UInt64
    private let retry: WindowFocusRetry
    private let writeGuard = SwitcherActivationWriteGuard()
    private var sourceIsStaged = false

    init(target: WindowActivator.Target, source: WindowActivator.Source?, generation: UInt64, retry: WindowFocusRetry) {
        self.target = target
        self.source = source
        self.generation = generation
        self.retry = retry
    }

    private var isCurrent: Bool { WindowActivator.isCurrentActivation(generation) && writeGuard.isActive }

    /// Runs work in `lane` unless the activation has ended by then.
    private func run(_ lane: DesktopPort.Lane, _ work: @escaping () -> Void) {
        DesktopPort.current.run(lane) { if self.isCurrent { work() } }
    }

    func bringForward() {
        WindowActivator.bringForward(target) { self.isCurrent }
    }

    func stageSource() {
        guard let source else { return }
        run(.writes) {
            let staged = WindowActivator.stageSource(source, behind: self.target) { self.isCurrent }
            self.run(.main) { self.sourceIsStaged = staged }
        }
    }

    /// Every delay counts from now, however long the passes before it take.
    func scheduleRetries(_ delays: [TimeInterval]) {
        if retry.startedMinimized {
            run(.reads) {
                let isMinimized = WindowActivator.windowMinimizedState(windowID: self.target.windowID,
                                                                       pid: self.target.ownerPID)
                self.run(.main) { self.retry.observe(isMinimized: isMinimized) }
            }
        }
        scheduleRetry(delays[...], from: AccessibilityPort.current.uptime())
    }

    private func scheduleRetry(_ delays: ArraySlice<TimeInterval>, from start: TimeInterval) {
        guard let delay = delays.first else { return }
        DesktopPort.current.after(max(0, start + delay - AccessibilityPort.current.uptime())) {
            guard self.isCurrent, self.retry.isActive else { return }
            self.readAndDecide { reading in
                self.run(.writes) {
                    WindowActivator.prepareWindow(self.target) { self.isCurrent }
                    self.run(.main) {
                        // One foreground sample decides this round and the
                        // staging below, so the two cannot disagree.
                        let frontmost = DesktopPort.current.frontmostPID()
                        guard self.continues(reading, frontmost: frontmost) else { return }
                        self.bringForward()
                        // A staged source is in front again only when the user went back to it.
                        if !self.sourceIsStaged || frontmost == nil || frontmost == self.source?.pid {
                            self.stageSource()
                        }
                        self.scheduleRetry(delays.dropFirst(), from: start)
                    }
                }
            }
        }
    }

    /// Reads the window off main and continues only while the retry may.
    private func readAndDecide(then proceed: @escaping (WindowFocusRetry.Reading) -> Void) {
        run(.reads) {
            var reading = self.retry.read()
            self.run(.main) {
                let frontmost = DesktopPort.current.frontmostPID()
                guard self.retry.needsFocusedWindow(reading, frontmost: frontmost) else {
                    if self.continues(reading, frontmost: frontmost) { proceed(reading) }
                    return
                }
                self.run(.reads) {
                    reading.focusedWindowID = WindowActivator.focusedWindowID(for: self.target.ownerPID)
                    self.run(.main) {
                        let now = DesktopPort.current.frontmostPID()
                        if self.continues(reading, frontmost: frontmost, frontmostAfterReading: now) {
                            proceed(reading)
                        }
                    }
                }
            }
        }
    }

    private func continues(_ reading: WindowFocusRetry.Reading, frontmost: pid_t?,
                           frontmostAfterReading: pid_t?? = nil) -> Bool {
        let mayContinue = retry.shouldContinue(reading, frontmost: frontmost,
                                               frontmostAfterReading: frontmostAfterReading)
            && DesktopPort.current.app(target.appPID) != nil
        if !mayContinue { writeGuard.invalidate() }
        return mayContinue
    }
}

/// Repeats a whole-app activation while the source leaves fullscreen, until the
/// app was in front once and the user moved on.
final class AppActivationRetry {
    private let pid: pid_t
    private let sourcePID: pid_t?
    private let generation: UInt64
    private var reachedFront: Bool
    private var stopObserving: (() -> Void)?

    init(pid: pid_t, sourcePID: pid_t?, generation: UInt64) {
        self.pid = pid
        self.sourcePID = sourcePID
        self.generation = generation
        reachedFront = DesktopPort.current.frontmostPID() == pid
        stopObserving = DesktopPort.current.observeActivations { [weak self] in
            if $0 == pid { self?.reachedFront = true }
        }
    }

    func start(delays: [TimeInterval]) {
        for (index, delay) in delays.enumerated() {
            DesktopPort.current.after(delay) {
                guard self.stopObserving != nil else { return }
                guard self.shouldRepeat() else { return self.stop() }
                DesktopPort.current.request(self.pid, .activate(allWindows: true))
                if index == delays.count - 1 { self.stop() }
            }
        }
    }

    private func shouldRepeat() -> Bool {
        let frontmost = DesktopPort.current.frontmostPID()
        if frontmost == pid { reachedFront = true }
        let waits = !reachedFront && (frontmost == nil || frontmost == sourcePID || frontmost == WindowActivator.ownPID)
        return WindowActivator.isCurrentActivation(generation) && (frontmost == pid || waits)
            && DesktopPort.current.app(pid) != nil
    }

    private func stop() {
        stopObserving?()
        stopObserving = nil
    }
}

/// Returns to the source window when the user minimizes the window a switch
/// brought forward.
final class SwitcherMinimizeRestore {
    private static let minimizePressed = "AXPressed"

    private let target: WindowActivator.Target
    private let source: WindowActivator.Source
    private let generation: UInt64
    private var observer: AXObserver?
    private var stopObserving: (() -> Void)?
    private var isMinimizing = false
    private var isCompleting = false

    init?(target: WindowActivator.Target, source: WindowActivator.Source, generation: UInt64,
          app: AXUIElement, window: AXUIElement) {
        self.target = target
        self.source = source
        self.generation = generation
        let port = AccessibilityPort.current
        guard let observer = port.makeObserver(target.ownerPID, { _, _, notification, context in
            guard let context else { return }
            Unmanaged<SwitcherMinimizeRestore>.fromOpaque(context).takeUnretainedValue().handle(notification as String)
        }).observer else { return nil }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard port.observe(observer, window, kAXWindowMiniaturizedNotification, context) == .success else { return nil }
        self.observer = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        _ = port.observe(observer, app, kAXFocusedWindowChangedNotification, context)
        _ = port.observe(observer, app, kAXMainWindowChangedNotification, context)
        if let button = window.axElement(kAXMinimizeButtonAttribute) {
            _ = port.observe(observer, button, Self.minimizePressed, context)
        }
        stopObserving = DesktopPort.current.observeActivations { [weak self] in self?.appActivated($0) }
    }

    func invalidate() {
        guard let observer else { return }
        self.observer = nil
        stopObserving?()
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        // This can run inside one of the observer's own callbacks.
        DispatchQueue.main.async { withExtendedLifetime((self, observer)) {} }
    }

    func handle(_ notification: String) {
        guard observer != nil else { return }
        switch notification {
        case kAXWindowMiniaturizedNotification:
            isMinimizing = true
            guard !isCompleting else { return }
            isCompleting = true
            pulse(at: Array(stride(from: 0, through: 0.45, by: 0.003)), endingAt: 0.5)
        case Self.minimizePressed:
            isMinimizing = true
            pulse(at: [0, 0.01, 0.03, 0.06, 0.1, 0.16] + stride(from: 0.24, through: 1.0001, by: 0.04), endingAt: 1.12)
        default:
            if isMinimizing, restoreSource(allowsSystemPromotion: false) { WindowActivator.endMinimizeRestore() }
        }
    }

    /// The system promotes some other window while the Dock animation runs, so
    /// the source is asked for repeatedly until it settles.
    private func pulse(at delays: [TimeInterval], endingAt end: TimeInterval) {
        for delay in delays {
            DesktopPort.current.after(delay) { [weak self] in self?.restoreSource() }
        }
        DesktopPort.current.after(end) { [weak self] in
            guard let self, observer != nil else { return }
            restoreSource()
            WindowActivator.endMinimizeRestore()
        }
    }

    private func appActivated(_ pid: pid_t) {
        if isMinimizing {
            restoreSource()
        } else if ![target.appPID, target.ownerPID, source.pid, WindowActivator.ownPID].contains(pid),
                  !belongsToTarget(pid) {
            WindowActivator.endMinimizeRestore()
        }
    }

    /// Whether it asked for the source. The cheaper checks run first: most
    /// pulses stop before Accessibility has to answer.
    @discardableResult
    private func restoreSource(allowsSystemPromotion: Bool = true) -> Bool {
        guard observer != nil, WindowActivator.isCurrentActivation(generation) else { return false }
        let desktop = DesktopPort.current
        let frontmost = desktop.frontmostPID()
        guard frontmost != source.pid else { return false }
        let isForeign = frontmost.map {
            ![target.appPID, target.ownerPID, WindowActivator.ownPID].contains($0) && !belongsToTarget($0)
        } ?? false
        if isForeign, !allowsSystemPromotion { return false }
        if WindowActivator.windowMinimizedState(windowID: target.windowID, pid: target.ownerPID) != true {
            guard !isForeign, let focused = WindowActivator.focusedWindowID(for: target.ownerPID),
                  focused != target.windowID else { return false }
        }
        guard let app = desktop.app(source.pid) else {
            WindowActivator.endMinimizeRestore()
            return false
        }
        if app.isHidden { desktop.request(source.pid, .unhide) }
        guard let windowID = source.windowID else {
            // A missing source window (including a fullscreen source) is still a
            // return gesture, not a request to raise every window of that app.
            desktop.request(source.pid, .activate(allWindows: false))
            return true
        }
        let window = WindowActivator.Target(windowID: windowID, appPID: source.pid,
                                            ownerPID: source.windowOwnerPID ?? source.pid)
        let isCurrent = { [generation] in WindowActivator.isCurrentActivation(generation) }
        WindowActivator.prepareWindow(window, while: isCurrent)
        WindowActivator.bringForward(window, while: isCurrent)
        return true
    }

    /// Another process of the target's app, unless the source shares that app.
    private func belongsToTarget(_ pid: pid_t) -> Bool {
        let app = DesktopPort.current.app
        guard pid != target.appPID, pid != source.pid, let bundleIdentifier = app(target.appPID)?.bundleIdentifier,
              bundleIdentifier != app(source.pid)?.bundleIdentifier else { return false }
        return app(pid)?.bundleIdentifier == bundleIdentifier
    }
}
