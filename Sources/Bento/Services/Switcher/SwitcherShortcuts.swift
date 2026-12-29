// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// Carbon callbacks own input before their replay reaches the tap.
struct SwitcherSecureInputReplayState {
    private(set) var generation: UInt64 = 0
    private(set) var pendingCount = 0
    private(set) var shortcut: GlobalShortcut?
    var hasPending: Bool { pendingCount > 0 }

    mutating func enqueue(shortcut: GlobalShortcut) -> UInt64 {
        if !hasPending { self.shortcut = shortcut }
        pendingCount += 1
        return generation
    }

    func contains(_ generation: UInt64) -> Bool {
        self.generation == generation && hasPending
    }

    mutating func finish(_ generation: UInt64) {
        guard contains(generation) else { return }
        pendingCount -= 1
        if !hasPending { shortcut = nil }
    }

    mutating func invalidate() {
        generation &+= 1
        pendingCount = 0
        shortcut = nil
    }
}

/// A shortcut already owned while the window list is being assembled.
struct SwitcherPendingSessionStart {
    let generation: UInt64
    let shortcut: GlobalShortcut
    let scope: SwitcherSessionScope
    let reversed: Bool
    var additionalNavigation = 0
    var commitWhenReady = false
    var isSecureInputReplay = false
    var awaitsWindowSelection = false
    var activatingWindow: SwitcherItem?

    var cancelsReleasedReplay: Bool {
        isSecureInputReplay && (scope == .frontmostApp || awaitsWindowSelection)
    }

    mutating func observeModifiers(_ flags: CGEventFlags) {
        if !shortcut.requiredModifiersHeld(in: flags) { commitWhenReady = true }
    }

    /// Carbon is delivered on main, so modifier-up can reach the tap before
    /// its queued press creates this state.
    mutating func reconcileReplayedModifiers(_ flags: @autoclosure () -> CGEventFlags) {
        if isSecureInputReplay { observeModifiers(flags()) }
    }
}

/// The normal layout, only the frontmost app's windows, or individual windows across apps.
enum SwitcherSessionScope: Equatable {
    case allApps
    case frontmostApp
    case allWindows
}

/// WindowServer identifiers for the app and window switcher actions.
enum SwitcherNativeSymbolicHotKey: Int32, CaseIterable {
    case commandTab = 1
    case commandShiftTab = 2
    case nextWindow = 27
    case previousWindow = 220

    /// The ids the switcher ever asks the WindowServer about.
    static let ids = Set(allCases.map(\.rawValue))
}

/// The shortcuts that open the switcher.
struct SwitcherShortcuts: Equatable {
    var apps = GlobalShortcut.switcherDefault
    var windows = GlobalShortcut.switcherWindowDefault
    var allWindows: GlobalShortcut?

    static var saved: SwitcherShortcuts {
        let usesAllWindows = UserDefaults.standard.bool(forKey: DefaultsKey.switcherAllWindowsShortcutEnabled)
        return .init(apps: .saved(for: DefaultsKey.switcherShortcut, fallback: .switcherDefault),
                     windows: .saved(for: DefaultsKey.switcherWindowShortcut, fallback: .switcherWindowDefault),
                     allWindows: usesAllWindows ? .saved(for: DefaultsKey.switcherAllWindowsShortcut,
                                                         fallback: .switcherAllWindowsDefault) : nil)
    }

    /// Existing shortcuts win a conflicting imported preference.
    private var all: [GlobalShortcut] { [apps, windows] + (allWindows.map { [$0] } ?? []) }

    struct Match {
        let shortcut: GlobalShortcut
        let scope: SwitcherSessionScope
        let reversed: Bool
    }

    func match(_ event: CGEvent) -> Match? {
        for (shortcut, scope) in zip(all, [SwitcherSessionScope.allApps, .frontmostApp, .allWindows]) {
            if shortcut.matches(event: event, allowingExtraShift: true) {
                return Match(shortcut: shortcut, scope: scope, reversed: shortcut.isReversed(by: event))
            }
            // Layouts can need Shift just to type the character, so it means
            // backward only for a physical-key match.
            if scope == .frontmostApp, shortcut.matchesByCharacter(event: event) {
                return Match(shortcut: shortcut, scope: scope, reversed: false)
            }
        }
        return nil
    }

    // MARK: Taking over macOS's keys

    /// The raw ids the switcher wants switched off, resolved against the live
    /// table: the shared take-over speaks WindowServer ids, and reading the
    /// shortcut of each id from the table is what keeps a remapped key — or a
    /// neighbour such as the screenshot key — from being taken over by guess.
    /// The explicit takeover setting is the authority to change that shared
    /// state. Shortcut matching alone is never enough.
    func hotkeysToSuppress(takeOverSystemShortcuts: Bool, secureInputEnabled: Bool, exclusiveFullscreen: Bool = false,
                           liveEntries: [LiveSystemShortcut]) -> Set<Int32> {
        guard takeOverSystemShortcuts, !secureInputEnabled, !exclusiveFullscreen else { return [] }
        return Set(liveEntries.filter { entry in
            SwitcherNativeSymbolicHotKey.ids.contains(entry.id) && entry.matches(entry.shortcut)
                && all.contains { Self.owns($0, native: entry.shortcut) }
        }.map(\.id))
    }

    /// Mirrors the event tap's `allowingExtraShift` match: Shift reverses a
    /// shortcut that does not already require it, and WindowServer registers
    /// the forward and reverse directions as separate symbolic hotkeys.
    private static func owns(_ shortcut: GlobalShortcut, native: GlobalShortcut) -> Bool {
        let modifiers = shortcut.shiftIsNavigationModifier ? native.modifiers.subtracting(.shift) : native.modifiers
        return shortcut.keyCode == native.keyCode && shortcut.modifiers == modifiers
    }

    /// The Carbon stand-ins for every shortcut, both directions included.
    var secureInputHotKeys: [GlobalShortcut] {
        all.flatMap { shortcut in
            [shortcut] + (shortcut.shiftIsNavigationModifier
                ? [GlobalShortcut(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers.union(.shift))] : [])
        }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Every way to press Q or W while `shortcut` is held, for a session's guards.
    static func secureInputActions(
        for shortcut: GlobalShortcut, excluding registered: Set<GlobalShortcut> = [],
        keyLabel: (Int64, Bool, Bool) -> String? = {
            GlobalShortcut.layoutKeyLabel(for: $0, usesCommand: $1, usesShift: $2)
        }
    ) -> [GlobalShortcut] {
        var shortcuts: [GlobalShortcut] = []
        var actionKeysByLayout: [GlobalShortcutModifiers: [Int64]] = [:]
        for mask in 1...GlobalShortcutModifiers.validMask.rawValue {
            let modifiers = GlobalShortcutModifiers(rawValue: mask)
            guard modifiers.isSuperset(of: shortcut.modifiers) else { continue }
            // Control and Option do not select a different character table.
            let layout = modifiers.intersection([.command, .shift])
            let keys = actionKeysByLayout[layout] ?? (Int64(0)...127).filter { keyCode in
                if keyCode == USKeyPosition.q || keyCode == USKeyPosition.w { return true }
                let label = keyLabel(keyCode, layout.contains(.command), layout.contains(.shift))?.lowercased()
                return label == "q" || label == "w"
            }
            actionKeysByLayout[layout] = keys
            shortcuts += keys.map { GlobalShortcut(keyCode: $0, modifiers: modifiers) }
                .filter { !registered.contains($0) }
        }
        return shortcuts
    }

    /// All-or-nothing registration is shared by the triggers and the session
    /// guards. A partial set must never be presented as complete coverage.
    static func registerAll<Reference>(_ shortcuts: [GlobalShortcut],
                                       register: (GlobalShortcut, UInt32) -> Reference?,
                                       unregister: (Reference) -> Void)
        -> [UInt32: (ref: Reference, shortcut: GlobalShortcut)]? {
        var registrations: [UInt32: (ref: Reference, shortcut: GlobalShortcut)] = [:]
        for (id, shortcut) in zip(UInt32(1)..., shortcuts) {
            guard let ref = register(shortcut, id) else {
                for value in registrations.values { unregister(value.ref) }
                return nil
            }
            registrations[id] = (ref, shortcut)
        }
        return registrations
    }
}

extension GlobalShortcut {
    /// Shift steps backward unless the shortcut itself needs it.
    func isReversed(by event: CGEvent) -> Bool { shiftIsNavigationModifier && event.flags.contains(.maskShift) }
}

/// How a key arriving before the asynchronous window list is ready is owned.
enum SwitcherPendingKeyDecision: Equatable {
    case handleActiveSession
    case routeShortcut
    case swallow
    case cancelAndSwallow

    init(sessionIsActive: Bool, hasPendingStart: Bool, commitWhenReady: Bool, matchesShortcut: Bool,
         isEscape: Bool = false) {
        if sessionIsActive {
            self = .handleActiveSession
        } else if !hasPendingStart || matchesShortcut {
            self = .routeShortcut
        } else {
            self = isEscape || commitWhenReady ? .cancelAndSwallow : .swallow
        }
    }
}

/// What a letter typed with the panel open does. Anything else goes to search.
enum SwitcherLetterAction: Equatable {
    case closeWindow
    case quitApp
    case pinSearch

    /// W closes the highlighted window, Q quits its app, and, when
    /// `pinSearchEnabled`, S pins the search field open so it no longer needs
    /// the session's modifier held to stay on screen — that modifier is what
    /// turns some keys into special characters instead of plain letters,
    /// e.g. ⌥S types "ß".
    init?(typedCharacter: String?, keyCode: Int64, pinSearchEnabled: Bool) {
        let typed = Self.latinLetter(in: typedCharacter)
        // Layouts with no Latin letters of their own go by the key's position.
        let position: [Int64: Character] = [USKeyPosition.w: "w", USKeyPosition.q: "q", USKeyPosition.s: "s"]
        switch typed ?? position[keyCode] {
        case "w": self = .closeWindow
        case "q": self = .quitApp
        case "s" where pinSearchEnabled: self = .pinSearch
        default:
            // ⌥ turns S into "ß", and adding Caps Lock on top turns it into "Í"
            // instead — a real, differently-accented letter that folds to an
            // unrelated "i" rather than failing to fold at all, so the S case above
            // never sees it.
            guard pinSearchEnabled, keyCode == USKeyPosition.s,
                  typedCharacter?.unicodeScalars.contains(where: { !$0.isASCII }) == true else { return nil }
            self = .pinSearch
        }
    }

    /// The plain letter a keystroke typed, when it typed one.
    private static func latinLetter(in text: String?) -> Character? {
        // No locale: in Turkish a dotted I folds to a dotless one, which is
        // not ASCII, so the guard below would throw the keystroke away and
        // that letter would simply stop searching.
        guard let folded = text?.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil),
              folded.count == 1, let letter = folded.first, letter.isASCII, letter.isLetter else { return nil }
        return letter
    }
}

/// Key positions on the US keyboard.
private enum USKeyPosition {
    static let q: Int64 = 12
    static let w: Int64 = 13
    static let s: Int64 = 1
}

struct SwitcherScrollNavigation {
    static let gestureStep: Double = 30
    private var accumulated: Double = 0
    private var lastTimestamp: CGEventTimestamp?
    private var lastGesturePhaseTimestamp: CGEventTimestamp?
    private var wasMouseWheel: Bool?

    /// `direction` is Scroll Direction where it applies under the pointer.
    mutating func selectionDelta(for input: CGEvent, direction: ScrollDirectionPreferences? = nil) -> Int {
        guard input.getIntegerValueField(.eventSourceUserData) != ScrollWheelSupport.syntheticTag else {
            return 0
        }
        let traits = ScrollWheelEventTraits(
            isContinuous: input.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
            momentumPhase: input.getIntegerValueField(.scrollWheelEventMomentumPhase),
            scrollPhase: input.getIntegerValueField(.scrollWheelEventScrollPhase),
            scrollCount: input.getIntegerValueField(.scrollWheelEventScrollCount)
        )
        let phase = CGScrollPhase(rawValue: UInt32(truncatingIfNeeded: traits.scrollPhase))
        let isMouseWheel = ScrollWheelSupport.isMouseWheel(traits, secondsSinceLastGesturePhase:
            lastGesturePhaseTimestamp.map { Double(input.timestamp &- $0) / 1_000_000_000 })
        var event = input
        if isMouseWheel, let direction, direction.invertVertical || direction.invertHorizontal,
           let turned = input.copy() {
            ScrollWheelSupport.applyDirection(to: turned, isContinuous: traits.isContinuous,
                                              invertVertical: direction.invertVertical,
                                              invertHorizontal: direction.invertHorizontal,
                                              horizontalModifier: nil)
            event = turned
        }
        if traits.scrollPhase != 0 || traits.momentumPhase != 0 {
            lastGesturePhaseTimestamp = event.timestamp
        }
        // Wheel fractions survive pauses; only touch gestures have an idle timeout.
        if wasMouseWheel != isMouseWheel || phase == .began
            || (!isMouseWheel && lastTimestamp.map({ event.timestamp &- $0 > 250_000_000 }) == true) {
            accumulated = 0
        }
        wasMouseWheel = isMouseWheel
        lastTimestamp = event.timestamp
        guard traits.momentumPhase == 0,
              phase != .ended, phase != .cancelled else {
            accumulated = 0
            return 0
        }
        func movement(line: CGEventField, fixed: CGEventField, point: CGEventField) -> Double {
            guard isMouseWheel else { return event.getDoubleValueField(point) }
            let lines = event.getDoubleValueField(line)
            if lines != 0 { return lines }
            let fraction = event.getDoubleValueField(fixed)
            if fraction != 0 { return fraction }
            return traits.isContinuous ? event.getDoubleValueField(point) / ScrollWheelSupport.pointsPerLine : 0
        }
        let vertical = movement(line: .scrollWheelEventDeltaAxis1, fixed: .scrollWheelEventFixedPtDeltaAxis1,
                                point: .scrollWheelEventPointDeltaAxis1)
        let horizontal = movement(line: .scrollWheelEventDeltaAxis2, fixed: .scrollWheelEventFixedPtDeltaAxis2,
                                  point: .scrollWheelEventPointDeltaAxis2)
        let delta = abs(horizontal) > abs(vertical) ? horizontal : vertical
        guard delta.isFinite, delta != 0 else { return 0 }
        if accumulated * delta < 0 { accumulated = 0 }
        accumulated += delta
        let step = isMouseWheel ? 1 : Self.gestureStep
        guard abs(accumulated) >= step else { return 0 }
        // Each sample advances at most one item, without acceleration or momentum.
        accumulated = isMouseWheel ? accumulated.truncatingRemainder(dividingBy: step) : 0
        return delta < 0 ? 1 : -1
    }
}
