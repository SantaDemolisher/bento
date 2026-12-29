// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Takes a switcher or dock-preview selection to a window that lives on a Space
/// the user is not looking at (issue #339).
final class SpaceHop {
    private static var current: SpaceHop?

    /// How often the window server is asked whether the Space arrived, and how
    /// long a single switch is given before the hop escalates or gives up.
    private static let arrivalPollInterval: TimeInterval = 0.05
    private static let arrivalTimeout: TimeInterval = 1.2

    private let target: WindowActivator.Target
    private let sourcePID: pid_t?
    private let focusRetry: WindowFocusRetry
    private var cancelled = false
    private var writeGuard: SwitcherActivationWriteGuard?
    private var arrowPressesLeft = SpaceHopSupport.maximumArrowSteps
    private var pointer: (original: CGPoint, warped: CGPoint)?

    /// Hands the activation over to a hop when the selected window sits on a
    /// hidden Space.
    static func beginIfNeeded(_ target: WindowActivator.Target, sourcePID: pid_t?) -> Bool {
        guard let visible = SpaceWindowBridge.topology()?.visibleSpaces,
              SpaceWindowBridge.isParkedOnHiddenSpace(target.windowID, visibleSpaces: visible) else { return false }
        cancelPending()
        let hop = SpaceHop(target, sourcePID: sourcePID)
        current = hop
        hop.start()
        return true
    }

    static func cancelPending() {
        current?.restorePointer()
        current?.cancelled = true
        current?.writeGuard?.invalidate()
        current = nil
    }

    private init(_ target: WindowActivator.Target, sourcePID: pid_t?) {
        self.target = target
        self.sourcePID = sourcePID
        // The app's windows before anything moves: a window it opens during the
        // hop is the user's, and the arrival pulses must leave it in front.
        focusRetry = WindowFocusRetry(target, sourcePID: sourcePID, startedMinimized: false, wasRestored: true,
                                      knownWindowIDs: WindowActivator.windowIDs(ownerPID: target.ownerPID),
                                      isTravelling: true)
    }

    private func start() {
        let desktop = DesktopPort.current
        // Unhiding an app that is not hidden raises all its windows (issue #1503).
        if desktop.app(target.appPID)?.isHidden == true { desktop.request(target.appPID, .unhide) }
        // Snapshot before raising: the target may already become visible while
        // Accessibility is processing the request.
        let appIsAlreadyHere = appHasWindowOnVisibleSpace()
        let raised = WindowActivator.raiseWindowOnHiddenSpace(target)
        // macOS follows an activation to another Space only when the app has no
        // window where the user is already looking.
        let activationTravels = raised || !appIsAlreadyHere
        if !activationTravels { SpaceWindowBridge.frontWindow(target.windowID, ownerPID: target.ownerPID) }
        // frontWindow's synthetic press or activating all windows can divert
        // native travel to a sibling.
        desktop.request(target.appPID, .activate(allWindows: !appIsAlreadyHere && !raised))
        guard activationTravels else { return stepWithSpaceShortcut() }
        waitForTravel(from: SpaceWindowBridge.topology()?.visibleSpaces ?? []) { outcome in
            if outcome == .arrived { self.focusOnArrival() } else { self.stepWithSpaceShortcut() }
        }
    }

    private enum TravelOutcome {
        case arrived
        /// Another Space came up, so the attempt worked but landed short.
        case landedShort
        /// Nothing moved in the time a switch takes.
        case stalled
    }

    /// Watches the window server after a travel attempt.
    private func waitForTravel(from visibleBefore: Set<UInt64>, deadline: TimeInterval? = nil,
                               then completion: @escaping (TravelOutcome) -> Void) {
        let deadline = deadline ?? AccessibilityPort.current.uptime() + Self.arrivalTimeout
        DesktopPort.current.after(Self.arrivalPollInterval) {
            guard !self.cancelled else { return }
            guard let visibleNow = SpaceWindowBridge.topology()?.visibleSpaces else { return completion(.stalled) }
            if !SpaceWindowBridge.isParkedOnHiddenSpace(self.target.windowID, visibleSpaces: visibleNow) {
                completion(.arrived)
            } else if visibleNow != visibleBefore {
                completion(.landedShort)
            } else if AccessibilityPort.current.uptime() < deadline {
                self.waitForTravel(from: visibleBefore, deadline: deadline, then: completion)
            } else {
                completion(.stalled)
            }
        }
    }

    /// The hop is over (arrived, gave up or was replaced); drop the keep-alive.
    private func finish() {
        restorePointer()
        if SpaceHop.current === self { SpaceHop.current = nil }
    }

    private func restorePointer() {
        guard let pointer else { return }
        self.pointer = nil
        if let current = DesktopPort.current.globalPointer(),
           abs(current.x - pointer.warped.x) < 2, abs(current.y - pointer.warped.y) < 2 {
            DesktopPort.current.movePointer(pointer.original)
        }
    }

    /// One press of the user's "move a space" shortcut toward the target,
    /// re-deciding the direction from a fresh topology every step and stopping
    /// the moment a press changes nothing (shortcut intercepted, edge of the
    /// row, topology changed under us).
    private func stepWithSpaceShortcut() {
        guard !cancelled else { return }
        guard SpaceWindowBridge.isParkedOnHiddenSpace(target.windowID) else { return focusOnArrival() }
        guard arrowPressesLeft > 0 else { return finish() }
        arrowPressesLeft -= 1
        guard let topology = SpaceWindowBridge.topology(),
              let targetSpace = SpaceWindowBridge.spaces(of: target.windowID).first,
              let steps = SpaceHopSupport.arrowSteps(orderedSpacesPerDisplay: topology.orderedSpacesPerDisplay,
                                                     visibleSpaces: topology.visibleSpaces, target: targetSpace),
              let shortcut = DesktopPort.current.shortcut(steps > 0 ? .right : .left) else {
            // When system Spaces shortcuts are disabled, try direct Accessibility activation as fallback
            return focusOnArrival()
        }
        movePointer(toDisplayOf: targetSpace, in: topology)
        DesktopPort.current.press(shortcut)
        waitForTravel(from: topology.visibleSpaces) { outcome in
            switch outcome {
            case .arrived: self.focusOnArrival()
            case .landedShort: self.stepWithSpaceShortcut()
            // A press that moved nothing means the shortcut went elsewhere
            // or the row ended; stop instead of drumming on the keyboard.
            case .stalled: self.finish()
            }
        }
    }

    /// The Spaces shortcut acts on the display under the pointer.
    private func movePointer(toDisplayOf space: UInt64, in topology: SpaceWindowBridge.Topology) {
        let desktop = DesktopPort.current
        guard topology.displays.count > 1,
              let displayID = topology.displays.first(where: { $0.spaces.contains(space) })?.displayID,
              let display = desktop.displays().first(where: { $0.id == displayID }),
              !NSMouseInRect(desktop.pointer(), display.frame, false) else { return }
        let center = CGPoint(x: display.bounds.midX, y: display.bounds.midY)
        if let original = pointer?.original ?? desktop.globalPointer() { pointer = (original, center) }
        desktop.movePointer(center)
    }

    /// Accessibility starts describing the window shortly after its Space
    /// becomes visible; a couple of pulses cover the settling time.
    private func focusOnArrival() {
        let writeGuard = self.writeGuard ?? SwitcherActivationWriteGuard()
        self.writeGuard = writeGuard
        for (index, delay) in [0.15, 0.45, 0.9].enumerated() {
            DesktopPort.current.after(delay) {
                guard !self.cancelled, writeGuard.isActive, DesktopPort.current.app(self.target.appPID) != nil,
                      index == 0 || self.needsAnotherFocusPass() else { return }
                WindowActivator.focusAfterSpaceHop(self.target, retry: self.focusRetry, writeGuard: writeGuard)
            }
        }
        DesktopPort.current.after(1.0) { self.finish() }
    }

    /// A later pulse leaves a window that already has the focus alone (issue #1733).
    private func needsAnotherFocusPass() -> Bool {
        SpaceWindowBridge.isParkedOnHiddenSpace(target.windowID)
            || DesktopPort.current.frontmostPID() != target.ownerPID
            || WindowActivator.focusedWindowID(for: target.ownerPID) != target.windowID
    }

    /// An on-screen window (layer 0, visible) means the app is present on a
    /// visible Space, so activating it will not travel anywhere by itself.
    private func appHasWindowOnVisibleSpace() -> Bool {
        DesktopPort.current.windows(.optionOnScreenOnly).contains {
            ($0.ownerPID == target.appPID || $0.ownerPID == target.ownerPID) && $0.layer == 0 && $0.alpha ?? 1 > 0
        }
    }
}
