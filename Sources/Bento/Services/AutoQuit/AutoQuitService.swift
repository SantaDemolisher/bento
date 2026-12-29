// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Combine

/// Quits an app when its last window closes. An Accessibility observer per
/// regular app watches windows come and go; an app that had a window and drops
/// to none on screen is asked to quit normally, so unsaved-changes dialogs
/// still appear. Apps that launch window-less are never touched, and the
/// exception list keeps any app running. Requires Accessibility.
final class AutoQuitService: ObservableObject {
    static let shared = AutoQuitService()

    /// Bundle ids never auto-quit; mirrors the persisted list for the UI.
    @Published private(set) var exceptions: [String] = []
    /// Menu bar apps explicitly allowed to quit while they are in the Dock.
    @Published private(set) var dockApps: [String] = []

    private static let appNotifications = [
        kAXWindowCreatedNotification,
        kAXMainWindowChangedNotification,
        kAXFocusedWindowChangedNotification,
        kAXApplicationActivatedNotification,
        kAXApplicationDeactivatedNotification,
        kAXApplicationHiddenNotification,
        kAXApplicationShownNotification
    ]
    private static let windowNotifications = [
        kAXUIElementDestroyedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification
    ]
    private static let windowRefreshNotifications = Set([
        kAXWindowCreatedNotification as String,
        kAXWindowDeminiaturizedNotification as String,
        kAXApplicationShownNotification as String,
        kAXApplicationActivatedNotification as String,
        kAXMainWindowChangedNotification as String,
        kAXFocusedWindowChangedNotification as String
    ])

    private var running = false
    private var observers: [pid_t: AXObserver] = [:]
    /// Apps that have shown at least one window since we started watching them.
    /// Only these are eligible to quit, so window-less agents stay put.
    private var hadWindows: [pid_t: Bool] = [:]
    private var launchToken: NSObjectProtocol?
    private var terminateToken: NSObjectProtocol?
    private var activateToken: NSObjectProtocol?
    private var spaceChangeToken: NSObjectProtocol?
    private var closeRequestTap: EventTap?
    private var recentCloseButtonRequests: [pid_t: ContinuousClock.Instant] = [:]
    private var lastScheduledChecks: [pid_t: ContinuousClock.Instant] = [:]
    /// Apps whose attach is waiting on a retry, so a second round never starts.
    private var attachRetries: [pid_t: UUID] = [:]
    private var minimizedWindows: [pid_t: Set<CGWindowID>] = [:]
    /// Apps with a refresh already waiting for the next run loop turn.
    private var pendingRefreshes = Set<pid_t>()
    private struct WindowWatchRetryState {
        let origin: DispatchTime
        var attemptsScheduled: Int
        var pendingTimerID: UUID?
    }
    /// Refreshes that found the app eligible but had no window to watch.
    private var windowWatchRetries: [pid_t: WindowWatchRetryState] = [:]
    private var appsWithUnresolvedMinimizedWindows = Set<pid_t>()

    private let closeRequestGrace: Duration = .seconds(5)

    private init() {
        reloadExceptions()
        reloadDockApps()
    }

    var isRunning: Bool { running }

    // MARK: - Lifecycle

    func syncWithPreferences() {
        let enabled = AppFeature.autoQuit.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.autoQuitEnabled)
        if enabled, Permissions.shared.accessibility {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        guard !running else { return }
        running = true

        let center = NSWorkspace.shared.notificationCenter
        launchToken = center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                         object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.attach(app)
        }
        terminateToken = center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                            object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.detach(pid: app.processIdentifier)
        }
        // Apps that start as background helpers only become regular later, so
        // attach again when they come to the front.
        activateToken = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                           object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.handleAppActivated(app)
        }
        // AX can't describe a window on another Space: retry such apps when the
        // visible Space changes instead of polling them.
        spaceChangeToken = center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                              object: nil, queue: .main) { [weak self] _ in
            self?.rearmWindowWatchRetries()
        }

        for app in NSWorkspace.shared.runningApplications {
            attach(app)
        }
        closeRequestTap = EventTap([.leftMouseDown, .keyDown], place: .tailAppendEventTap, options: .listenOnly,
                                   resumes: { true }, handler: handleCloseRequestEvent)
    }

    /// Force-stops all observers and the close-request tap, e.g. before the
    /// app resets its own permissions.
    func suspend() { stop() }

    private func stop() {
        guard running else { return }
        running = false
        let center = NSWorkspace.shared.notificationCenter
        if let launchToken { center.removeObserver(launchToken) }
        if let terminateToken { center.removeObserver(terminateToken) }
        if let activateToken { center.removeObserver(activateToken) }
        if let spaceChangeToken { center.removeObserver(spaceChangeToken) }
        launchToken = nil
        terminateToken = nil
        activateToken = nil
        spaceChangeToken = nil
        closeRequestTap?.stop()
        closeRequestTap = nil
        // Snapshot the keys — detach(pid:) mutates the dictionary.
        for pid in Array(observers.keys) { detach(pid: pid) }
        observers.removeAll()
        hadWindows.removeAll()
        recentCloseButtonRequests.removeAll()
        lastScheduledChecks.removeAll()
        attachRetries.removeAll()
        minimizedWindows.removeAll()
        pendingRefreshes.removeAll()
        appsWithUnresolvedMinimizedWindows.removeAll()
        windowWatchRetries.removeAll()
    }

    // MARK: - Per-app observers

    private func handleAppActivated(_ app: NSRunningApplication) {
        guard running, app.activationPolicy == .regular else { return }
        let pid = app.processIdentifier
        guard pid != getpid() else { return }
        if observers[pid] != nil {
            scheduleRefresh(pid: pid)
        } else {
            attachRetries[pid] = nil
            attach(app)
        }
    }

    private func attach(_ app: NSRunningApplication, attempt: Int = 0) {
        guard running, !app.isTerminated, app.activationPolicy == .regular else { return }
        let pid = app.processIdentifier
        guard pid != getpid(), observers[pid] == nil else { return }
        // Switching to an app also lands here; one retry round at a time.
        if attempt == 0, attachRetries[pid] != nil { return }

        // A busy launching app (say, on a Keychain prompt) would hold each AX
        // call for the default timeout and freeze typing (issue #189): give up
        // fast and retry with growing spacing.
        let appElement = AXUIElement.app(pid)
        // Probe windows, not the app's role: a role query switches Chromium
        // apps into full accessibility mode for good (issue #953).
        if AccessibilityPort.current.read(appElement, kAXWindowsAttribute).error == .cannotComplete {
            guard attempt < 6 else { return }
            let retryID = UUID()
            attachRetries[pid] = retryID
            let delays = [0.15, 0.4, 1.0, 2.5, 5.0, 10.0]
            let delay = attempt < delays.count ? delays[attempt] : 5.0 * pow(2.0, Double(attempt))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.attachRetries[pid] == retryID else { return }
                self.attachRetries[pid] = nil
                self.attach(app, attempt: attempt + 1)
            }
            return
        }
        var observerRef: AXObserver?
        guard AXObserverCreate(pid, autoQuitAXCallback, &observerRef) == .success,
              let observer = observerRef else { return }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for notification in Self.appNotifications {
            AXObserverAddNotification(observer, appElement, notification as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[pid] = observer

        // Watch the windows that already exist and seed the "had windows" flag.
        refreshWindows(pid: pid, observer: observer)
    }

    private func detach(pid: pid_t) {
        if let observer = observers[pid] {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observers[pid] = nil
        hadWindows[pid] = nil
        recentCloseButtonRequests[pid] = nil
        lastScheduledChecks[pid] = nil
        attachRetries[pid] = nil
        minimizedWindows[pid] = nil
        pendingRefreshes.remove(pid)
        appsWithUnresolvedMinimizedWindows.remove(pid)
        windowWatchRetries[pid] = nil
    }

    /// Called from the C observer callback (on the main run loop).
    func handleAX(observer: AXObserver, element: AXUIElement, notification: String) {
        guard let pid = element.axPID.flatMap({ $0 == 0 ? nil : $0 }) ?? pidForObserver(observer),
              let currentObserver = observers[pid], currentObserver === observer else { return }

        if notification == (kAXWindowMiniaturizedNotification as String) {
            markMinimizedWindow(pid: pid, element: element)
            return
        }
        if notification == (kAXWindowDeminiaturizedNotification as String) {
            clearMinimizedWindow(pid: pid, element: element)
        }
        if notification == (kAXUIElementDestroyedNotification as String) {
            clearMinimizedWindow(pid: pid, element: element)
        }

        if Self.windowRefreshNotifications.contains(notification), observers[pid] != nil {
            scheduleRefresh(pid: pid)
        }
        let event = Self.autoQuitEvents[notification] ?? .other
        if AutoQuitSupport.shouldScheduleWindowCheck(for: event,
                                                     hasRecentCloseRequest: hasRecentCloseButtonRequest(pid: pid)) {
            scheduleWindowChecks(pid: pid)
        }
    }

    private static let autoQuitEvents: [String: AutoQuitWindowEvent] = [
        kAXUIElementDestroyedNotification as String: .windowDestroyed,
        kAXApplicationHiddenNotification as String: .appHidden,
        kAXApplicationDeactivatedNotification as String: .appDeactivated,
        kAXApplicationActivatedNotification as String: .appActivated,
        kAXMainWindowChangedNotification as String: .mainWindowChanged,
        kAXFocusedWindowChangedNotification as String: .focusedWindowChanged,
        kAXWindowCreatedNotification as String: .windowCreated,
        kAXWindowDeminiaturizedNotification as String: .windowDeminiaturized,
        kAXApplicationShownNotification as String: .appShown
    ]

    /// When to look at an app after something closed: a closing window stays
    /// on screen while it fades (~0.25 s), so look three times.
    private static let closeCheckOffsets: [TimeInterval] = [0.35, 1.0, 2.2]

    /// AX can list no windows for an app the window server still shows (busy,
    /// or on another Space), leaving its close unwatched (issue #1008). Retry a
    /// bounded round; offsets are from the round's start.
    private static let windowWatchRetryOffsets: [TimeInterval] = [0.5, 1.5, 4.0]

    private func scheduleWindowChecks(pid: pid_t) {
        // One round of checks covers several windows closing at once.
        guard let observer = observers[pid] else { return }
        let now = ContinuousClock.now
        if let last = lastScheduledChecks[pid], last.duration(to: now) < .milliseconds(250) { return }
        lastScheduledChecks[pid] = now
        let origin = DispatchTime.now()
        for offset in Self.closeCheckOffsets {
            DispatchQueue.main.asyncAfter(deadline: origin + offset) { [weak self] in
                self?.checkWindows(pid: pid, observer: observer)
            }
        }
    }

    private func checkWindows(pid: pid_t, observer: AXObserver, confirm: Bool = true) {
        guard running, let currentObserver = observers[pid], currentObserver === observer,
              hadWindows[pid] == true,
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return }
        let appIsExcepted = AutoQuitSupport.isQuitExempt(bundleIdentifier: app.bundleIdentifier,
                                                        bundleURL: app.bundleURL,
                                                        isInDock: app.activationPolicy == .regular,
                                                        exceptions: exceptions,
                                                        dockApps: dockApps)
        let hiddenByCloseRequest = app.isHidden && hasRecentCloseButtonRequest(pid: pid)

        // Cheap early-outs before any synchronous AX IPC.
        guard !appIsExcepted else { return }
        if app.isHidden && !hiddenByCloseRequest { return }

        // Bounded AX: an unresponsive app must not hold the main thread.
        let appElement = AXUIElement.app(pid)
        let hasMinimizedWindow = hasKnownMinimizedWindow(pid: pid, appElement: appElement)
        let hasVisibleWindow = hasUserFacingWindow(pid: pid, appElement: appElement)
        guard AutoQuitSupport.shouldQuitAfterWindowCheck(hadWindows: true,
                                                         appIsTerminated: false,
                                                         appIsExcepted: appIsExcepted,
                                                         appIsHidden: app.isHidden,
                                                         hiddenByCloseRequest: hiddenByCloseRequest,
                                                         hasKnownMinimizedWindow: hasMinimizedWindow,
                                                         hasUserFacingWindow: hasVisibleWindow) else { return }
        guard !hasRunningDependentApplication(hostBundleIdentifier: app.bundleIdentifier,
                                              excluding: pid) else { return }

        // Zero windows can be transient (leaving full screen destroys the
        // window a moment before the windowed one returns): confirm once more.
        if confirm {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.checkWindows(pid: pid, observer: observer, confirm: false)
            }
            return
        }

        let stillHiddenByCloseRequest = app.isHidden && hasRecentCloseButtonRequest(pid: pid)
        let stillHasKnownMinimizedWindow = hasKnownMinimizedWindow(pid: pid, appElement: appElement)
        let stillHasUserFacingWindow = hasUserFacingWindow(pid: pid, appElement: appElement)
        guard AutoQuitSupport.shouldQuitAfterWindowCheck(hadWindows: true,
                                                         appIsTerminated: app.isTerminated,
                                                         appIsExcepted: appIsExcepted,
                                                         appIsHidden: app.isHidden,
                                                         hiddenByCloseRequest: stillHiddenByCloseRequest,
                                                         hasKnownMinimizedWindow: stillHasKnownMinimizedWindow,
                                                         hasUserFacingWindow: stillHasUserFacingWindow) else { return }
        guard !hasRunningDependentApplication(hostBundleIdentifier: app.bundleIdentifier,
                                              excluding: pid) else { return }

        hadWindows[pid] = false
        recentCloseButtonRequests[pid] = nil
        minimizedWindows[pid] = nil
        appsWithUnresolvedMinimizedWindows.remove(pid)
        app.terminate()
    }

    private func hasRunningDependentApplication(hostBundleIdentifier: String?,
                                                excluding hostPID: pid_t) -> Bool {
        let bundleURLs = NSWorkspace.shared.runningApplications.compactMap { app -> URL? in
            guard app.processIdentifier != hostPID,
                  !app.isTerminated,
                  app.activationPolicy == .regular else { return nil }
            return app.bundleURL
        }
        return AutoQuitSupport.hasDependentApplication(
            hostBundleIdentifier: hostBundleIdentifier,
            applicationBundleURLs: bundleURLs)
    }

    /// Coalesces the refresh burst that switching to an app fires into one
    /// per run loop turn, short enough that a following close still sees it.
    private func scheduleRefresh(pid: pid_t) {
        guard let observer = observers[pid] else { return }
        guard pendingRefreshes.insert(pid).inserted else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.running, let currentObserver = self.observers[pid],
                  currentObserver === observer, self.pendingRefreshes.remove(pid) != nil else { return }
            self.refreshWindows(pid: pid, observer: observer)
        }
    }

    private func refreshWindows(pid: pid_t, observer: AXObserver) {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let appElement = AXUIElement.app(pid)
        let windows = standardWindows(of: appElement)
        var watchedWindows = 0
        for window in windows {
            if watch(window: window, observer: observer, refcon: refcon) { watchedWindows += 1 }
        }
        recordMinimizedWindows(pid: pid, windows: windows)
        // The window-server scan is only needed when AX handed us nothing.
        let serverWindow = windows.isEmpty ? hasWindowServerUserWindow(pid: pid) : nil
        let foundUserWindow = !windows.isEmpty || serverWindow == true
        if foundUserWindow {
            hadWindows[pid] = true
        }
        // Every user window needs a destroy notification; retry while AX lists
        // fewer than it should, or while a just-launched app shows none yet.
        if AutoQuitSupport.needsWindowWatchRetry(registeredWindows: watchedWindows,
                                                 listedWindows: windows.count,
                                                 foundUserWindow: foundUserWindow,
                                                 hadPriorWindows: hadWindows[pid] == true) {
            scheduleWindowWatchRetry(pid: pid)
        } else {
            windowWatchRetries[pid] = nil
        }
    }

    private func scheduleWindowWatchRetry(pid: pid_t) {
        var retry = windowWatchRetries[pid]
            ?? WindowWatchRetryState(origin: .now(), attemptsScheduled: 0, pendingTimerID: nil)
        guard retry.pendingTimerID == nil,
              retry.attemptsScheduled < Self.windowWatchRetryOffsets.count else { return }
        let attempt = retry.attemptsScheduled
        let timerID = UUID()
        retry.attemptsScheduled += 1
        retry.pendingTimerID = timerID
        windowWatchRetries[pid] = retry
        DispatchQueue.main.asyncAfter(
            deadline: retry.origin + Self.windowWatchRetryOffsets[attempt]
        ) { [weak self] in
            guard let self, self.running,
                  var retry = self.windowWatchRetries[pid],
                  retry.pendingTimerID == timerID,
                  let observer = self.observers[pid] else { return }
            retry.pendingTimerID = nil
            self.windowWatchRetries[pid] = retry
            self.refreshWindows(pid: pid, observer: observer)
        }
    }

    private func rearmWindowWatchRetries() {
        // A new Space starts a new bounded round.
        for pid in Array(windowWatchRetries.keys) {
            guard let observer = observers[pid] else {
                windowWatchRetries[pid] = nil
                continue
            }
            windowWatchRetries[pid] = nil
            refreshWindows(pid: pid, observer: observer)
        }
    }

    /// Whether the window is watched for destruction, the one notification
    /// the close path depends on.
    private func watch(window: AXUIElement, observer: AXObserver, refcon: UnsafeMutableRawPointer) -> Bool {
        var watched = false
        for notification in Self.windowNotifications {
            let result = AXObserverAddNotification(observer, window, notification as CFString, refcon)
            if notification == kAXUIElementDestroyedNotification {
                watched = AutoQuitSupport.isWindowNotificationRegistered(result)
            }
        }
        return watched
    }

    private func pidForObserver(_ observer: AXObserver) -> pid_t? {
        observers.first { entry in CFEqual(entry.value, observer) }?.key
    }

    private func standardWindows(of appElement: AXUIElement) -> [AXUIElement] {
        var result: [AXUIElement] = []
        for window in appElement.axWindows {
            Self.appendIfStandard(window, to: &result)
        }
        // Main and focused windows are usually already listed; only new
        // elements pay the standard-window round trips.
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if let window = appElement.axElement(attribute) {
                Self.appendIfStandard(window, to: &result)
            }
        }
        return result
    }

    /// A real, user-facing window, not a sheet, palette or system dialog.
    private static func isStandardWindow(_ window: AXUIElement) -> Bool {
        if window.axBool("AXFullScreen") == true { return true }
        if window.axBool(kAXMinimizedAttribute) == true,
           window.axRole == kAXWindowRole {
            return true
        }

        if let subrole = window.axString(kAXSubroleAttribute) {
            return subrole == kAXStandardWindowSubrole || subrole == "AXFullScreenWindow"
        }
        return window.axRole == kAXWindowRole
    }

    private static func appendIfStandard(_ window: AXUIElement, to windows: inout [AXUIElement]) {
        guard !windows.contains(where: { CFEqual($0, window) }) else { return }
        window.axTimeout(0.35)
        guard isStandardWindow(window) else { return }
        windows.append(window)
    }

    private func hasUserFacingWindow(pid: pid_t, appElement: AXUIElement) -> Bool {
        let axWindows = standardWindows(of: appElement)
        if axWindows.contains(where: { $0.axBool(kAXMinimizedAttribute) == true }) {
            return true
        }
        if let hasWindowServerWindow = hasWindowServerUserWindow(pid: pid, countsEverythingShown: true) {
            return hasWindowServerWindow
        }
        return !axWindows.isEmpty
    }

    /// Whether the window server still knows a user window of this app. Apps
    /// that hide their window on close don't count; one on another Space or
    /// minimized does. See `AutoQuitSupport.windowListHasUserWindow`.
    private func hasWindowServerUserWindow(pid: pid_t, countsEverythingShown: Bool = false) -> Bool? {
        guard let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return nil }
        return AutoQuitSupport.windowListHasUserWindow(
            info,
            pid: pid,
            countsEverythingShown: countsEverythingShown,
            processDrawsForApp: { Self.process($0, drawsFor: pid) },
            windowIsMinimized: { SpaceWindowBridge.isMinimized($0) },
            visibleSpaces: { SpaceWindowBridge.topology()?.visibleSpaces },
            windowSpaces: { SpaceWindowBridge.resolvedSpaces(of: $0) })
    }

    /// Whether another process's window is this app's own UI drawn elsewhere
    /// (Open/Save panels, AutoFill, Quick Look). A regular app never counts.
    private static func process(_ processID: pid_t, drawsFor appPID: pid_t) -> Bool {
        guard ResponsibleProcess.owner(of: processID) == appPID else { return false }
        return NSRunningApplication(processIdentifier: processID)?.activationPolicy != .regular
    }

    // MARK: - Close-request monitor

    private func handleCloseRequestEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .keyDown {
            handleCloseRequestKeyDown(event: event)
            return Unmanaged.passUnretained(event)
        }

        // Accessibility gone: an AX hit-test would hang inside the tap.
        guard Permissions.shared.accessibility else { return Unmanaged.passUnretained(event) }

        guard type == .leftMouseDown,
              event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty,
              let candidate = WindowServerTrafficLightHitTest.candidate(
                at: event.location,
                button: .close,
                pidIsEligible: { [weak self] pid in
                    guard let self else { return false }
                    if self.observers[pid] != nil { return true }
                    if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
                        self.attachRetries[pid] = nil
                        self.attach(app)
                        return self.observers[pid] != nil
                    }
                    return false
                }
              ),
              AXIsProcessTrusted(),
              let pid = closeButtonPID(at: event.location, candidate: candidate) else {
            return Unmanaged.passUnretained(event)
        }
        if let observer = observers[pid] {
            refreshWindows(pid: pid, observer: observer)
        }
        markCloseButtonRequest(pid: pid)
        return Unmanaged.passUnretained(event)
    }

    private func handleCloseRequestKeyDown(event: CGEvent) {
        let flags = event.flags
        guard flags.contains(.maskCommand), !flags.contains(.maskControl) else { return }
        // Match the typed character (key codes are positional), falling back
        // to the QWERTY key code.
        let isCloseShortcut: Bool
        if let character = Self.typedCharacter(of: event) {
            isCloseShortcut = character == "w"
        } else {
            isCloseShortcut = AutoQuitSupport.isCommandW(
                keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                command: true, control: false)
        }
        guard isCloseShortcut,
              let app = NSWorkspace.shared.frontmostApplication,
              app.activationPolicy == .regular else { return }
        let pid = app.processIdentifier
        if observers[pid] == nil {
            attachRetries[pid] = nil
            attach(app)
        }
        guard let observer = observers[pid] else { return }
        // Cmd+W may close only a tab: re-check windows, but never unlock the
        // hidden-app quit path.
        refreshWindows(pid: pid, observer: observer)
        scheduleWindowChecks(pid: pid)
    }

    private static func typedCharacter(of event: CGEvent) -> String? {
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: characters.count,
                                       actualStringLength: &length,
                                       unicodeString: &characters)
        guard length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length).lowercased()
    }

    private func markCloseButtonRequest(pid: pid_t) {
        recentCloseButtonRequests[pid] = .now
        // A click on a real window's close button proves the app had a window.
        hadWindows[pid] = true
        scheduleWindowChecks(pid: pid)
    }

    func recordProgrammaticCloseRequest(pid: pid_t) {
        guard running, observers[pid] != nil else { return }
        markCloseButtonRequest(pid: pid)
    }

    private func hasRecentCloseButtonRequest(pid: pid_t) -> Bool {
        guard let request = recentCloseButtonRequests[pid] else { return false }
        if request.duration(to: .now) <= closeRequestGrace {
            return true
        }
        recentCloseButtonRequests[pid] = nil
        return false
    }

    private func markMinimizedWindow(pid: pid_t, element: AXUIElement) {
        if let id = AXWindowResolver.windowID(for: element) {
            minimizedWindows[pid, default: []].insert(id)
        } else {
            appsWithUnresolvedMinimizedWindows.insert(pid)
        }
    }

    private func clearMinimizedWindow(pid: pid_t, element: AXUIElement) {
        if let id = AXWindowResolver.windowID(for: element) {
            minimizedWindows[pid]?.remove(id)
            if minimizedWindows[pid]?.isEmpty == true {
                minimizedWindows[pid] = nil
            }
        } else {
            appsWithUnresolvedMinimizedWindows.remove(pid)
        }
    }

    private func recordMinimizedWindows(pid: pid_t, windows: [AXUIElement]) {
        let ids = windows.compactMap { window -> CGWindowID? in
            guard window.axBool(kAXMinimizedAttribute) == true else { return nil }
            return AXWindowResolver.windowID(for: window)
        }
        guard !ids.isEmpty else { return }
        minimizedWindows[pid, default: []].formUnion(ids)
    }

    private func hasKnownMinimizedWindow(pid: pid_t, appElement: AXUIElement) -> Bool {
        let windows = standardWindows(of: appElement)
        recordMinimizedWindows(pid: pid, windows: windows)
        return minimizedWindows[pid]?.isEmpty == false || appsWithUnresolvedMinimizedWindows.contains(pid)
    }

    private func closeButtonPID(at point: CGPoint, candidate: TrafficLightCandidate) -> pid_t? {
        guard candidate.pid != getpid(), observers[candidate.pid] != nil else { return nil }
        let element = AXUIElement.under(point)
        element?.axTimeout(0.15)
        // Without AX confirmation only the click's place decides, and that area
        // also covers the minimize button (issue #3249).
        func unconfirmedClose() -> pid_t? {
            guard WindowServerSupport.contains(point, inCloseButtonOf: candidate.frame) else { return nil }
            if let element, !element.axIsApplication,
               AutoQuitSupport.isWindowButtonOtherThanClose(subrole: element.axString(kAXSubroleAttribute)) {
                return nil
            }
            return candidate.pid
        }
        guard let element, let window = element.axEnclosingWindow else { return unconfirmedClose() }

        guard let pid = window.axPID, pid != 0 else { return unconfirmedClose() }
        guard pid == candidate.pid else { return nil }

        guard Self.isStandardWindow(window),
              let closeButton = window.axElement(kAXCloseButtonAttribute),
              closeButton.axBool(kAXEnabledAttribute) != false,
              let buttonFrame = closeButton.axFrame
        else { return unconfirmedClose() }

        return buttonFrame.insetBy(dx: -4, dy: -4).contains(point) ? pid : nil
    }


    // MARK: - Exceptions

    func reloadExceptions() {
        let raw = UserDefaults.standard.stringArray(forKey: DefaultsKey.autoQuitExceptions) ?? []
        let sanitized = Defaults.sanitizedAutoQuitExceptions(raw)
        if raw != sanitized {
            UserDefaults.standard.set(sanitized, forKey: DefaultsKey.autoQuitExceptions)
        }
        exceptions = sanitized
    }

    func addException(_ bundleID: String) {
        let bundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty, !exceptions.contains(bundleID) else { return }
        var list = Defaults.sanitizedAutoQuitExceptions(exceptions)
        list.append(bundleID)
        UserDefaults.standard.set(list, forKey: DefaultsKey.autoQuitExceptions)
        reloadExceptions()
    }

    func removeException(_ bundleID: String) {
        guard !isMandatoryException(bundleID) else { return }
        let list = Defaults.sanitizedAutoQuitExceptions(exceptions.filter { $0 != bundleID })
        UserDefaults.standard.set(list, forKey: DefaultsKey.autoQuitExceptions)
        reloadExceptions()
    }

    func isMandatoryException(_ bundleID: String) -> Bool {
        Defaults.mandatoryAutoQuitExceptionBundleIDs.contains(bundleID)
    }

    // MARK: - Explicit menu bar app choices

    private func reloadDockApps() {
        let raw = UserDefaults.standard.stringArray(forKey: DefaultsKey.autoQuitDockApps) ?? []
        let sanitized = Defaults.sanitizedAutoQuitDockApps(raw)
        if raw != sanitized {
            UserDefaults.standard.set(sanitized, forKey: DefaultsKey.autoQuitDockApps)
        }
        dockApps = sanitized
    }

    func addDockApp(_ bundleID: String) {
        let list = Defaults.sanitizedAutoQuitDockApps(dockApps + [bundleID])
        guard list != dockApps else { return }
        UserDefaults.standard.set(list, forKey: DefaultsKey.autoQuitDockApps)
        reloadDockApps()
    }

    func removeDockApp(_ bundleID: String) {
        let list = Defaults.sanitizedAutoQuitDockApps(dockApps.filter { $0 != bundleID })
        UserDefaults.standard.set(list, forKey: DefaultsKey.autoQuitDockApps)
        reloadDockApps()
    }
}

/// C trampoline for AXObserver; the service is recovered from the refcon.
private func autoQuitAXCallback(_ observer: AXObserver,
                                _ element: AXUIElement,
                                _ notification: CFString,
                                _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let service = Unmanaged<AutoQuitService>.fromOpaque(refcon).takeUnretainedValue()
    service.handleAX(observer: observer, element: element, notification: notification as String)
}
