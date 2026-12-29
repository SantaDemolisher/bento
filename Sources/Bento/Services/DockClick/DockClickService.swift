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

    private var tap: EventTap?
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
        let wanted = AppFeature.dockClick.isAvailable && (minimizeEnabled || hideEnabled || cycleEnabled)
        wanted && EventTap.mayRun ? start() : stop()
    }

    /// Force-stops the tap, e.g. before the app resets its own permissions.
    func suspend() { stop() }

    private func start() {
        if let tap { return tap.resume() }
        tap = EventTap([.leftMouseDown, .leftMouseDragged, .leftMouseUp], lost: syncWithPreferences, handler: handle)
    }

    private func stop() {
        tap?.stop()
        tap = nil
        for (_, sweep) in pendingSweeps { sweep.cancel() }
        pendingSweeps = [:]
        lastAction = [:]
        minimizeZOrder = [:]
        pendingClick = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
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
                    AXUIElement.under(point)?.axPID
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
                for window in targets where window.axBool(kAXMinimizedAttribute) != minimized {
                    window.axSet(kAXMinimizedAttribute, value)
                    sweptRestoreStraggler = !minimized
                }
                // A re-opened straggler lands on top of the window the restore
                // focused (issue #357); re-pin it while the app is still frontmost.
                guard sweptRestoreStraggler, appIsFrontmost,
                      let front = refocus, front.axBool(kAXMinimizedAttribute) == false else { return }
                let app = AXUIElement.app(pid)
                app.axSet(kAXFocusedWindowAttribute, front)
                front.axPerform(kAXRaiseAction)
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
                        for window in fallbackWindows where window.axBool(kAXMinimizedAttribute) != true {
                            window.axSet(kAXMinimizedAttribute, kCFBooleanTrue)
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
        let app = AXUIElement.app(pid, timeout: 1.0)
        guard let menuBar = app.axElement(kAXMenuBarAttribute),
              let topLevel = menuBar.axElements(kAXChildrenAttribute)
        else { return .unavailable }

        var plainMinimize: AXUIElement?
        var minimizeAll: AXUIElement?
        var hasConflictingOptionM = false
        // Read the whole bar (capped): a blind ⌥⌘M is only safe once no other
        // item can claim it. The Window menu sits near the end, hence reversed.
        var visited = 0
        var truncated = false
        outer: for barItem in topLevel.reversed() {
            guard let menus = barItem.axElements(kAXChildrenAttribute) else { continue }
            for menu in menus {
                guard let items = menu.axElements(kAXChildrenAttribute) else { continue }
                for item in items {
                    guard visited < Self.minimizeMenuItemBudget else {
                        truncated = true
                        break outer
                    }
                    visited += 1
                    let commandCharacter = item.axString(kAXMenuItemCmdCharAttribute)
                    let modifiers = item.axValue(kAXMenuItemCmdModifiersAttribute) as? Int
                    let isVerifiedMinimizeAll = DockClickSupport.isVerifiedMinimizeAll(
                        commandCharacter: commandCharacter,
                        modifiers: modifiers,
                        identifier: item.axString(kAXIdentifierAttribute)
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
            guard minimizeAll.axBool(kAXEnabledAttribute) != false else {
                return .shortcutUnsafe
            }
            if minimizeAll.axPerform(kAXPressAction) {
                return .performed
            }
        }
        if let plainMinimize,
           plainMinimize.axBool(kAXEnabledAttribute) != false {
            if plainMinimize.axPerform(kAXPressAction) {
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
                window.axSet(kAXMinimizedAttribute, value)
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
            let axApp = AXUIElement.app(pid)
            let ids = targets.map { AXWindowResolver.windowID(for: $0) }
            // Without a captured order, the app's main window goes in front.
            let preferredFront = frontToBack.isEmpty
                ? axApp.axElement(kAXMainWindowAttribute)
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
                axApp.axSet(kAXMainWindowAttribute, pinnedFront)
                axApp.axSet(kAXFocusedWindowAttribute, pinnedFront)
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
        guard window.axBool(kAXMinimizedAttribute) != false else { return }
        window.axSet(kAXMinimizedAttribute, kCFBooleanFalse)
        guard window.axBool(kAXMinimizedAttribute) == true else { return }
        window.axSet(kAXMinimizedAttribute, kCFBooleanFalse)
    }

    /// Cycles the app's windows on the current Space like ⌘` by raising the
    /// rearmost one in the WindowServer's real z-order.
    private static func cycleWindows(pid: pid_t, windows: [AXUIElement]) {
        let candidates = cycleCandidates(pid: pid, windows: windows)
        // Fewer only when a window closed between press and release.
        guard candidates.count > 1, let rearWindow = candidates.last else { return }

        rearWindow.axPerform(kAXRaiseAction)
        // Runs on main, so don't wait out the AX default on a hung app.
        let app = AXUIElement.app(pid)
        app.axSet(kAXFocusedWindowAttribute, rearWindow)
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
        NSScreen.screens.contains {
            DockClickSupport.dockStripContains(point, screenFrame: NSScreen.flipped($0.frame),
                                               visibleFrame: NSScreen.flipped($0.visibleFrame))
        }
    }

    // MARK: - Dock hit test

    /// Resolves the Dock icon a click landed on by matching along the Dock's
    /// long axis only (AX frames are shifted on the short axis). The tile index
    /// picks the process for apps that run as several.
    private func dockApplication(at point: CGPoint) -> NSRunningApplication? {
        guard let dockPID = dockProcessID() else { return nil }
        let dockElement = AXUIElement.app(dockPID)
        guard let children = dockElement.axElements(kAXChildrenAttribute) else { return nil }

        for child in children where child.axRole == "AXList" {
            guard let items = child.axElements(kAXChildrenAttribute),
                  let listFrame = child.axFrame
            else { continue }
            let horizontal = listFrame.width >= listFrame.height
            for (index, item) in items.enumerated() {
                guard let frame = item.axFrame else { continue }
                let hit = horizontal
                    ? (point.x >= frame.minX && point.x <= frame.maxX)
                    : (point.y >= frame.minY && point.y <= frame.maxY)
                guard hit, let url = item.axURL(kAXURLAttribute) else { continue }
                return DockTileResolver.application(forTileAt: index,
                                                    in: items,
                                                    bundlePath: url.standardizedFileURL.path)
            }
        }
        return nil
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

    // MARK: - Windows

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
        // Runs inside the tap against a possibly hung app: keep the timeout short.
        let appElement = AXUIElement.app(pid, timeout: timeout)
        var unminimized: [AXUIElement] = []
        var minimized: [AXUIElement] = []
        var hasFullscreen = false
        for window in appElement.axWindows {
            window.axTimeout(timeout)
            // Role must be a real window: Finder also lists the desktop here
            // (an AXScrollArea) and it would otherwise count as a window.
            guard window.axRole == kAXWindowRole else { continue }
            // An unreadable minimized state counts as not minimized, so the
            // window never drops out of both lists (#200).
            let isWindowMinimized = window.axBool(kAXMinimizedAttribute) ?? false
            if isWindowMinimized {
                // No subrole check: macOS flips a minimized window's subrole
                // from AXStandardWindow to AXDialog.
                minimized.append(window)
                continue
            }
            if window.axBool("AXFullScreen") == true {
                hasFullscreen = true
                continue
            }
            if let subroleString = window.axString(kAXSubroleAttribute),
               subroleString != "AXStandardWindow" {
                continue
            }
            unminimized.append(window)
        }
        return (unminimized, minimized, hasFullscreen)
    }
}
