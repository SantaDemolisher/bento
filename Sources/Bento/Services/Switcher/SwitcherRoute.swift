// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics

/// Who owns the keyboard: everything the tap thread needs to route an event
/// without touching the main thread. AppSwitcher changes it only under a lock.
struct SwitcherRoute {
    var shortcuts = SwitcherShortcuts()
    var canStart = false
    /// A shortcut field is listening, so every key has to reach it.
    var isCapturing = false
    var yieldsToFullscreen = false
    var isRecoveringTap = false
    var sessionIsOpen = false
    /// A released window gesture stays owned until its activation hands off to the next press.
    var quickCommit: UInt64?
    /// Presses whose window list is still being assembled, oldest first.
    private(set) var starts: [SwitcherPendingSessionStart] = []
    private(set) var generation: UInt64 = 0
    var replays = SwitcherSecureInputReplayState()

    var firstStart: SwitcherPendingSessionStart? { starts.first }
    var hasInteractiveSession: Bool { sessionIsOpen && quickCommit == nil }
    var isWaiting: Bool { !starts.isEmpty || replays.hasPending }
    var passesEverything: Bool { isCapturing || yieldsToFullscreen || isRecoveringTap }
    /// Other keyboard filters must yield during enumeration as well as an open session.
    var ownsKeyboard: Bool {
        !isCapturing && !isRecoveringTap && (hasInteractiveSession || canStart && isWaiting)
    }

    mutating func dropStarts() { starts = [] }

    mutating func abandon() {
        starts = []
        replays.invalidate()
    }

    /// Follows the held modifiers of the newest press. True when a replayed
    /// press was released, which ends it.
    mutating func observe(_ flags: CGEventFlags) -> Bool {
        guard let last = starts.indices.last, !starts[last].shortcut.requiredModifiersHeld(in: flags)
        else { return false }
        if starts[last].cancelsReleasedReplay {
            // The next typed key is invisible to the tap after modifier-up.
            abandon()
            return true
        }
        // A quick flick still commits once enumeration finishes,
        // but can never flash a panel after the key was released.
        starts[last].commitWhenReady = true
        return false
    }

    /// The window scan can hand the keyboard back while the tap is matching
    /// a shortcut, so ownership is checked under the lock that claims the
    /// press. Nil lets the key through; a generation asks for its session.
    mutating func claim(_ match: SwitcherShortcuts.Match?, isEscape: Bool = false, isReplay: Bool = false,
                        opensWindows: (SwitcherSessionScope) -> Bool, hasLanded: (SwitcherItem) -> Bool)
        -> (decision: SwitcherPendingKeyDecision, generation: UInt64?)? {
        guard canStart, !isCapturing, !yieldsToFullscreen else { return nil }
        let decision = SwitcherPendingKeyDecision(
            sessionIsActive: hasInteractiveSession, hasPendingStart: firstStart != nil,
            commitWhenReady: starts.last?.commitWhenReady ?? false, matchesShortcut: match != nil, isEscape: isEscape)
        if decision == .cancelAndSwallow {
            if let target = firstStart?.activatingWindow {
                // The activation has already started.
                if !isEscape, starts.count == 1, hasLanded(target) { return nil }
                starts.removeSubrange(1...)
                replays.invalidate()
                return (.swallow, nil)
            }
            abandon()
        }
        guard decision == .routeShortcut else { return (decision, nil) }
        guard let match else { return nil }
        if let last = starts.indices.last, !starts[last].commitWhenReady {
            if starts[last].scope == match.scope {
                let steps = starts[last].additionalNavigation + (match.reversed ? -1 : 1)
                starts[last].additionalNavigation = max(-64, min(64, steps))
            }
            return (.swallow, nil)
        }
        generation &+= 1
        let start = SwitcherPendingSessionStart(generation: generation, shortcut: match.shortcut, scope: match.scope,
                                                reversed: match.reversed, isSecureInputReplay: isReplay)
        if let previous = starts.last, !previous.isSecureInputReplay, !isReplay,
           opensWindows(previous.scope), opensWindows(match.scope) {
            // The previous modifier-up finished a gesture. Its commit supplies the next source.
            starts.append(start)
            return (.routeShortcut, nil)
        }
        starts = [start]
        return (.routeShortcut, generation)
    }

    /// Hands the oldest press to a session, or keeps it owned while a released
    /// window gesture activates.
    mutating func openSession(generation: UInt64, heldModifiers: () -> CGEventFlags,
                              opensWindows: (SwitcherSessionScope) -> Bool) -> SwitcherPendingSessionStart? {
        guard !yieldsToFullscreen, var start = firstStart, start.generation == generation else { return nil }
        start.reconcileReplayedModifiers(heldModifiers())
        if start.commitWhenReady, !start.isSecureInputReplay, opensWindows(start.scope) {
            quickCommit = generation
        } else {
            starts.removeFirst()
        }
        sessionIsOpen = true
        return start
    }

    /// Marks a replayed press as waiting for a window list. True when its
    /// modifiers were released by then.
    mutating func awaitWindowSelection(generation: UInt64, heldModifiers: CGEventFlags) -> Bool {
        guard firstStart?.generation == generation else { return false }
        starts[0].awaitsWindowSelection = true
        starts[0].reconcileReplayedModifiers(heldModifiers)
        return starts[0].commitWhenReady
    }

    /// False when the press was dropped before its target could be activated.
    mutating func beginQuickActivation(of item: SwitcherItem) -> Bool {
        guard let quickCommit else { return true }
        guard firstStart?.generation == quickCommit else { return false }
        starts[0].activatingWindow = item
        return true
    }

    /// A released gesture whose window is gone ends, with the presses that waited for its target.
    mutating func dropQuickCommit() {
        guard let quickCommit else { return }
        self.quickCommit = nil
        if firstStart?.generation == quickCommit { starts = [] }
    }

    /// The press waiting behind the one that just activated.
    mutating func finishQuickCommit(_ generation: UInt64) -> SwitcherPendingSessionStart? {
        guard quickCommit == generation else { return nil }
        quickCommit = nil
        guard firstStart?.generation == generation else { return nil }
        starts.removeFirst()
        return firstStart
    }
}
