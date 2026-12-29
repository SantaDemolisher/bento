// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices

/// Brings a switcher selection to the front: unminimizes if needed, makes the
/// exact window the app's focused/main Accessibility window and activates the
/// owning app.
enum WindowActivator {
    /// The window an activation brings forward. A helper process may own it.
    struct Target: Equatable {
        let windowID: CGWindowID
        let appPID: pid_t
        let ownerPID: pid_t
    }

    /// Where the user was when the switch began.
    struct Source {
        var pid: pid_t
        var windowID: CGWindowID?
        var windowOwnerPID: pid_t?
        var wasFullscreen = false
    }

    private static let fullscreenRetryDelays: [TimeInterval] = [0.18, 0.38, 0.68]
    private static let generationLock = NSLock()
    private static var generation: UInt64 = 0
    private static var generationsByPID: [pid_t: UInt64] = [:]
    private static var minimizeRestore: SwitcherMinimizeRestore?

    /// `handoffSourcePID` is the app a caller without a session leaves; only
    /// the delayed focus guards treat it as the source.
    static func activate(_ item: SwitcherItem, retry: Bool = true, source: Source? = nil,
                         handoffSourcePID: pid_t? = nil,
                         windowServerSnapshot: SwitcherWindowServerSnapshot? = nil) {
        let generation = supersedePendingActivations(for: item.pid)
        let desktop = DesktopPort.current
        guard item.pid != ownPID else { return activateOwnWindow(item) }
        guard let app = desktop.app(item.pid) else { return }
        let retrySourcePID = source?.pid ?? handoffSourcePID.flatMap { [item.pid, ownPID].contains($0) ? nil : $0 }
        // Unhiding an app that is not hidden still brings every one of its
        // windows forward (measured on macOS 27.2), so a window selection
        // raised its siblings before fronting the window (issue #1503).
        if app.isHidden { desktop.request(item.pid, .unhide) }
        guard let windowID = item.windowID else {
            let retries = retry && source?.wasFullscreen == true
                ? AppActivationRetry(pid: item.pid, sourcePID: retrySourcePID, generation: generation) : nil
            desktop.request(item.pid, .activate(allWindows: true))
            desktop.request(item.pid, .reopen)
            retries?.start(delays: fullscreenRetryDelays)
            return
        }

        let target = Target(windowID: windowID, appPID: item.pid, ownerPID: item.windowOwnerPID)
        // One Accessibility element for the steps of this activation: an app
        // answers its window list once per copy.
        lazy var element = axApp(target.ownerPID).flatMap { AXWindowResolver.element(for: windowID, in: $0) }
        let isMinimized = SpaceWindowBridge.minimizedState(of: windowID) ?? element?.axBool(kAXMinimizedAttribute)
        // The list's own answer is a hint, not evidence.
        let startedMinimized = isMinimized ?? item.isMinimized
        // A window parked on a Space that is not visible cannot be reached by
        // the Accessibility passes below; the hop travels there first and then
        // runs the same focus pass on arrival (issue #339).
        if !startedMinimized, SpaceHop.beginIfNeeded(target, sourcePID: source?.pid) { return }
        // The baseline has to be read before the window comes forward.
        let crossesFullscreen = source?.wasFullscreen == true || item.isFullscreen
        var knownWindowIDs: Set<CGWindowID> = []
        if retry || crossesFullscreen {
            let remembered = startedMinimized || crossesFullscreen ? nil : windowServerSnapshot.flatMap { snapshot in
                SpaceWindowBridge.allWindowIDs().flatMap {
                    snapshot.activationWindowIDs(for: target, currentWindowIDs: $0)
                }
            }
            knownWindowIDs = remembered ?? windowIDs(ownerPID: target.ownerPID)
        }
        if let source, source.pid != item.pid, let app = axApp(target.ownerPID), let window = element {
            minimizeRestore = SwitcherMinimizeRestore(target: target, source: source, generation: generation,
                                                      app: app, window: window)
        }
        // Preparing a minimized window here would deminiaturize it while its
        // app is still in the background.
        if !startedMinimized {
            prepareWindow(target, element: element) { isCurrentActivation(generation) }
        }
        let activation = WindowActivation(
            target: target, source: source, generation: generation,
            retry: WindowFocusRetry(target, sourcePID: retrySourcePID, startedMinimized: startedMinimized,
                                    wasRestored: isMinimized == false, knownWindowIDs: knownWindowIDs,
                                    stopsWhenFocused: !crossesFullscreen))
        activation.bringForward()
        if crossesFullscreen {
            activation.scheduleRetries(retry ? fullscreenRetryDelays : [fullscreenRetryDelays[0]])
        } else {
            activation.stageSource()
            if retry { activation.scheduleRetries([WindowFocusHistory.switchConfirmationInterval]) }
        }
    }

    static func activate(pid: pid_t, windowID: CGWindowID?, appName: String, retry: Bool = true,
                         handoffSourcePID: pid_t? = nil) {
        let item: SwitcherItem = windowID.map {
            .window(id: $0, title: appName, appName: appName, pid: pid, isOnScreen: true, frame: .zero)
        } ?? .appOnly(appName: appName, pid: pid)
        activate(item, retry: retry, handoffSourcePID: handoffSourcePID)
    }

    private static func activateOwnWindow(_ item: SwitcherItem) {
        guard let window = item.windowID.flatMap(ownWindow) else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// Fronts the selected window, but retains cooperative activation when the
    /// private request or the Accessibility raise cannot be delivered.
    static func bringForward(_ target: Target, while isCurrent: @escaping () -> Bool) {
        let desktop = DesktopPort.current
        let activateApp = { desktop.request(target.appPID, .activate(allWindows: false)) }
        guard isCurrent() else { return }
        if target.ownerPID != target.appPID {
            activateApp()
            guard isCurrent() else { return }
        }
        let fronted = SpaceWindowBridge.frontWindow(target.windowID, ownerPID: target.ownerPID)
        guard isCurrent() else { return }
        if !fronted { activateApp() }
        desktop.run(.writes) {
            guard isCurrent(), !focusWindow(target, while: isCurrent), fronted, isCurrent()
            else { return }
            desktop.run(.main) {
                if isCurrent(), isFrontmost(target) { activateApp() }
            }
        }
    }

    private static func isFrontmost(_ target: Target) -> Bool {
        let desktop = DesktopPort.current
        guard let frontmost = desktop.frontmostPID() else { return false }
        if frontmost == target.appPID || frontmost == target.ownerPID { return true }
        guard let bundleIdentifier = desktop.app(target.appPID)?.bundleIdentifier else { return false }
        return desktop.app(frontmost)?.bundleIdentifier == bundleIdentifier
    }

    /// Focus pass run by SpaceHop once the target window's Space became
    /// visible and Accessibility can finally describe the window.
    static func focusAfterSpaceHop(_ target: Target, retry: WindowFocusRetry,
                                   writeGuard: SwitcherActivationWriteGuard) {
        let generation = activationGeneration(for: target.appPID)
        let isCurrent = { isCurrentActivation(generation) && writeGuard.isActive }
        guard isCurrent() else { return }
        var reading = retry.read()
        let frontmost = DesktopPort.current.frontmostPID()
        if retry.needsFocusedWindow(reading, frontmost: frontmost) {
            reading.focusedWindowID = focusedWindowID(for: target.ownerPID)
        }
        guard retry.shouldContinue(reading, frontmost: frontmost) else { return writeGuard.invalidate() }
        prepareWindow(target, while: isCurrent)
        bringForward(target, while: isCurrent)
    }

    // MARK: - Superseding

    @discardableResult
    static func supersedePendingActivations(for pid: pid_t) -> UInt64 {
        let next = generationLock.withLock {
            generation &+= 1
            generationsByPID[pid] = generation
            return generation
        }
        endMinimizeRestore()
        SpaceHop.cancelPending()
        return next
    }

    static func activationGeneration(for pid: pid_t) -> UInt64 {
        generationLock.withLock { generationsByPID[pid] ?? 0 }
    }

    static func currentActivationGeneration() -> UInt64 { generationLock.withLock { generation } }

    static func isCurrentActivation(_ generation: UInt64) -> Bool { currentActivationGeneration() == generation }

    static func endMinimizeRestore() {
        minimizeRestore?.invalidate()
        minimizeRestore = nil
    }

    static var ownPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    /// Every window the owner has right now, whatever its layer, so an existing
    /// dialog or auxiliary surface never appears new.
    static func windowIDs(ownerPID: pid_t) -> Set<CGWindowID> {
        Set(DesktopPort.current.windows(.optionAll).filter { $0.ownerPID == ownerPID }.compactMap(\.id))
    }

    // MARK: - Focusing through Accessibility

    enum FocusStep { case mainWindow, focusedWindow, main, focused, raise }

    /// Applies the steps in order. Nil when `isCurrent` ended the pass, else
    /// what each step answered.
    @discardableResult
    static func apply(_ steps: [FocusStep], to window: AXUIElement, in app: AXUIElement,
                      while isCurrent: () -> Bool = { true }) -> [Bool]? {
        var answers: [Bool] = []
        for step in steps {
            guard isCurrent() else { return nil }
            switch step {
            case .mainWindow: answers.append(app.axSet(kAXMainWindowAttribute, window))
            case .focusedWindow: answers.append(app.axSet(kAXFocusedWindowAttribute, window))
            case .main: answers.append(window.axSet(kAXMainAttribute, kCFBooleanTrue))
            case .focused: answers.append(window.axSet(kAXFocusedAttribute, kCFBooleanTrue))
            case .raise: answers.append(window.axPerform(kAXRaiseAction))
            }
        }
        return isCurrent() ? answers : nil
    }

    /// A preparation is an explicit window action, so the resolver may look
    /// past the published list for a window the app does not describe there.
    static func prepareWindow(_ target: Target, element: AXUIElement? = nil, while isCurrent: () -> Bool) {
        guard isCurrent(), let app = axApp(target.ownerPID),
              let window = element ?? axWindow(target.windowID, pid: target.ownerPID), isCurrent() else { return }
        let isMinimized = window.axBool(kAXMinimizedAttribute) == true
        guard isCurrent() else { return }
        if isMinimized { window.axSet(kAXMinimizedAttribute, kCFBooleanFalse) }
        apply([.mainWindow, .focusedWindow, .main, .focused, .raise], to: window, in: app, while: isCurrent)
    }

    /// Focuses and raises one window, rechecking `isCurrent` after each request
    /// that can block. A minimized window first finishes its Dock animation.
    static func focusWindow(_ target: Target, while isCurrent: () -> Bool) -> Bool {
        guard isCurrent(), let app = axApp(target.ownerPID),
              let window = axWindow(target.windowID, pid: target.ownerPID), isCurrent() else { return false }
        let isMinimized = window.axBool(kAXMinimizedAttribute) == true
        guard isCurrent() else { return false }
        if isMinimized, restore(window, pid: target.ownerPID, while: isCurrent), isCurrent(),
           isVisiblyFocused(target, window: window) { return isCurrent() }
        let steps: [FocusStep] = [.mainWindow, .focusedWindow, .raise, .main, .focused]
        return apply(steps, to: window, in: app, while: isCurrent)?[2] == true
    }

    /// AXMinimized changes at the start of the Dock animation, so this waits
    /// for the app's notice that the window is back.
    private static func restore(_ window: AXUIElement, pid: pid_t, while isCurrent: () -> Bool) -> Bool {
        guard isCurrent() else { return false }
        let port = AccessibilityPort.current
        var isBack = false
        return withUnsafeMutablePointer(to: &isBack) { isBack in
            let observer = port.makeObserver(pid) { _, _, _, isBack in
                isBack?.assumingMemoryBound(to: Bool.self).pointee = true
            }.observer.flatMap { observer in
                port.observe(observer, window, kAXWindowDeminiaturizedNotification, isBack) == .success ? observer : nil
            }
            // Without an observer the window is still restored, only not waited for.
            if let observer {
                CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
            }
            defer {
                if let observer {
                    CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
                    port.stopObserving(observer, window, kAXWindowDeminiaturizedNotification)
                }
            }
            guard isCurrent(), window.axSet(kAXMinimizedAttribute, kCFBooleanFalse), observer != nil
            else { return false }
            let deadline = port.uptime() + 0.5
            while !isBack.pointee, isCurrent(), port.uptime() < deadline {
                CFRunLoopRunInMode(.defaultMode, 0.01, true)
            }
            return isBack.pointee
        }
    }

    /// Puts the source window right behind the target, so minimizing the target
    /// uncovers it. True only when Accessibility confirmed every step.
    static func stageSource(_ source: Source, behind target: Target, while isCurrent: () -> Bool) -> Bool {
        guard isCurrent(), let sourceWindowID = source.windowID, ![target.appPID, ownPID].contains(source.pid),
              !SpaceWindowBridge.isParkedOnHiddenSpace(sourceWindowID),
              !SpaceWindowBridge.isParkedOnHiddenSpace(target.windowID),
              let sourceApp = axApp(source.windowOwnerPID ?? source.pid), let targetApp = axApp(target.ownerPID),
              let sourceWindow = AXWindowResolver.element(for: sourceWindowID, in: sourceApp), isCurrent(),
              let targetWindow = AXWindowResolver.element(for: target.windowID, in: targetApp), isCurrent()
        else { return false }
        let sourceIsMinimized = sourceWindow.axBool(kAXMinimizedAttribute)
        // A minimized source window cannot sit behind the target yet.
        guard isCurrent(), sourceIsMinimized != true else { return false }
        // Do not pull the source back over an already-active target.
        let frontmost = DesktopPort.current.frontmostPID()
        let targetIsFrontmost = frontmost == target.appPID || frontmost == target.ownerPID
        if targetIsFrontmost, isVisiblyFocused(target, window: targetWindow), isCurrent() {
            return sourceIsMinimized != nil
        }
        let sourceIsReady = targetIsFrontmost || sourceWindow.axPerform(kAXRaiseAction)
        let answers = apply([.raise, .mainWindow, .focusedWindow, .main, .focused], to: targetWindow, in: targetApp,
                            while: isCurrent)
        return sourceIsMinimized != nil && sourceIsReady && answers?.allSatisfy { $0 } == true
    }

    private static func isVisiblyFocused(_ target: Target, window: AXUIElement) -> Bool {
        DesktopPort.current.frontmostPID() == target.ownerPID && window.axBool(kAXMinimizedAttribute) == false
            && focusedWindowID(for: target.ownerPID) == target.windowID
            && WindowServerWindow.onScreen().first { $0.layer == 0 }?.id == target.windowID
    }

    /// Ask the exact hidden-Space window to travel before application activation
    /// or synthetic input can select a sibling.
    static func raiseWindowOnHiddenSpace(_ target: Target) -> Bool {
        guard target.ownerPID > 0, target.ownerPID != ownPID, let app = axApp(target.ownerPID),
              let window = axWindow(target.windowID, pid: target.ownerPID) else { return false }
        return apply([.mainWindow, .focusedWindow, .main, .focused, .raise], to: window, in: app)?.last == true
    }

    // MARK: - One window

    /// The app's element, or nil without the Accessibility permission.
    private static func axApp(_ pid: pid_t) -> AXUIElement? {
        guard AccessibilityPort.current.isGranted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        app.axTimeout(0.35)
        return app
    }

    static func axWindow(_ windowID: CGWindowID, pid: pid_t) -> AXUIElement? {
        axApp(pid).flatMap { AXWindowResolver.element(for: windowID, in: $0, pid: pid) }
    }

    static func ownWindow(_ windowID: CGWindowID) -> NSWindow? {
        NSApp.windows.first { $0.windowNumber == Int(windowID) }
    }

    static func focusedWindowID(for pid: pid_t) -> CGWindowID? {
        axApp(pid)?.axElement(kAXFocusedWindowAttribute).flatMap(AXWindowResolver.windowID)
    }

    /// Nil for a window that could not be resolved or queried.
    static func windowMinimizedState(windowID: CGWindowID, pid: pid_t) -> Bool? {
        axApp(pid).flatMap { AXWindowResolver.element(for: windowID, in: $0) }?.axBool(kAXMinimizedAttribute)
    }

    @discardableResult
    static func setWindowMinimized(_ minimized: Bool, windowID: CGWindowID, pid: pid_t) -> Bool {
        if pid == ownPID {
            guard let window = ownWindow(windowID) else { return false }
            if minimized { window.miniaturize(nil) } else { window.deminiaturize(nil) }
            return true
        }
        guard let window = axWindow(windowID, pid: pid) else { return false }
        if window.axBool(kAXMinimizedAttribute) == minimized { return true }
        let accepted = window.axSet(kAXMinimizedAttribute, minimized as CFBoolean)
        if !minimized || accepted && window.axBool(kAXMinimizedAttribute) == true { return accepted }
        guard let button = window.axElement(kAXMinimizeButtonAttribute), button.axBool(kAXEnabledAttribute) != false
        else { return accepted }
        return button.axPerform(kAXPressAction) || accepted
    }

    /// Puts a window where a drag dropped it.
    @discardableResult
    static func place(_ item: SwitcherItem, origin: CGPoint, pointer: CGPoint) -> Bool {
        let pid = item.windowOwnerPID
        guard AccessibilityPort.current.isGranted(), let windowID = item.windowID, pid != ownPID else { return false }
        if item.isAppHidden { DesktopPort.current.request(item.pid, .unhide) }
        let placed = axWindow(windowID, pid: pid)?.axSet(kAXPositionAttribute, axValue(origin)) == true
        SpaceWindowBridge.moveToVisibleSpace(windowID, near: pointer)
        setWindowMinimized(false, windowID: windowID, pid: pid)
        return placed
    }

    /// Hands the keyboard to a window a drag just placed.
    static func focusPlacedWindow(_ item: SwitcherItem) {
        guard let windowID = item.windowID, item.windowOwnerPID != ownPID else { return }
        SpaceWindowBridge.frontWindow(windowID, ownerPID: item.windowOwnerPID)
    }

    /// Undo only a verified work-area constraint from the preview's Dock hold.
    static func restoreFrameAfterDockHold(_ item: SwitcherItem, original: CGRect, heldVisibleFrame: CGRect) {
        guard let window = item.windowID.flatMap({ axWindow($0, pid: item.windowOwnerPID) }),
              window.axBool("AXFullScreen") == false, window.axBool(kAXMinimizedAttribute) == false,
              let position = window.axValue(kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = window.axValue(kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size),
              DockPreviewFrameSupport.wasConstrained(frame, original: original, visibleFrame: heldVisibleFrame)
        else { return }
        let suspension = EnhancedUserInterfaceSuspension.suspend(forAppOf: window)
        defer { suspension?.resume() }
        window.axSet(kAXPositionAttribute, axValue(original.origin))
        window.axSet(kAXSizeAttribute, axValue(original.size))
        window.axSet(kAXPositionAttribute, axValue(original.origin))
    }

    private static func axValue(_ point: CGPoint) -> AXValue {
        var point = point
        return AXValueCreate(.cgPoint, &point)!
    }

    private static func axValue(_ size: CGSize) -> AXValue {
        var size = size
        return AXValueCreate(.cgSize, &size)!
    }
}
