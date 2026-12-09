// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct SystemShortcutTransition: Equatable {
    let suppress: Set<Int32>
    let restore: Set<Int32>
}

/// Pure rules behind `SystemShortcutTakeover`.
enum SystemShortcutTakeoverSupport {
    /// Recovery runs before a replacement handler exists, so it must never
    /// disable a key, including an owned key the system has re-enabled.
    static func recoveryTransition(from current: Set<Int32>, keeping desired: Set<Int32>)
        -> SystemShortcutTransition {
        SystemShortcutTransition(suppress: [], restore: current.subtracting(desired))
    }

    static func transition(from current: Set<Int32>, to desired: Set<Int32>,
                           currentlyEnabled: Set<Int32>) -> SystemShortcutTransition {
        SystemShortcutTransition(suppress: desired.intersection(currentlyEnabled),
                                 restore: current.subtracting(desired))
    }

    /// The marker is written before each disable and after each change. A
    /// refused enable keeps its id in the marker, so it is retried later.
    static func apply(_ transition: SystemShortcutTransition, owned: Set<Int32>,
                      setEnabled: (Int32, Bool) -> Bool,
                      persist: (Set<Int32>) -> Bool) -> Set<Int32> {
        var next = owned
        for id in transition.suppress {
            let newlyOwned = next.insert(id).inserted
            if newlyOwned, !persist(next) {
                next.remove(id)
                _ = persist(next)
                continue
            }
            if !setEnabled(id, false), newlyOwned {
                next.remove(id)
                _ = persist(next)
            }
        }
        for id in transition.restore where setEnabled(id, true) {
            next.remove(id)
            _ = persist(next)
        }
        return next
    }

    /// Live ids whose combination equals `shortcut` exactly. `enabled` is
    /// ignored on purpose: `apply` decides what to touch from the live state.
    static func ids(matching shortcut: GlobalShortcut, in entries: [LiveSystemShortcut]) -> Set<Int32> {
        Set(entries.filter { $0.matches(shortcut) }.map(\.id))
    }

    /// What every source wants, together.
    static func union(of wanted: [String: Set<Int32>]) -> Set<Int32> {
        wanted.values.reduce(into: Set<Int32>()) { $0.formUnion($1) }
    }

    /// Folds the switcher's old marker into the shared one.
    static func migratedMarker(old: [Int]?, new: [Int]?) -> Set<Int32> {
        Set(((old ?? []) + (new ?? [])).compactMap { Int32(exactly: $0) })
    }
}

/// What the recorder does with a combination that passed every Bento check.
enum RecorderTakeOverDecision: Equatable {
    /// `clearTakeOver` drops a stale take-over once macOS no longer answers.
    case save(clearTakeOver: Bool)
    /// macOS answers this combination and the user has not agreed to take it.
    case offer
}

extension SystemShortcutTakeoverSupport {
    /// Whether macOS would answer this combination if Bento were not holding
    /// it: held ids count even though the live table reports them disabled.
    static func conflictsWithMacOS(_ shortcut: GlobalShortcut,
                                   liveEntries: [LiveSystemShortcut]?,
                                   symbolicHotKeys: @autoclosure () -> [String: Any]?,
                                   held: Set<Int32>,
                                   role: GlobalShortcutRole? = nil) -> Bool {
        if GlobalShortcut.conflictsWithSystemShortcut(shortcut,
                                                      liveEntries: liveEntries,
                                                      symbolicHotKeys: symbolicHotKeys(),
                                                      role: role) {
            return true
        }
        // A role's own permitted ids are never in its way.
        guard let liveEntries else { return false }
        let permitted = role?.permittedSystemShortcutIDs ?? []
        return !ids(matching: shortcut, in: liveEntries).subtracting(permitted).isDisjoint(with: held)
    }

    static func recorderDecision(shortcut: GlobalShortcut,
                                 conflictsWithMacOS: Bool,
                                 takenOver: Bool,
                                 current: GlobalShortcut?) -> RecorderTakeOverDecision {
        guard conflictsWithMacOS else { return .save(clearTakeOver: true) }
        if takenOver, current == shortcut { return .save(clearTakeOver: false) }
        return .offer
    }
}
