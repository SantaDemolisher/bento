// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Carbon.HIToolbox
@testable import Bento

/// Taking a macOS shortcut over, giving it back, and never losing one on the way.
enum SystemShortcutTakeoverTests {
    private typealias Support = SystemShortcutTakeoverSupport

    static func run(_ suite: TestSuite) {
        ownershipChecks(suite)
        applyChecks(suite)
        recorderChecks(suite)
    }

    private static func ownershipChecks(_ suite: TestSuite) {
        for (from, to, enabled, suppress, restore, name) in [
            ([], [1, 2, 30], [1, 30], [1, 30], [], "only enabled ids are switched off"),
            ([1, 30], [], [], [], [1, 30], "quitting hands back every key any feature took over"),
            // `apply` keeps a refused id in the marker, so every later transition
            // asks for it again, also in the next process.
            ([28], [1], [1], [1], [28], "an id whose give-back failed is retried while another is taken over"),
            ([], [], [1, 28], [], [], "an id given back is never switched on again"),
            // Launch recovery records the ids it kept as the switcher's own, so a
            // claim with no opt-in asks for those too.
            ([1, 2], Support.union(of: ["switcher": [1, 2]]), [], [], [],
             "a claim with no opt-in leaves recovery's ids alone"),
        ] as [(Set<Int32>, Set<Int32>, Set<Int32>, Set<Int32>, Set<Int32>, String)] {
            suite.expect(Support.transition(from: from, to: to, currentlyEnabled: enabled)
                            == SystemShortcutTransition(suppress: suppress, restore: restore), name)
        }
        suite.expect(Support.union(of: ["switcher": [1, 2], "screenshotShortcut": [30], "shelf": []]) == [1, 2, 30]
                        && Support.union(of: [:]).isEmpty, "what every source wants applies together")
        for (old, new, marker) in [([27, 28], [30], [27, 28, 30]), (nil, nil, []), ([99_999_999_999], nil, [])]
            as [([Int]?, [Int]?, Set<Int32>)] {
            suite.expect(Support.migratedMarker(old: old, new: new) == marker,
                         "the old marker folds into the shared one: \(marker)")
        }
        // Issue #1357's contract.
        suite.expect(Support.recoveryTransition(from: [27, 28, 220], keeping: [])
                        == SystemShortcutTransition(suppress: [], restore: [27, 28, 220]),
                     "launch gives back a marker left by an earlier build even with the switcher off")
        let combination = GlobalShortcut(keyCode: 21, modifiers: [.command, .shift]),
            spotlight = GlobalShortcut(keyCode: 49, modifiers: [.command])
        // The two screenshot rows share Shift-Command on different keys; a disabled row still counts.
        let live = [LiveSystemShortcut(id: 28, shortcut: GlobalShortcut(keyCode: 20, modifiers: [.command, .shift]),
                                       enabled: true),
                    LiveSystemShortcut(id: 30, shortcut: combination, enabled: true),
                    LiveSystemShortcut(id: 64, shortcut: spotlight, enabled: false)]
        for (shortcut, ids) in [(combination, [30]), (spotlight, [64]),
                                (.screenshotDefault, [])] as [(GlobalShortcut, Set<Int32>)] {
            suite.expect(Support.ids(matching: shortcut, in: live) == ids,
                         "a claim maps to exactly the live ids \(ids)")
        }
    }

    /// The marker must be on disk before a key is switched off, a refused
    /// disable must take the key back out, and a refused enable must leave it
    /// in for the retry.
    private static func applyChecks(_ suite: TestSuite) {
        var enabled: Set<Int32> = [], refused: Set<Int32> = [], writes: [Int32] = [], markers: [Set<Int32>] = []
        var canPersist = true
        func apply(_ transition: SystemShortcutTransition, owned: Set<Int32>) -> Set<Int32> {
            writes = []
            return Support.apply(transition, owned: owned, setEnabled: { id, isOn in
                writes.append(id)
                suite.expect(isOn || markers.last?.contains(id) == true,
                             "ownership of \(id) is on disk before it is switched off")
                guard !refused.contains(id) else { return false }
                if isOn { enabled.insert(id) } else { enabled.remove(id) }
                return true
            }, persist: { if canPersist { markers.append($0) }; return canPersist })
        }
        for (marker, keep, owned, written, name) in [
            ([], [1, 2, 27, 220], [], [], "a clean launch leaves shortcuts working until the tap is live"),
            ([27, 28, 220], [1, 27, 220], [27, 220], [28],
             "crash recovery gives back stale keys and toggles nothing else"),
            // Another feature can have claimed before recovery runs.
            ([1, 28, 30], Support.union(of: ["switcher": [1], "keepAwakeShortcut": [30]]), [1, 30], [28],
             "it keeps every source's ids"),
        ] as [(Set<Int32>, Set<Int32>, Set<Int32>, [Int32], String)] {
            let left = apply(Support.recoveryTransition(from: marker, keeping: keep), owned: marker)
            suite.expect(left == owned && writes == written, name)
        }
        enabled = [1, 27]
        canPersist = false
        suite.expect(apply(.init(suppress: [1], restore: []), owned: []).isEmpty && enabled == [1, 27],
                     "without a marker on disk the shortcut stays enabled")
        canPersist = true
        markers = []
        refused = [27]
        suite.expect(apply(.init(suppress: [1, 27], restore: []), owned: []) == [1] && enabled == [27]
                        && markers.last == [1]
                        && markers.contains { $0.contains(27) },
                            "a refused disable rolls the key back out of the marker")
        refused = [1]
        suite.expect(apply(.init(suppress: [], restore: [1]), owned: [1]) == [1] && enabled == [27],
                     "a refused enable keeps the key in the marker for a retry")
        refused = []
        suite.expect(apply(.init(suppress: [], restore: [1]), owned: [1]).isEmpty && enabled == [1, 27],
                     "the retry finishes the give-back")
    }

    private static func recorderChecks(_ suite: TestSuite) {
        let area = GlobalShortcut(keyCode: 21, modifiers: [.command, .shift]),
            screen = GlobalShortcut(keyCode: 20, modifiers: [.command, .shift])
        let tab = GlobalShortcut(keyCode: 48, modifiers: [.command]),
            spotlight = GlobalShortcut(keyCode: 49, modifiers: [.command])
        // A key already taken over is switched off in the live table, so the table alone calls it free.
        let live = [LiveSystemShortcut(id: 30, shortcut: area, enabled: false),
                    LiveSystemShortcut(id: 28, shortcut: screen, enabled: true),
                    LiveSystemShortcut(id: 1, shortcut: tab, enabled: false)]
        for (shortcut, held, role, conflicts) in [(area, [30], nil, true), (area, [1, 2], nil, false),
                                                  (screen, [], nil, true),
                                                  (tab, [1], .switcher, false), (tab, [1], nil, true)]
            as [(GlobalShortcut, Set<Int32>, GlobalShortcutRole?, Bool)] {
            suite.expect(Support.conflictsWithMacOS(shortcut, liveEntries: live, symbolicHotKeys: nil, held: held,
                                                    role: role) == conflicts,
                         "\(shortcut.storageValue) is macOS's while live or held, except to the switcher row holding "
                             + "it: \(conflicts)")
        }
        // Ask unless the user already agreed to exactly this key on this row, and
        // tidy the entry once the row moves to a key macOS does not want.
        for (shortcut, conflicts, taken, current, decision) in [
            (area, true, false, .screenshotDefault, .offer), (area, true, true, area, .save(clearTakeOver: false)),
            (spotlight, true, true, area, .offer), (area, true, true, nil, .offer),
            (.screenshotDefault, false, true, area, .save(clearTakeOver: true)),
        ] as [(GlobalShortcut, Bool, Bool, GlobalShortcut?, SystemShortcutRecorderDecision)] {
            suite.expect(Support.recorderDecision(shortcut: shortcut, conflictsWithMacOS: conflicts, takenOver: taken,
                                                  current: current)
                            == decision,
                                "recording \(shortcut.storageValue) over \(current?.storageValue ?? "nothing") is "
                                    + "\(decision)")
        }
        suite.expect(GlobalShortcutRole.allCases.filter { !$0.supportsTakeOver }
                        == [.switcher, .switcherWindow, .switcherAllWindows, .radialMenu],
                     "only rows whose key a feature claims may offer to take a macOS shortcut over")
    }
}
