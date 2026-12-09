// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine

/// Applies the user's light/dark choice to every window the app owns. Status bar windows ignore
/// the app override, so the menu bar item keeps following the menu bar.
final class AppAppearanceController: ObservableObject {
    static let shared = AppAppearanceController()

    @Published var appearance: AppAppearance {
        didSet {
            guard appearance != oldValue else { return }
            UserDefaults.standard.set(appearance.rawValue, forKey: DefaultsKey.appearance)
            apply()
        }
    }

    @Published var liquidGlassEnabled: Bool {
        didSet {
            guard liquidGlassEnabled != oldValue else { return }
            UserDefaults.standard.set(liquidGlassEnabled, forKey: DefaultsKey.liquidGlassEnabled)
        }
    }

    @Published var notchLiquidGlassEnabled: Bool {
        didSet {
            guard notchLiquidGlassEnabled != oldValue else { return }
            UserDefaults.standard.set(notchLiquidGlassEnabled, forKey: DefaultsKey.notchLiquidGlassEnabled)
        }
    }

    private init() {
        appearance = AppAppearance.sanitized(
            UserDefaults.standard.string(forKey: DefaultsKey.appearance)
        )
        liquidGlassEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.liquidGlassEnabled)
        notchLiquidGlassEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.notchLiquidGlassEnabled)
    }

    /// The popover takes its appearance from the status bar window, so it is told separately.
    private weak var panel: NSPopover?

    /// Called once at launch, before any window exists, and again on every
    /// change from Settings.
    func apply() {
        NSApp.appearance = nsAppearance
        panel?.appearance = nsAppearance
    }

    /// Registers the menu bar panel so it follows the choice too.
    func follow(panel popover: NSPopover) {
        panel = popover
        popover.appearance = nsAppearance
    }

    private var nsAppearance: NSAppearance? {
        switch appearance {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
