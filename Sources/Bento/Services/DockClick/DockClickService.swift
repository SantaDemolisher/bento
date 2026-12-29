// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

/// Adds optional actions when the active app's Dock icon is clicked: minimize
/// its windows, hide the app, or cycle its windows. The Dock's native behavior
/// remains untouched for every other click. Requires Accessibility.
final class DockClickService {
    static let shared = DockClickService()

    private struct ActionRecord {
        let kind: DockClickAction
        let time: CFAbsoluteTime
        /// The windows the action targeted, so a follow-up toggle undoes exactly them.
        let targets: [AXUIElement]
    }

    /// A click decided on mouse down and committed on a clean mouse up; moving
    /// past the slop replays the down so the press becomes a native Dock drag.
    private struct PendingClick {
        let pid: pid_t
        let app: NSRunningApplication
        let origin: CGPoint
        let action: DockClickAction
        let unminimized: [AXUIElement]
        let minimized: [AXUIElement]
        let priorRecord: ActionRecord?
    }

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var dockPIDCache: pid_t?
    private var pendingClick: PendingClick?
    /// Last handled click per app: follow-up clicks toggle from this record
    /// instead of mid-animation AX state. Main-thread only.
    private var lastAction: [pid_t: ActionRecord] = [:]
    /// Each app's windows front-to-back just before we minimized them, so the
    /// restore can rebuild that stacking (issue #357). Held until consumed.
    private var minimizeZOrder: [pid_t: [CGWindowID]] = [:]

    /// Marks the replayed mouse down so the tap lets its own event through
    /// (same magic the snippets tap uses for its synthetic events).
    private static let syntheticEventMarker: Int64 = 0x564F5253
    private var pendingSweeps: [pid_t: DispatchWorkItem] = [:]

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in self?.syncWithPreferences() }
    }

    func syncWithPreferences() {
        let minimizeEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.dockClickMinimize)
        let hideEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.dockClickHide)
        let cycleEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.dockClickCycleWindows)
        if SessionActivitySupport.tapShouldRun(
            featureWanted: AppFeature.dockClick.isAvailable
                && (minimizeEnabled || hideEnabled || cycleEnabled),
            accessibilityGranted: AXIsProcessTrusted(),
            sessionIsActive: SessionActivity.shared.isActive) {
            start()
        } else {
            stop()
        }
    }

    /// Force-stops the tap, e.g. before the app resets its own permissions.
    func suspend() { stop() }

    private func start() {
        guard tap == nil else { return }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
                | CGEventMask(1 << CGEventType.leftMouseDragged.rawValue)
                | CGEventMask(1 << CGEventType.leftMouseUp.rawValue),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<DockClickService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        runLoopSource = nil
        for (_, sweep) in pendingSweeps { sweep.cancel() }
        pendingSweeps = [:]
        lastAction = [:]
        minimizeZOrder = [:]
        pendingClick = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if SessionActivity.shared.isActive, AXIsProcessTrusted(), let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                DispatchQueue.main.async { [weak self] in self?.syncWithPreferences() }
            }
            return Unmanaged.passUnretained(event)
        }
        // The replayed down of a press that became a drag: the Dock must
        // receive it untouched.
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }
        switch type {
        case .leftMouseDragged:
            return handleDragged(event)
        case .leftMouseUp:
            return handleUp(event)
        case .leftMouseDown:
            break
        default:
            return Unmanaged.passUnretained(event)
        }

        // A fresh press always starts clean (the tap may have missed an up).
        pendingClick = nil

        // Modifier clicks keep the Dock's native shortcuts (⌘ reveal, ⌥ hide…).
        guard event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
        else { return Unmanaged.passUnretained(event) }

        let point = event.location
        guard Self.insideDockStrip(point) else {
            return Unmanaged.passUnretained(event)
        }

        // A Dock Preview panel can dip into the Dock's edge band; those clicks
        // belong to its cards, not to the icons underneath.
        guard !DockPreviewService.shared.panelCovers(axPoint: point) else {
            return Unmanaged.passUnretained(event)
        }

        // Accessibility gone (e.g. reset): an AX hit-test would hang inside
        // the tap and freeze clicks, so let the click through untouched.
        guard AXIsProcessTrusted() else { return Unmanaged.passUnretained(event) }

        // Only clicks inside the Dock strip actually on screen can mean an icon:
        // AX item frames keep reporting the parked layout of a hidden Dock.
        guard let dockPID = dockProcessID(),
              DockClickSupport.dockOwnsPoint(
                point,
                windows: WindowServerSupport.onScreenWindows(),
                dockProcessID: dockPID,
                dockLayer: Int(CGWindowLevelForKey(.dockWindow)),
                ownProcessID: getpid(),
                accessibilityHitProcessID: {
                    var element: AXUIElement?
                    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),
                                                           Float(point.x), Float(point.y),
                                                           &element) == .success,
                          let element else { return nil }
                    var pid: pid_t = 0
                    guard AXUIElementGetPid(element, &pid) == .success else { return nil }
                    return pid
                }) else {
            return Unmanaged.passUnretained(event)
        }

        let hit = dockApplication(at: point)
        guard let app = hit,
              app.processIdentifier != getpid(),
              !DockClickSupport.isOwnBundleIdentifier(app.bundleIdentifier)
        else { return Unmanaged.passUnretained(event) }

        let pid = app.processIdentifier
        let now = CFAbsoluteTimeGetCurrent()
        lastAction = lastAction.filter { now - $0.value.time < DockClickSupport.toggleIntentWindow }
        let record = lastAction[pid]
        let decision = DockClickSupport.repeatDecision(lastAction: record?.kind,
                                                       elapsed: record.map { now - $0.time })
        if decision == .swallow { return nil }

        let cycleEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.dockClickCycleWindows)
        let minimizeEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.dockClickMinimize)
        let hideEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.dockClickHide)
        // Launcher-style apps can misreport isActive; the workspace's idea of
        // the frontmost app is the tiebreaker.
        let frontmost = !app.isHidden && (app.isActive
            || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        )
        var windows = (unminimized: [AXUIElement](),
                       minimized: [AXUIElement](),
                       hasFullscreen: false)
        var windowServerSeesWindows = false
        let action: DockClickAction
        if case .toggle(let toggled) = decision {
            windows = Self.standardWindows(pid: pid)
            action = toggled
        } else if hideEnabled, !cycleEnabled, !frontmost {
            action = .passThrough
        } else if hideEnabled, !cycleEnabled, Self.windowServerHasStandardWindows(pid: pid) {
            // A window on screen settles hiding without an AX window walk.
            action = .hide
        } else {
            windows = Self.standardWindows(pid: pid)
            if windows.unminimized.isEmpty, windows.minimized.isEmpty {
                // The AX list came back empty; ask the window server whether
                // the app really is windowless (#200).
                windowServerSeesWindows = Self.windowServerHasStandardWindows(pid: pid)
                if windowServerSeesWindows {
                    // One slower retry for busy JVMs.
                    windows = Self.standardWindows(pid: pid, timeout: 0.7)
                }
            }
            // Counted on the current Space only, and only when cycling could
            // apply: the count is costly inside the tap.
            let cycleCandidateCount = cycleEnabled && frontmost && !windows.hasFullscreen
                ? Self.cycleCandidates(pid: pid, windows: windows.unminimized).count
                : 0
            let hasUnminimized = DockClickSupport.effectiveHasUnminimized(
                unminimizedCount: windows.unminimized.count,
                minimizedCount: windows.minimized.count,
                windowServerSeesWindows: windowServerSeesWindows)
            action = DockClickSupport.action(appIsFrontmost: frontmost,
                                             hasUnminimizedWindows: hasUnminimized,
                                             hasMinimizedWindows: !windows.minimized.isEmpty,
                                             hasFullscreenWindows: windows.hasFullscreen,
                                             hasModifiers: false,
                                             minimizeEnabled: minimizeEnabled,
                                             hideEnabled: hideEnabled,
                                             cycleWindowsEnabled: cycleEnabled,
                                             cycleCandidateCount: cycleCandidateCount,
                                             ownsMinimize: ownsMinimize(pid: pid,
                                                                        minimized: windows.minimized))
        }

        // Handled clicks are swallowed, but the action only commits on a clean
        // mouse up: the press may still become an icon drag.
        guard action != .passThrough else { return Unmanaged.passUnretained(event) }
        pendingClick = PendingClick(pid: pid, app: app, origin: point, action: action,
                                    unminimized: windows.unminimized,
                                    minimized: windows.minimized,
                                    priorRecord: record)
        return nil
    }

    /// Movement past the slop turns the pending click into a Dock icon drag by
    /// replaying the swallowed down.
    private func handleDragged(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard let pending = pendingClick else { return Unmanaged.passUnretained(event) }
        let point = event.location
        if DockClickSupport.isDragMovement(from: pending.origin, to: point) {
            pendingClick = nil
            guard let down = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState),
                                     mouseType: .leftMouseDown,
                                     mouseCursorPosition: point,
                                     mouseButton: .left) else { return nil }
            down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
            down.post(tap: .cghidEventTap)
        }
        return nil
    }

    /// A clean release commits the pending action; the up is swallowed like
    /// the down was, so the Dock never sees half a click.
    private func handleUp(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard let pending = pendingClick else { return Unmanaged.passUnretained(event) }
        pendingClick = nil
        commit(pending)
        return nil
    }

    /// Applies a decided click and tells Dock Preview, whose tap never sees it.
    private func commit(_ pending: PendingClick) {
        let pid = pending.pid
        let now = CFAbsoluteTimeGetCurrent()
        switch pending.action {
        case .cycleWindows:
            lastAction[pid] = ActionRecord(kind: .cycleWindows, time: now, targets: [])
            let unminimized = pending.unminimized
            DispatchQueue.main.async {
                DockPreviewService.shared.dockClickWasHandled()
                Self.cycleWindows(pid: pid, windows: unminimized)
            }
        case .minimize:
            lastAction[pid] = ActionRecord(kind: .minimize, time: now, targets: pending.unminimized)
            // Captured while the windows are still up.
            minimizeZOrder[pid] = Self.onScreenWindowIDs(pid: pid)
            // Drop entries of apps that quit (a restore normally consumes them).
            if minimizeZOrder.count > 32 {
                minimizeZOrder = minimizeZOrder.filter {
                    NSRunningApplication(processIdentifier: $0.key) != nil
                }
            }
            // The menu's Minimize All animates every window at once, so it acts
            // alone; per-window sets follow a beat later for apps whose menu lies.
            let targets = pending.unminimized
            DispatchQueue.main.async { [weak self] in
                DockPreviewService.shared.dockClickWasHandled()
                self?.postMinimizeAll(pid: pid, fallbackWindows: targets, actionTime: now)
            }
            scheduleSweep(pid: pid, targets: targets, minimized: true,
                          delay: DockClickSupport.minimizeSweepDelay)
        case .restore:
            // Right after a minimize, also re-open the captured windows whose AX
            // state hasn't flipped yet.
            var targets = pending.minimized
            if let record = pending.priorRecord, record.kind == .minimize {
                targets = record.targets + targets
            }
            let frontToBack = minimizeZOrder.removeValue(forKey: pid) ?? []
            lastAction[pid] = ActionRecord(kind: .restore, time: now, targets: targets)
            // Cancel the armed minimize sweep now, or it re-minimizes mid-restore.
            cancelSweep(pid: pid)
            restoreBackToFront(targets, pid: pid, frontToBack: frontToBack, actionTime: now)
            DispatchQueue.main.async {
                DockPreviewService.shared.dockClickWasHandled()
            }
        case .hide:
            lastAction[pid] = ActionRecord(kind: .hide, time: now, targets: [])
            DispatchQueue.main.async {
                DockPreviewService.shared.dockClickWasHandled()
                _ = pending.app.hide()
            }
        case .passThrough:
            break
        }
    }

    // MARK: - Settling sweep

    /// Re-asserts the action on the windows captured at click time once the
    /// animation settles. Each new action for the app cancels the last sweep.
    private func scheduleSweep(pid: pid_t,
                               targets: [AXUIElement],
                               minimized: Bool,
                               delay: TimeInterval,
                               refocus: AXUIElement? = nil) {
        cancelSweep(pid: pid)
        let work = DispatchWorkItem { [weak self] in
            self?.pendingSweeps.removeValue(forKey: pid)
                // Only a still-frontmost app may get focus back.
            let appIsFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            let value: CFBoolean = minimized ? kCFBooleanTrue : kCFBooleanFalse
            DispatchQueue.global(qos: .userInteractive).async {
                    // != also sweeps unreadable (nil) states, as Java apps report (#200).
                var sweptRestoreStraggler = false
                for window in targets where Self.isMinimized(window) != minimized {
                    AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, value)
                    sweptRestoreStraggler = !minimized
                }
                // A re-opened straggler lands on top of the window the restore
                // focused (issue #357); re-pin it while the app is still frontmost.
                guard sweptRestoreStraggler, appIsFrontmost,
                      let front = refocus, Self.isMinimized(front) == false else { return }
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.35)
                AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, front)
                AXUIElementPerformAction(front, kAXRaiseAction as CFString)
            }
        }
        pendingSweeps[pid] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Disarms and drops the app's pending sweep.
    private func cancelSweep(pid: pid_t) {
        pendingSweeps.removeValue(forKey: pid)?.cancel()
    }

    private enum MinimizeMenuOutcome {
        /// A menu action ran: the app is animating its own batch.
        case performed
        /// Nothing ran and a synthetic shortcut is unsafe.
        case shortcutUnsafe
        /// No usable menu action; the shortcut is a safe last resort.
        case unavailable
    }

    private func postMinimizeAll(pid: pid_t, fallbackWindows: [AXUIElement], actionTime: CFAbsoluteTime) {
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            // Pressing the app's own menu item targets the right app and is
            // keyboard-layout independent, unlike synthesizing ⌥⌘M.
            let outcome = Self.handleMinimizeMenu(pid: pid)
            switch outcome {
            case .performed:
                // Later, per-window sets catch windows the menu left up, but only
                // while this minimize is still the app's latest action.
                DispatchQueue.main.asyncAfter(deadline: .now() + DockClickSupport.minimizeMenuVerifyDelay) {
                    guard let self, self.lastAction[pid]?.time == actionTime else { return }
                    DispatchQueue.global(qos: .userInteractive).async {
                        for window in fallbackWindows where Self.isMinimized(window) != true {
                            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString,
                                                         kCFBooleanTrue)
                        }
                    }
                }
            case .shortcutUnsafe, .unavailable:
                DispatchQueue.main.async {
                    guard let self, self.lastAction[pid]?.time == actionTime else { return }
                    let mayPress = outcome == .unavailable
                        && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                    // A stuck app must not hold up the main thread.
                    DispatchQueue.global(qos: .userInteractive).async {
                        Self.setMinimized(true, windows: fallbackWindows)
                        if mayPress { Self.postMinimizeAllShortcut(pid: pid) }
                    }
                }
            }
        }
    }

    /// Menu items one Minimize All walk may read.
    private static let minimizeMenuItemBudget = 600

    /// Presses the app's ⌥⌘M (Minimize All) item, matched by shortcut rather
    /// than localized title, else plain Minimize (⌘M) for apps without one.
    private static func handleMinimizeMenu(pid: pid_t) -> MinimizeMenuOutcome {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        guard let menuBar = elementAttribute(app, kAXMenuBarAttribute as String),
              let topLevel = elementArray(menuBar, kAXChildrenAttribute as String)
        else { return .unavailable }

        var plainMinimize: AXUIElement?
        var minimizeAll: AXUIElement?
        var hasConflictingOptionM = false
        // Read the whole bar (capped): a blind ⌥⌘M is only safe once no other
        // item can claim it. The Window menu sits near the end, hence reversed.
        var visited = 0
        var truncated = false
        outer: for barItem in topLevel.reversed() {
            guard let menus = elementArray(barItem, kAXChildrenAttribute as String) else { continue }
            for menu in menus {
                guard let items = elementArray(menu, kAXChildrenAttribute as String) else { continue }
                for item in items {
                    guard visited < Self.minimizeMenuItemBudget else {
                        truncated = true
                        break outer
                    }
                    visited += 1
                    let commandCharacter = stringAttribute(item, "AXMenuItemCmdChar")
                    let modifiers = intAttribute(item, "AXMenuItemCmdModifiers")
                    let isVerifiedMinimizeAll = DockClickSupport.isVerifiedMinimizeAll(
                        commandCharacter: commandCharacter,
                        modifiers: modifiers,
                        identifier: stringAttribute(item, kAXIdentifierAttribute as String)
                    )
                    if isVerifiedMinimizeAll, minimizeAll == nil {
                        minimizeAll = item
                    }
                    if !isVerifiedMinimizeAll,
                       commandCharacter?.uppercased() == "M", modifiers == 2 {
                        hasConflictingOptionM = true
                    }
                    if commandCharacter?.uppercased() == "M",
                       modifiers == 0, plainMinimize == nil { // ⌘M: plain Minimize
                        plainMinimize = item
                    }
                }
            }
        }
        if let minimizeAll {
            guard boolAttribute(minimizeAll, kAXEnabledAttribute as String) != false else {
                return .shortcutUnsafe
            }
            if AXUIElementPerformAction(minimizeAll, kAXPressAction as CFString) == .success {
                return .performed
            }
        }
        if let plainMinimize,
           boolAttribute(plainMinimize, kAXEnabledAttribute as String) != false {
            if AXUIElementPerformAction(plainMinimize, kAXPressAction as CFString) == .success {
                return .performed
            }
        }
        // A truncated walk can't rule out another ⌥⌘M.
        return (hasConflictingOptionM || truncated) ? .shortcutUnsafe : .unavailable
    }

    private static func postMinimizeAllShortcut(pid: pid_t) {
        // Press and release the modifier keys explicitly, or ⌘⌥ latches into
        // the session's flag state.
        let source = CGEventSource(stateID: .hidSystemState)
        let sequence: [(key: Int, down: Bool, flags: CGEventFlags)] = [
            (kVK_Command, true, [.maskCommand]),
            (kVK_Option, true, [.maskCommand, .maskAlternate]),
            (kVK_ANSI_M, true, [.maskCommand, .maskAlternate]),
            (kVK_ANSI_M, false, [.maskCommand, .maskAlternate]),
            (kVK_Option, false, [.maskCommand]),
            (kVK_Command, false, []),
        ]
        for step in sequence {
            guard let event = CGEvent(keyboardEventSource: source,
                                      virtualKey: CGKeyCode(step.key),
                                      keyDown: step.down) else { continue }
            event.flags = step.flags
            event.postToPid(pid)
        }
    }

    private static func setMinimized(_ minimized: Bool, windows: [AXUIElement]) {
        let value: CFBoolean = minimized ? kCFBooleanTrue : kCFBooleanFalse
        for window in windows {
            DispatchQueue.global(qos: .userInteractive).async {
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, value)
            }
        }
    }

    /// Whether the pending click may reclaim this app's minimized windows; a
    /// stale capture (windows restored another way) is dropped.
    private func ownsMinimize(pid: pid_t, minimized: [AXUIElement]) -> Bool {
        guard let captured = minimizeZOrder[pid] else { return false }
        let stillDown = Set(minimized.compactMap(AXWindowResolver.windowID))
        guard DockClickSupport.capturedMinimizeStillHolds(captured: captured,
                                                          stillMinimized: stillDown) else {
            minimizeZOrder.removeValue(forKey: pid)
            return false
        }
        return true
    }

    /// Restores a minimized batch rearmost first, so the window that was in
    /// front lands on top without a later re-raise (issue #357). Each window is
    /// confirmed and retried once, and the app is activated only once the rear
    /// windows are up, so macOS doesn't bring its main window back first.
    private func restoreBackToFront(_ targets: [AXUIElement],
                                    pid: pid_t,
                                    frontToBack: [CGWindowID],
                                    actionTime: CFAbsoluteTime) {
        guard !targets.isEmpty else {
            // An AX-blind app (#200) has nothing to restore; bring it forward.
            Self.activate(pid: pid)
            return
        }
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let axApp = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(axApp, 0.35)
            let ids = targets.map { AXWindowResolver.windowID(for: $0) }
            // Without a captured order, the app's main window goes in front.
            let preferredFront = frontToBack.isEmpty
                ? Self.elementAttribute(axApp, kAXMainWindowAttribute as String)
                    .flatMap(AXWindowResolver.windowID)
                : nil
            let sequence = DockClickSupport.restoreSequence(ids: ids,
                                                            frontToBack: frontToBack,
                                                            preferredFront: preferredFront)
            let ordered = sequence.map { targets[$0] }
            guard let frontSlot = sequence.last else {
                Self.activate(pid: pid)
                return
            }
            let front = targets[frontSlot]
            // Pin focus only to a window known to belong on top, never a guess.
            let knownFront = frontToBack.first { id in ids.contains { $0 == id } } ?? preferredFront
            let pinnedFront: AXUIElement? = knownFront != nil && ids[frontSlot] == knownFront
                ? front
                : nil

            for window in ordered.dropLast() {
                Self.restore(window)
            }
            Self.activate(pid: pid)
            Self.restore(front)
            if let pinnedFront {
                AXUIElementSetAttributeValue(axApp, kAXMainWindowAttribute as CFString, pinnedFront)
                AXUIElementSetAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, pinnedFront)
            }

            DispatchQueue.main.async {
                // Only the click that started this walk may schedule its sweep.
                guard let self, self.lastAction[pid]?.time == actionTime else { return }
                self.scheduleSweep(pid: pid, targets: ordered, minimized: false,
                                   delay: DockClickSupport.restoreSweepDelay, refocus: pinnedFront)
            }
        }
    }

    /// Brings an app forward from any queue. Since macOS 14 this needs an
    /// activation handoff, and the swallowed click means the Dock won't do it.
    /// No `.activateAllWindows`: it would re-raise over the restored order.
    private static func activate(pid: pid_t) {
        DispatchQueue.main.async {
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return }
            ActivationHandoff.yield(to: app)
            if !app.activate(from: NSRunningApplication.current, options: []) {
                app.activate(options: [])
            }
        }
    }

    /// Unminimizes one window and confirms it took, retrying once.
    private static func restore(_ window: AXUIElement) {
        guard isMinimized(window) != false else { return }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        guard isMinimized(window) == true else { return }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    /// Cycles the app's windows on the current Space like ⌘` by raising the
    /// rearmost one in the WindowServer's real z-order.
    private static func cycleWindows(pid: pid_t, windows: [AXUIElement]) {
        let candidates = cycleCandidates(pid: pid, windows: windows)
        // Fewer only when a window closed between press and release.
        guard candidates.count > 1, let rearWindow = candidates.last else { return }

        AXUIElementPerformAction(rearWindow, kAXRaiseAction as CFString)
        let app = AXUIElementCreateApplication(pid)
        // Runs on main, so don't wait out the AX default on a hung app.
        AXUIElementSetMessagingTimeout(app, 0.35)
        AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, rearWindow)
    }

    /// The passed windows the WindowServer lists on screen, front to back, so
    /// cycling never crosses Spaces. Both the decision and the raise use it.
    private static func cycleCandidates(pid: pid_t, windows: [AXUIElement]) -> [AXUIElement] {
        let ids = windows.map { AXWindowResolver.windowID(for: $0) }
        let indices = DockClickSupport.cycleCandidateIndices(
            windowIDs: ids,
            onScreenFrontToBack: onScreenWindowIDs(pid: pid))
        return indices.map { windows[$0] }
    }

    // MARK: - Geometry

    /// Cheap pre-filter before any AX call, in the event's top-left-origin
    /// global coordinates. With magnification the hovered icon can grow above
    /// the reserved strip; such clicks fall back to the Dock's native handling.
    private static func insideDockStrip(_ point: CGPoint) -> Bool {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        for screen in NSScreen.screens {
            let frame = axRect(screen.frame, primaryHeight: primaryHeight)
            let visible = axRect(screen.visibleFrame, primaryHeight: primaryHeight)
            if DockClickSupport.dockStripContains(point, screenFrame: frame, visibleFrame: visible) {
                return true
            }
        }
        return false
    }

    private static func axRect(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    // MARK: - Dock hit test

    /// Resolves the Dock icon a click landed on by matching along the Dock's
    /// long axis only (AX frames are shifted on the short axis). The tile index
    /// picks the process for apps that run as several.
    private func dockApplication(at point: CGPoint) -> NSRunningApplication? {
        guard let dockPID = dockProcessID() else { return nil }
        let dockElement = AXUIElementCreateApplication(dockPID)
        AXUIElementSetMessagingTimeout(dockElement, 0.35)
        guard let children = Self.elementArray(dockElement, kAXChildrenAttribute as String) else { return nil }

        for child in children where Self.roleString(child) == "AXList" {
            guard let items = Self.elementArray(child, kAXChildrenAttribute as String),
                  let listFrame = Self.axFrame(child)
            else { continue }
            let horizontal = listFrame.width >= listFrame.height
            for (index, item) in items.enumerated() {
                guard let frame = Self.axFrame(item) else { continue }
                let hit = horizontal
                    ? (point.x >= frame.minX && point.x <= frame.maxX)
                    : (point.y >= frame.minY && point.y <= frame.maxY)
                guard hit, let url = Self.urlAttribute(item) else { continue }
                return DockTileResolver.application(forTileAt: index,
                                                    in: items,
                                                    bundlePath: url.standardizedFileURL.path)
            }
        }
        return nil
    }

    private static func elementArray(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let array = value as? [AXUIElement]
        else { return nil }
        return array
    }

    private static func elementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private static func roleString(_ element: AXUIElement) -> String? {
        stringAttribute(element, kAXRoleAttribute as String)
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value as? String
    }

    private static func intAttribute(_ element: AXUIElement, _ attribute: String) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return (value as? NSNumber)?.intValue
    }

    private static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value as? Bool
    }

    private static func axFrame(_ element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue((positionValue as! AXValue), .cgPoint, &position),
              AXValueGetValue((sizeValue as! AXValue), .cgSize, &size),
              size.width > 0, size.height > 0
        else { return nil }
        return CGRect(origin: position, size: size)
    }

    private func dockProcessID() -> pid_t? {
        if let dockPIDCache,
           NSRunningApplication(processIdentifier: dockPIDCache)?.isTerminated == false {
            return dockPIDCache
        }
        let pid = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == "com.apple.dock"
        }?.processIdentifier
        dockPIDCache = pid
        return pid
    }

    private static func urlAttribute(_ element: AXUIElement) -> URL? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == CFURLGetTypeID()
        else { return nil }
        return (value as! CFURL) as URL
    }

    // MARK: - Windows

    private static func isMinimized(_ window: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) == .success
        else { return nil }
        return value as? Bool
    }

    /// The pid's normal on-screen windows, front to back (AX-free).
    private static func onScreenWindowIDs(pid: pid_t) -> [CGWindowID] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { entry -> CGWindowID? in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == pid,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let number = entry[kCGWindowNumber as String] as? CGWindowID else { return nil }
            return number
        }
    }

    /// Whether the window server lists any normal on-screen window for the pid.
    private static func windowServerHasStandardWindows(pid: pid_t) -> Bool {
        !onScreenWindowIDs(pid: pid).isEmpty
    }

    /// The app's standard windows split by minimized state, plus whether any
    /// window is fullscreen (those can't minimize and must veto the action).
    private static func standardWindows(pid: pid_t, timeout: Float = 0.35)
        -> (unminimized: [AXUIElement], minimized: [AXUIElement], hasFullscreen: Bool) {
        let appElement = AXUIElementCreateApplication(pid)
        // Runs inside the tap against a possibly hung app: keep the timeout short.
        AXUIElementSetMessagingTimeout(appElement, timeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement]
        else { return ([], [], false) }
        var unminimized: [AXUIElement] = []
        var minimized: [AXUIElement] = []
        var hasFullscreen = false
        for window in windows {
            AXUIElementSetMessagingTimeout(window, timeout)
            // Role must be a real window: Finder also lists the desktop here
            // (an AXScrollArea) and it would otherwise count as a window.
            guard Self.roleString(window) == (kAXWindowRole as String) else { continue }
            // An unreadable minimized state counts as not minimized, so the
            // window never drops out of both lists (#200).
            let isWindowMinimized = isMinimized(window) ?? false
            if isWindowMinimized {
                // No subrole check: macOS flips a minimized window's subrole
                // from AXStandardWindow to AXDialog.
                minimized.append(window)
                continue
            }
            if boolAttribute(window, "AXFullScreen") == true {
                hasFullscreen = true
                continue
            }
            if let subroleString = stringAttribute(window, kAXSubroleAttribute as String),
               subroleString != "AXStandardWindow" {
                continue
            }
            unminimized.append(window)
        }
        return (unminimized, minimized, hasFullscreen)
    }
}
