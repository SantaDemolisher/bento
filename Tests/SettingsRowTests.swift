// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Rows of the Settings pages as VoiceOver finds them, drawn without a window.
enum SettingsRowTests {
    @MainActor private struct Drawn {
        let host: NSView

        init(_ view: some View) {
            host = NSHostingView(rootView: view.frame(width: 420))
            host.frame.size = CGSize(width: 420, height: 120)
            settle()
        }

        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
        }

        /// SwiftUI's nodes answer these selectors without declaring the protocol.
        var elements: [AnyObject] {
            func below(_ element: AnyObject) -> [AnyObject] {
                [element] + (element.accessibilityChildren?() ?? []).flatMap { below($0 as AnyObject) }
            }
            return below(host)
        }

        static func texts(_ element: AnyObject) -> [String] {
            ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap {
                let selector = NSSelectorFromString($0)
                guard let element = element as? NSObject, element.responds(to: selector) else { return nil }
                return element.perform(selector)?.takeUnretainedValue() as? String
            }
        }

        var texts: [String] { elements.flatMap(Self.texts) }
    }

    @MainActor static func run(_ suite: TestSuite) {
        _ = NSApplication.shared
        // SwiftUI builds its accessibility tree lazily.
        let attribute = "AXEnhancedUserInterface"
        let setter = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        NSApp.perform(setter, with: true, with: attribute)
        let defaults = UserDefaults.standard
        let registered = defaults.volatileDomain(forName: UserDefaults.registrationDomain)
        defaults.register(defaults: Defaults.registeredDefaults)
        defer {
            NSApp.perform(setter, with: false, with: attribute)
            defaults.setVolatileDomain(registered, forName: UserDefaults.registrationDomain)
        }

        let delay = Drawn(SliderRow("Delay", .constant(1500), in: 100...3000, step: 50, unit: " ms")).texts
        suite.expect(delay.contains("1500 ms"), "a slider's value is written without grouping: \(delay)")

        let fans = Drawn(FanControlPanelSwitch()).texts
        suite.expect(fans.contains(FeatureStrings.fanControl(L10n.shared.language).showInPanel),
                     "the Fan Control switch says it shows the fans in the panel: \(fans)")

        alertLimits(suite, defaults)
        wheels(suite, defaults)
    }

    @MainActor private static func alertLimits(_ suite: TestSuite, _ defaults: UserDefaults) {
        for alert in MonitorAlert.all(FeatureStrings.monitorAlerts(L10n.shared.language)) {
            let key = alert.limit?.key ?? alert.key
            defer { defaults.removeObject(forKey: key) }
            guard let limit = alert.limit else {
                defaults.set(true, forKey: key)
                _ = Drawn(MonitorAlertRow(alert: alert, compact: false, unit: .celsius) {})
                suite.expect(defaults.bool(forKey: key), "\(alert.title) has no limit to correct")
                continue
            }
            for compact in [false, true] {
                defaults.set(1000, forKey: key)
                let row = Drawn(MonitorAlertRow(alert: alert, compact: compact, unit: .celsius) {})
                row.settle()
                suite.expect(limit.range.contains(defaults.integer(forKey: key))
                             && !row.texts.contains { $0.contains("1000") },
                             "an impossible limit for \(alert.title) is corrected while its options are closed"
                             + (compact ? " in the panel" : ""))
            }
        }
    }

    @MainActor private static func wheels(_ suite: TestSuite, _ defaults: UserDefaults) {
        let strings = FeatureStrings.shortcuts(L10n.shared.language)
        let manage = FeatureStrings.radialMenu(L10n.shared.language).manageButton
        defer {
            defaults.removeObject(forKey: DefaultsKey.radialMenuProfiles)
            for key in GlobalShortcutRole.radialMenu.requiredEnableKeys { defaults.removeObject(forKey: key) }
        }
        for key in GlobalShortcutRole.radialMenu.requiredEnableKeys { defaults.set(true, forKey: key) }
        let shortcut = GlobalShortcut(keyCode: 40, modifiers: [.control, .option, .command])
        var profile = RadialMenuSupport.decodeProfiles(nil, defaults: defaults)[0]
        for (stored, shown) in [(shortcut.storageValue, shortcut.displayString), ("", L10n.shared.s.shortcutNone)] {
            profile.shortcut = stored
            defaults.set(RadialMenuSupport.encodeProfiles([profile]), forKey: DefaultsKey.radialMenuProfiles)
            let row = Drawn(WheelShortcutsRow())
            let state = stored.isEmpty ? strings.inactive : strings.active
            suite.expect(row.texts.contains(shown) && row.texts.contains(state),
                         "the wheels' row lists the shortcuts saved in their profiles, \(shown): \(row.texts)")
            let router = SettingsRouter.shared
            router.page = .general
            let button = row.elements.first {
                $0.accessibilityRole?() == .button && Drawn.texts($0).contains(manage)
            }
            _ = button?.accessibilityPerformPress?()
            suite.expect(router.destination == AppFeature.radialMenu.settingsDestination
                         && router.sidebarFeature == .radialMenu, "the wheels' row opens the wheels' own page")
        }
        for key in GlobalShortcutRole.radialMenu.requiredEnableKeys { defaults.set(false, forKey: key) }
        profile.shortcut = shortcut.storageValue
        defaults.set(RadialMenuSupport.encodeProfiles([profile]), forKey: DefaultsKey.radialMenuProfiles)
        suite.expect(!ShortcutsSettings.Row.wheels.isActive,
                     "the wheels' shortcuts are inactive while the wheels are off")
    }
}
