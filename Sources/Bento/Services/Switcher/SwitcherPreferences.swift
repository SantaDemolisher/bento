// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The switcher's saved settings, read when asked. An unknown or missing
/// stored value resolves to the behavior the app shipped with.
struct SwitcherPreferences {
    static var current = SwitcherPreferences()

    var defaults = UserDefaults.standard

    var isAvailable: Bool { AppFeature.switcher.isAvailable(in: defaults) }
    var isEnabled: Bool { defaults.bool(forKey: DefaultsKey.switcherEnabled) }
    var takesOverSystemShortcuts: Bool { defaults.bool(forKey: DefaultsKey.switcherTakeOverSystemShortcuts) }
    var currentSpaceOnly: Bool { defaults.bool(forKey: DefaultsKey.switcherCurrentSpaceOnly) }
    var currentDisplayOnly: Bool { defaults.bool(forKey: DefaultsKey.switcherCurrentDisplayOnly) }
    var showsFullscreenWindows: Bool {
        defaults.object(forKey: DefaultsKey.switcherShowFullscreenWindows) as? Bool ?? true
    }
    var treatsHiddenAppsLikeMinimized: Bool {
        defaults.bool(forKey: DefaultsKey.switcherTreatHiddenAppsLikeMinimized)
    }
    var minimizedPlacement: WindowSwitchMinimizedPlacement {
        defaults.string(forKey: DefaultsKey.switcherMinimizedPlacement).flatMap(WindowSwitchMinimizedPlacement.init)
            ?? .normal
    }
    var windowlessApps: SwitcherWindowlessApps {
        .mode(storedValue: defaults.string(forKey: DefaultsKey.switcherWindowlessApps),
              takeOverSystemShortcuts: takesOverSystemShortcuts)
    }
    var appRules: [String: SwitcherAppRule] {
        SwitcherAppRule.rules(storedValue: defaults.dictionary(forKey: DefaultsKey.switcherAppRules))
    }

    // MARK: Panel

    var appearanceDelayMilliseconds: Int {
        SwitcherSupport.sanitizedAppearanceDelay(
            milliseconds: defaults.integer(forKey: DefaultsKey.switcherAppearanceDelay))
    }
    var selectsInstantly: Bool { defaults.bool(forKey: DefaultsKey.switcherInstantSelection) }
    var ignoresHover: Bool { defaults.bool(forKey: DefaultsKey.switcherIgnoreHoverSelection) }
    var pinsSearch: Bool { defaults.bool(forKey: DefaultsKey.switcherSearchPinEnabled) }

    // MARK: Layout

    var mergesWindowsByApp: Bool { defaults.bool(forKey: DefaultsKey.switcherMergeTabs) }
    var simpleMode: Bool { defaults.bool(forKey: DefaultsKey.switcherSimpleMode) }
    var usesIconRow: Bool { simpleMode || defaults.bool(forKey: DefaultsKey.switcherIconRowMode) }
    var drawsMinimalPreviews: Bool { defaults.bool(forKey: DefaultsKey.minimalWindowPreviews) }
    var showsShortcutHints: Bool { defaults.bool(forKey: DefaultsKey.switcherShowShortcutHints) }
    var maxColumns: Int? {
        SwitcherSupport.sanitizedMaxColumns(defaults.integer(forKey: DefaultsKey.switcherMaxColumns))
    }
    var screenPlacement: SwitcherScreenPlacement {
        defaults.string(forKey: DefaultsKey.switcherScreenPlacement).flatMap(SwitcherScreenPlacement.init) ?? .fallback
    }

    /// The simple switcher follows the existing one-entry-per-app choice.
    func usesWindowRow(in scope: SwitcherSessionScope) -> Bool {
        simpleMode && (!mergesWindowsByApp || scope != .allApps)
    }

    /// Whether the main shortcut steps window by window instead of app by app.
    func usesIndividualWindows(in scope: SwitcherSessionScope) -> Bool {
        switch scope {
        case .allApps: return !mergesWindowsByApp && (simpleMode || !usesIconRow)
        case .allWindows: return true
        case .frontmostApp: return false
        }
    }
}
