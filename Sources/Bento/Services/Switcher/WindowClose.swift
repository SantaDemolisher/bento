// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices

/// Closes one window through its close button. A window that is hidden, in
/// fullscreen or on another desktop is first brought within reach, and its
/// result is watched, because a save dialog can keep it open.
final class WindowClose {
    private static let pollInterval: TimeInterval = 0.1
    private static let timeout: TimeInterval = 4
    fileprivate static let resultGrace: TimeInterval = 0.7
    fileprivate(set) static var pending: WindowClose?
    fileprivate static var requests: UInt64 = 0

    /// How a window whose close button cannot be pressed yet becomes reachable.
    fileprivate struct Obstacles: OptionSet {
        let rawValue: Int
        static let hiddenApp = Obstacles(rawValue: 1)
        static let hiddenSpace = Obstacles(rawValue: 2)
        static let fullscreen = Obstacles(rawValue: 4)
    }

    private let item: SwitcherItem
    private let windowID: CGWindowID
    private let clears: Obstacles
    private let observesResult: Bool
    private let completion: (Bool) -> Void
    private let foreground: (pid: pid_t, windowID: CGWindowID?)?
    private let deadline = AccessibilityPort.current.uptime() + timeout
    /// Set once the close button was pressed.
    fileprivate var resultDeadline: TimeInterval?
    private var windowIsGone = false
    private var generation: UInt64
    private var revealGeneration: UInt64 = 0
    private var focusMovedOn = false
    private var expectsActivation: Bool
    private var appWasReactivated = false
    private var stopObserving: (() -> Void)?
    private var isFinished = false

    /// True means the close request was delivered or its response timed out;
    /// the window may remain open for a save dialog. Callers verify removal.
    fileprivate static func pressCloseButton(of item: SwitcherItem, windowID: CGWindowID) -> Bool {
        if item.pid == WindowActivator.ownPID {
            guard let window = WindowActivator.ownWindow(windowID) else { return false }
            window.close()
            return true
        }
        guard let button = WindowActivator.axWindow(windowID, pid: item.windowOwnerPID)?
            .axElement(kAXCloseButtonAttribute) else { return false }
        // AX timeouts belong to each object, not its children.
        button.axTimeout(0.35)
        guard button.axBool(kAXEnabledAttribute) != false else { return false }
        AutoQuitService.shared.recordProgrammaticCloseRequest(pid: item.pid)
        // A save dialog may keep an action callback inside a modal loop until
        // it times out.
        return [.success, .cannotComplete].contains(AccessibilityPort.current.perform(button, kAXPressAction))
    }

    /// A fullscreen window keeps its close button disabled (measured on macOS
    /// 26.6). True when it was asked to leave fullscreen, so a close can follow.
    fileprivate static func leaveFullscreen(windowID: CGWindowID, pid: pid_t) -> Bool {
        guard let window = WindowActivator.axWindow(windowID, pid: pid), window.axBool("AXFullScreen") == true
        else { return false }
        return window.axSet("AXFullScreen", kCFBooleanFalse)
    }

    fileprivate init(_ item: SwitcherItem, windowID: CGWindowID, clears: Obstacles, observesResult: Bool,
                 generation: UInt64, foreground: (pid: pid_t, windowID: CGWindowID?)?,
                 completion: @escaping (Bool) -> Void) {
        self.item = item
        self.windowID = windowID
        self.clears = clears
        self.observesResult = observesResult
        self.generation = generation
        self.foreground = foreground
        self.completion = completion
        expectsActivation = clears.contains(.hiddenSpace)
    }

    fileprivate func start() {
        stopObserving = DesktopPort.current.observeActivations { [weak self] in self?.appActivated($0) }
        if clears.contains(.hiddenSpace) {
            WindowActivator.activate(item, retry: false)
            generation = WindowActivator.currentActivationGeneration()
        } else if clears.contains(.hiddenApp) {
            DesktopPort.current.request(item.pid, .unhide)
        }
        revealGeneration = WindowActivator.activationGeneration(for: item.pid)
        poll()
    }

    private func appActivated(_ pid: pid_t) {
        if ![foreground?.pid, item.pid, WindowActivator.ownPID].contains(pid) { focusMovedOn = true }
        guard pid == item.pid else { return }
        if expectsActivation { expectsActivation = false } else { appWasReactivated = true }
    }

    /// False when the completion already started another close.
    @discardableResult
    fileprivate func end(success: Bool) -> Bool {
        guard Self.pending === self else { return false }
        let request = Self.requests
        Self.pending = nil
        if clears.contains(.hiddenSpace) { SpaceHop.cancelPending() }
        isFinished = true
        stopObserving?()
        // The app is hidden again only when nothing suggests the user wants it.
        let desktop = DesktopPort.current
        if clears.contains(.hiddenApp), resultDeadline == nil || windowIsGone, !appWasReactivated,
           revealGeneration == WindowActivator.activationGeneration(for: item.pid), desktop.app(item.pid) != nil,
           clears.contains(.hiddenSpace) || desktop.frontmostPID() != item.pid {
            desktop.request(item.pid, .hide)
        }
        completion(success)
        return Self.pending == nil && Self.requests == request
    }

    private func poll() {
        DesktopPort.current.after(Self.pollInterval) { [weak self] in
            guard let self, !isFinished else { return }
            let now = AccessibilityPort.current.uptime()
            if let resultDeadline {
                checkResult(isLast: now >= resultDeadline)
            } else if now >= deadline {
                end(success: false)
            // A window leaving fullscreen closes wherever it lands, once its
            // close button is enabled again.
            } else if clears.contains(.fullscreen) || !SpaceWindowBridge.isParkedOnHiddenSpace(windowID),
                      Self.pressCloseButton(of: item, windowID: windowID) {
                resultDeadline = now + Self.resultGrace
                if observesResult { poll() } else { end(success: true) }
            } else {
                poll()
            }
        }
    }

    private func checkResult(isLast: Bool) {
        if windowExists() == false {
            windowIsGone = true
            end(success: true)
        } else if !isLast {
            poll()
        } else {
            let canReveal = canRevealRemainingWindow()
            // End first: cancelling the old hop must not cancel the new hop,
            // and completion may supersede this request.
            if end(success: true), canReveal, canRevealRemainingWindow() {
                WindowActivator.activate(item, retry: false)
            }
        }
    }

    /// Nil when the window server gives no list.
    private func windowExists() -> Bool? {
        DesktopPort.current.windowList(.optionIncludingWindow, windowID)?.map(WindowServerWindow.init)
            .contains { $0.id == windowID && $0.ownerPID == item.windowOwnerPID }
    }

    private func canRevealRemainingWindow() -> Bool {
        guard !focusMovedOn, !appWasReactivated, WindowActivator.isCurrentActivation(generation),
              let foreground, let windowID = foreground.windowID,
              DesktopPort.current.frontmostPID() == foreground.pid else { return false }
        // Native selection of another window in the same app does not change
        // our activation generation or send an app activation notification.
        return WindowActivator.focusedWindowID(for: foreground.pid) == windowID
    }
}

extension WindowActivator {
    /// Pressing the button right away keeps the regular close immediate.
    static func closeWindowIncludingHiddenState(_ item: SwitcherItem, completion: @escaping (Bool) -> Void) {
        WindowClose.requests &+= 1
        let request = WindowClose.requests
        WindowClose.pending?.end(success: false)
        // Cancellation calls completion, which can start a newer request.
        guard WindowClose.requests == request, WindowClose.pending == nil, let windowID = item.windowID
        else { return completion(false) }
        let desktop = DesktopPort.current
        var reveals: WindowClose.Obstacles = []
        if item.isAppHidden || desktop.app(item.pid)?.isHidden == true { reveals.insert(.hiddenApp) }
        if SpaceWindowBridge.isParkedOnHiddenSpace(windowID) { reveals.insert(.hiddenSpace) }
        let generation = currentActivationGeneration()
        let foreground = desktop.frontmostPID().map {
            (pid: $0, windowID: reveals.isEmpty ? nil : focusedWindowID(for: $0))
        }
        func wait(clearing obstacles: WindowClose.Obstacles, alreadyPressed: Bool = false) {
            let close = WindowClose(item, windowID: windowID, clears: obstacles, observesResult: !reveals.isEmpty,
                                    generation: generation, foreground: foreground, completion: completion)
            if alreadyPressed { close.resultDeadline = AccessibilityPort.current.uptime() + WindowClose.resultGrace }
            WindowClose.pending = close
            close.start()
        }
        if WindowClose.pressCloseButton(of: item, windowID: windowID) {
            if reveals.isEmpty { completion(true) } else { wait(clearing: [], alreadyPressed: true) }
        } else if WindowClose.leaveFullscreen(windowID: windowID, pid: item.windowOwnerPID) {
            wait(clearing: .fullscreen)
        } else if reveals.isEmpty {
            completion(false)
        } else {
            wait(clearing: reveals)
        }
    }
}
