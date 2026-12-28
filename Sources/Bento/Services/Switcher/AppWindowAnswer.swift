// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import ApplicationServices
import CoreGraphics
import Foundation

/// What one app's Accessibility said about its windows. The window server can
/// keep stale, titled surfaces around after some apps close tabs or windows,
/// so a walk needs this second witness.
struct AppWindowAnswer {
    struct Window {
        let id: CGWindowID
        let element: AXUIElement
        let title: String
        let frame: CGRect?
        let isMinimized: Bool
        let isFullscreen: Bool
        /// Desktop scope needs native fullscreen state, not the frame heuristic.
        let isNativeFullscreen: Bool
    }

    /// The user-facing windows, in the app's order.
    private(set) var windows: [Window] = []
    private(set) var byID: [CGWindowID: Window] = [:]
    private(set) var focusedWindowID: CGWindowID?
    /// Nonstandard windows whose AX role, subrole and WindowServer ID
    /// were available when they were classified as ineligible.
    private(set) var rejectedWindowIDs: Set<CGWindowID> = []
    /// Windows the app listed but never described because their reads
    /// timed out. The app's answer cannot vouch for these either way.
    private(set) var unansweredIDs: Set<CGWindowID> = []
    /// Set when a timed-out window has no window server id, so every
    /// surface of the app counts as timed out.
    private(set) var everyWindowUnanswered = false

    func isUnanswered(_ id: CGWindowID) -> Bool { everyWindowUnanswered || unansweredIDs.contains(id) }

    /// Whether the app has no window to switch to, so it can get an app-only entry.
    var showsNoWindow: Bool {
        windows.isEmpty && !everyWindowUnanswered
            && unansweredIDs.allSatisfy(SpaceWindowBridge.isExcludedFromWindowCycle)
    }

    // MARK: - Reading every app

    /// Aggregate worker cap across every concurrent Dock, preview, Command Bar,
    /// and Switcher Accessibility batch.
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInteractive
        queue.maxConcurrentOperationCount = 24
        return queue
    }()

    /// Asks every app at once: a remote app can consume its whole messaging
    /// timeout. Apps still silent after five seconds are left out.
    static func readAll(_ apps: [WindowEnumerator.AppSnapshot], normalLevelWindowIDs: Set<CGWindowID>,
                        snapshot: WindowEnumerator.Snapshot,
                        isCancelled: @escaping () -> Bool) -> [pid_t: AppWindowAnswer] {
        let lock = NSLock()
        var answers: [pid_t: AppWindowAnswer] = [:]
        var isOver = false
        let group = DispatchGroup()
        for app in apps {
            group.enter()
            queue.addOperation {
                defer { group.leave() }
                guard let answer = AppWindowAnswer(
                    app, normalLevelWindowIDs: normalLevelWindowIDs, snapshot: snapshot,
                    isCancelled: { lock.withLock { isOver } || isCancelled() }) else { return }
                lock.withLock { answers[app.pid] = answer }
            }
        }
        _ = group.wait(for: 5, isCancelled: isCancelled)
        return lock.withLock {
            isOver = true
            return answers
        }
    }

    // MARK: - Reading one app

    private enum Reading {
        case userFacing, notUserFacing, unanswered
    }

    /// Nil when the app did not answer, or cannot describe its windows at all.
    init?(_ app: WindowEnumerator.AppSnapshot, normalLevelWindowIDs: Set<CGWindowID>,
          snapshot: WindowEnumerator.Snapshot, isCancelled: () -> Bool) {
        guard !isCancelled() else { return nil }
        let application = AXUIElementCreateApplication(app.pid)
        // An app that is not servicing its run loop would hold every AX call
        // for the default timeout. AX calls normally return in a few milliseconds.
        application.axTimeout(0.1)
        let (error, list) = AccessibilityPort.current.read(application, kAXWindowsAttribute)
        // Not responding: skip the remaining calls, each would block again.
        guard error != .cannotComplete else { return nil }

        var known = Set<AXUIElement>()
        var unanswered: [AXUIElement] = []
        var foundUserFacing = false
        func read(_ window: AXUIElement) {
            guard known.insert(window).inserted else { return }
            window.axTimeout(0.35)
            let attributes = Attributes(window)
            switch reading(of: window, attributes, app: app, normalLevelWindowIDs: normalLevelWindowIDs,
                            snapshot: snapshot, isCancelled: isCancelled) {
            case .notUserFacing: break
            case .unanswered: unanswered.append(window)
            case .userFacing:
                foundUserFacing = true
                guard !isCancelled(), let id = AXWindowResolver.windowID(for: window) else { return }
                let described = Window(
                    id: id, element: window, title: attributes[kAXTitleAttribute] as? String ?? "",
                    frame: attributes.frame, isMinimized: attributes.isMinimized,
                    isFullscreen: attributes.isNativeFullscreen || snapshot.fillsScreen(attributes.frame),
                    isNativeFullscreen: attributes.isNativeFullscreen)
                windows.append(described)
                byID[id] = described
            }
        }
        for window in error == .success ? list as? [AXUIElement] ?? [] : [] {
            guard !isCancelled() else { return nil }
            read(window)
        }
        // Almost always windows the list already described, so rarely read again.
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            guard !isCancelled() else { return nil }
            guard let window = application.axElement(attribute) else { continue }
            guard !isCancelled() else { return nil }
            read(window)
            if attribute == kAXFocusedWindowAttribute { focusedWindowID = windows.first { $0.element == window }?.id }
        }
        guard !isCancelled() else { return nil }

        // An app that answers with zero user-facing windows normally vetoes
        // its CG surfaces as stale ghosts, unless Accessibility cannot describe
        // its windows. AX windows that resolve to no WindowServer id must not
        // hide a real window either.
        if foundUserFacing ? windows.isEmpty : app.isCompatibilityLayer { return nil }
        // A described sibling cannot identify a different window whose
        // timed-out read also failed to resolve its WindowServer id.
        unansweredIDs = Set(unanswered.compactMap(AXWindowResolver.windowID(for:)))
        everyWindowUnanswered = unansweredIDs.count != unanswered.count
    }

    private mutating func reading(of window: AXUIElement, _ attributes: Attributes,
                                  app: WindowEnumerator.AppSnapshot, normalLevelWindowIDs: Set<CGWindowID>,
                                  snapshot: WindowEnumerator.Snapshot, isCancelled: () -> Bool) -> Reading {
        guard !isCancelled() else { return .notUserFacing }
        let role = attributes[kAXRoleAttribute] as? String
        if attributes.isNativeFullscreen || (attributes.isMinimized && role == kAXWindowRole) { return .userFacing }
        // A busy editor can list its windows and then time out on these reads.
        if attributes.timedOut(kAXSubroleAttribute) { return .unanswered }
        let subrole = attributes[kAXSubroleAttribute] as? String
        if subrole == kAXStandardWindowSubrole
            || SwitcherSupport.isSupportedMediaFloatingWindow(bundleIdentifier: app.bundleIdentifier,
                                                              subrole: subrole) {
            return .userFacing
        }
        if attributes.timedOut(kAXRoleAttribute) { return .unanswered }
        guard role == kAXWindowRole else { return .notUserFacing }
        guard let subrole else { return .userFacing }

        let windowID = AXWindowResolver.windowID(for: window)
        let hasNormalLevel = windowID.map(normalLevelWindowIDs.contains) ?? false
        let isSwitchable: Bool
        switch subrole {
        case kAXUnknownSubrole:
            // Apps that draw their own window chrome — game clients, DAWs,
            // compatibility layers — ship borderless windows, which
            // Accessibility reports as an undescribed AXWindow.
            isSwitchable = hasNormalLevel || app.isCompatibilityLayer || snapshot.fillsScreen(attributes.frame)
        case kAXDialogSubrole:
            // A hidden app's ordinary windows read as dialogs too (issue
            // #2279). Only a normal-level dialog pays for the button read.
            isSwitchable = hasNormalLevel && !isCancelled() && Self.canMinimize(window)
        case kAXFloatingWindowSubrole:
            isSwitchable = snapshot.fillsScreen(attributes.frame)
        default:
            isSwitchable = false
        }
        // A borderless helper stays in the app's window list even when
        // the app asks the window server to keep it out of cycling.
        if isSwitchable, windowID.map(SpaceWindowBridge.isExcludedFromWindowCycle) != true { return .userFacing }
        if let windowID { rejectedWindowIDs.insert(windowID) }
        return .notUserFacing
    }

    private static func canMinimize(_ window: AXUIElement) -> Bool {
        guard let button = window.axElement(kAXMinimizeButtonAttribute) else { return false }
        button.axTimeout(0.35)
        return button.axBool(kAXEnabledAttribute) ?? false
    }

    /// One remote read supplies both the visibility decision and the snapshot.
    private struct Attributes {
        private static let names = [kAXRoleAttribute, kAXSubroleAttribute, "AXFullScreen", kAXMinimizedAttribute,
                                    kAXPositionAttribute, kAXSizeAttribute, kAXTitleAttribute]
        private let error: AXError
        private let values: [String: Any]

        init(_ window: AXUIElement) {
            let answer = AccessibilityPort.current.readAll(window, Self.names)
            error = answer.error
            values = Dictionary(uniqueKeysWithValues: zip(Self.names, answer.values))
        }

        /// A failed attribute arrives as an AXValue holding its error.
        subscript(name: String) -> Any? { failure(of: name) == nil ? values[name] : nil }

        func timedOut(_ name: String) -> Bool { failure(of: name) == .cannotComplete }

        private func failure(of name: String) -> AXError? {
            guard error == .success else { return error }
            guard let value = values[name].map({ $0 as CFTypeRef }), CFGetTypeID(value) != CFNullGetTypeID()
            else { return .noValue }
            var failure = AXError.failure
            return Self.unwrap(value, as: .axError, into: &failure) ? failure : nil
        }

        var isMinimized: Bool { self[kAXMinimizedAttribute] as? Bool ?? false }
        var isNativeFullscreen: Bool {
            self["AXFullScreen"] as? Bool ?? false || self[kAXSubroleAttribute] as? String == "AXFullScreenWindow"
        }
        var frame: CGRect? {
            var origin = CGPoint.zero, size = CGSize.zero
            guard Self.unwrap(self[kAXPositionAttribute], as: .cgPoint, into: &origin),
                  Self.unwrap(self[kAXSizeAttribute], as: .cgSize, into: &size) else { return nil }
            return CGRect(origin: origin, size: size)
        }

        private static func unwrap(_ value: Any?, as type: AXValueType, into result: UnsafeMutableRawPointer) -> Bool {
            guard let value = value as CFTypeRef?, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
            return AXValueGetValue(value as! AXValue, type, result)
        }
    }
}

extension DispatchGroup {
    /// Waits in short steps, so a cancelled session never sits out another
    /// process's silence. False when it gave up.
    func wait(for limit: TimeInterval = .infinity, isCancelled: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + limit
        while !isCancelled(), ProcessInfo.processInfo.systemUptime < deadline {
            if wait(timeout: .now() + .milliseconds(10)) == .success { return !isCancelled() }
        }
        return false
    }
}
