// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import CryptoKit
import Carbon.HIToolbox
@testable import Bento

/// What a clean install starts with, what travels in a settings backup, and
/// the one-time migrations of older settings.
enum RegisteredDefaultsTests {
    private static let Key = DefaultsKey
    private static let registered = Defaults.registeredDefaults

    static func run(_ suite: TestSuite) {
        valueChecks(suite)
        shortcutChecks(suite)
        backupChecks(suite)
        migrationChecks(suite)
        releaseChecks(suite)
    }

    private static func valueChecks(_ suite: TestSuite) {
        // The unit follows the region, so its value differs between Macs.
        let exported = SettingsBackupSupport.exportKeys().subtracting(AppFeature.availabilityDefaults.keys)
        let table = exported.union(registered.keys).sorted().map { key in
            let start = key == Key.temperatureUnit ? "by region" : registered[key].map { "\(type(of: $0)) \($0)" } ?? "none"
            return "\(key): \(start)\(exported.contains(key) ? ", travels" : "")"
        }
        let fingerprint = SHA256.hash(data: Data(table.joined(separator: "\n").utf8)).prefix(6)
            .map { String(format: "%02x", $0) }.joined()
        suite.expect(table.count == 932 && fingerprint == "3b3f6bce7456",
                     "a starting value or what a backup carries changed in SavedSettings.swift; "
                         + "if that is meant, write it down here: \(table.count) settings, \(fingerprint)")
        suite.expect(registered[Key.temperatureUnit] as? String == TemperatureUnit.localeDefault().rawValue,
                     "temperatures start in the unit of the Mac's region")
        for key in [Key.spacesOrderRestore, Key.spacesOrderRestartPending, Key.systemShortcutTakeOverKeys] {
            suite.expect(registered[key] == nil, "\(key) is state, so nothing is registered for it")
        }
        suite.expect((1..<100).contains(Defaults.defaultMixerHeadphonesDisconnectVolumePercent),
                     "the headphone disconnect default is a real reduction that can still be heard")
        suite.expect(Defaults.sanitizedMonitorAlertCooldown(2) == 2 && Defaults.sanitizedMonitorAlertCooldown(7) == 15,
                     "an unknown alert cooldown falls back to fifteen minutes")
        for (region, unit) in [("en_US", TemperatureUnit.fahrenheit), ("en_GB", .celsius), ("de_DE", .celsius)] {
            suite.expect(TemperatureUnit.localeDefault(Locale(identifier: region)) == unit, "\(region) reads \(unit)")
        }
    }

    private static func shortcutChecks(_ suite: TestSuite) {
        // A newer window layout action starts without a shortcut.
        for action in WindowLayoutAction.allCases {
            let start = action.defaultShortcut?.storageValue ?? WindowLayoutAction.clearedShortcutStorageValue
            suite.expect(registered[action.shortcutKey] as? String == start, "\(action) ships with \(start)")
        }
        let layout = WindowLayoutAction.allCases.compactMap { $0.defaultShortcut?.storageValue }
            + [GlobalShortcut.windowDirectionalDefault.storageValue]
        let global = GlobalShortcutRole.allCases.compactMap { registered[$0.storageKey] as? String }
        suite.expect(layout.count == 18 && global.count == GlobalShortcutRole.allCases.count,
                     "every role and every established window layout action ships with a shortcut")
        // The system refuses the second registration of a combination, so one
        // of two features sharing it would be dead on arrival.
        suite.expect(Set(layout + global).count == layout.count + global.count,
                     "no two features ship the same combination")
        suite.expect(GlobalShortcut(keyCode: Int64(kVK_ISO_Section), modifiers: [.control, .option, .command]).isValid,
                     "the extra ISO key (paragraph/caret above Tab) is recordable as a shortcut")
        let commandV = GlobalShortcut(keyCode: Int64(kVK_ANSI_V), modifiers: [.command])
        let commandC = GlobalShortcut(keyCode: Int64(kVK_ANSI_C), modifiers: [.command])
        for (shortcut, isPaste) in [(commandV, true), (.pastePlainDefault, false), (commandC, false)] {
            suite.expect(shortcut.isStandardPasteCommand == isPaste,
                         "only Command-V makes plain-text paste release its own hotkey, not \(shortcut.storageValue)")
        }
    }

    /// The settings after a round trip through a backup file.
    private static func restored(_ settings: [String: Any]) -> [String: Any] {
        let backup = SettingsBackupSupport.payload(appVersion: "test") { settings[$0] }
        let decoded = (try? JSONSerialization.data(withJSONObject: backup))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        return decoded.flatMap { SettingsBackupSupport.sanitizedSettings(from: $0) } ?? [:]
    }

    private static func backupChecks(_ suite: TestSuite) {
        for value in ["true", 1, [true]] as [Any] {
            suite.expect(!SettingsBackupSupport.valueLooksRight(Key.switcherIgnoreHoverSelection, value),
                         "a backup cannot switch hover selection off with \(value)")
        }
        suite.expect(SettingsBackupSupport.keysToClear(whenImporting: [:]).contains(Key.switcherIgnoreHoverSelection),
                     "a backup from before the choice existed restores its default")
        for enabled in [false, true] {
            let settings: [String: Any] = [
                Key.dockPreviewCurrentSpaceOnly: enabled, Key.switcherCurrentSpaceOnly: !enabled,
                Key.switcherInstantSelection: enabled, Key.switcherIgnoreHoverSelection: enabled,
                Key.brightnessControlEnabled: enabled, Key.brightnessKeysEnabled: enabled,
                    Key.brightnessOSDEnabled: enabled,
                Key.displayBrightnessShortcutsEnabled: enabled, Key.keyboardBrightnessShortcutsEnabled: enabled,
                Key.displayBrightnessDecreaseShortcut: "control+command:27",
                    Key.displayBrightnessIncreaseShortcut: "control+command:24",
                Key.keyboardBrightnessDecreaseShortcut: "control+command:27",
                    Key.keyboardBrightnessIncreaseShortcut: "control+command:24",
            ]
            let result = restored(settings)
            for (key, value) in settings {
                suite.expect(result[key] as? NSObject == value as? NSObject, "\(key) survives a backup at \(value)")
            }
        }
        suite.expect(!SettingsBackupSupport.valueLooksRight(Key.notchScratchpadControlHidden, "true"),
                     "an imported migration marker must be a boolean")
    }

    private static func migrationChecks(_ suite: TestSuite) {
        let domain = "com.sachinmitra.bento.tests.migrations"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }

        for (order, migrated) in [(nil, nil),
                                  ("quickLauncher,cleaner,homebrew", "screenshot,quickLauncher,cleaner,homebrew"),
                                  ("homebrew,screenshot,cleaner", "homebrew,screenshot,cleaner")] as [(String?,
                                          String?)] {
            defaults.set(order, forKey: Key.panelUtilityOrder)
            Defaults.migrateUtilityOrderForScreenshot(in: defaults)
            suite.expect(defaults.string(forKey: Key.panelUtilityOrder) == migrated,
                         "the screenshot utility goes first unless the order already has it: \(order ?? "none")")
        }

        // Both DDC rechecks reopen the cached verdicts once and keep the manual choices.
        for pairedRecheckCompleted in [false, true] {
            defaults.set(pairedRecheckCompleted, forKey: Key.brightnessDDCWriteOnlyPathsRechecked)
            for (marker, recheck) in [(Key.brightnessDDCReadChecksumRechecked,
                                       Defaults.recheckBrightnessDDCWriteOnlyPaths),
                                      (Key.brightnessDDCHDMIConverterRechecked,
                                       Defaults.recheckBrightnessDDCHDMIConverterPaths)] {
                defaults.removeObject(forKey: marker)
                defaults.set(["display|port"], forKey: Key.brightnessDDCWriteOnlyPaths)
                defaults.set(["manual|port"], forKey: Key.brightnessForcedSoftwarePaths)
                defaults.set(["display|port"], forKey: Key.brightnessExtendedDimmingPaths)
                recheck(defaults)
                suite.expect(defaults.object(forKey: Key.brightnessDDCWriteOnlyPaths) == nil
                                && defaults.bool(forKey: marker),
                             "\(marker) probes a display cached as write-only again")
                suite.expect(defaults.stringArray(forKey: Key.brightnessForcedSoftwarePaths) == ["manual|port"]
                                && defaults.stringArray(forKey: Key.brightnessExtendedDimmingPaths) == ["display|port"],
                             "\(marker) keeps manual dimming choices")
                defaults.set(["display|port"], forKey: Key.brightnessDDCWriteOnlyPaths)
                recheck(defaults)
                suite.expect(defaults.stringArray(forKey: Key.brightnessDDCWriteOnlyPaths) == ["display|port"],
                             "\(marker) runs once and keeps later write-only verdicts")
            }
            suite.expect(defaults.bool(forKey: Key.brightnessDDCWriteOnlyPathsRechecked),
                         "the paired recheck is marked done too")
        }
        suite.expect(BrightnessSupport.shouldProbe(pathKey: "display|port", rememberedPaths: [])
                        && !BrightnessSupport.shouldProbe(pathKey: "display|port", rememberedPaths: ["display|port"]),
                     "a remembered write-only path is not probed")

        for (control, marker, hide) in [
            ("scratchpad", Key.notchScratchpadControlHidden, Defaults.hideScratchpadControlOnce),
            ("keyboardLight", Key.notchKeyboardLightControlHidden, Defaults.hideKeyboardLightControlOnce)] {
            defaults.removeObject(forKey: marker)
            defaults.removeObject(forKey: Key.notchHiddenControls)
            hide(defaults)
            suite.expect(defaults.object(forKey: Key.notchHiddenControls) == nil && defaults.bool(forKey: marker),
                         "a setup that never customized the controls keeps the registered default for \(control)")
            defaults.removeObject(forKey: marker)
            defaults.set("microphone,panel", forKey: Key.notchHiddenControls)
            hide(defaults)
            suite.expect(defaults.string(forKey: Key.notchHiddenControls) == "microphone,panel,\(control)"
                            && defaults.bool(forKey: marker),
                         "a list saved before the \(control) control existed hides it once")
            defaults.set("microphone,panel", forKey: Key.notchHiddenControls)
            hide(defaults)
            suite.expect(defaults.string(forKey: Key.notchHiddenControls) == "microphone,panel",
                         "showing \(control) afterwards is kept")
        }

        // A restore clears every exportable key before applying the backup.
        for (saved, marker, expected) in [("microphone,panel", true, "microphone,panel"),
                                          ("microphone,panel,scratchpad", true, "microphone,panel,scratchpad"),
                                          ("microphone,panel", false, "microphone,panel,scratchpad")] {
            let current = restored([Key.notchHiddenControls: saved, Key.notchScratchpadControlHidden: marker])
            for key in SettingsBackupSupport.exportKeys() { defaults.removeObject(forKey: key) }
            for (key, value) in current { defaults.set(value, forKey: key) }
            if !marker { defaults.removeObject(forKey: Key.notchScratchpadControlHidden) }
            Defaults.hideScratchpadControlOnce(in: defaults)
            suite.expect(defaults.string(forKey: Key.notchHiddenControls) == expected,
                         marker ? "a current backup keeps the explicit Scratchpad choice"
                                : "an old backup still hides the new tile")
        }

        let wifi: [(onboarded: Bool, hidesIcon: Bool, saved: Bool?, expected: Bool)] = [
            (false, false, nil, false), (true, false, nil, true), (true, true, nil, true), (true, false, false, false),
            (false, false, true, true),
        ]
        for (onboarded, hides, saved, expected) in wifi {
            defaults.removePersistentDomain(forName: domain)
            defaults.set(onboarded, forKey: Key.hasOnboarded)
            defaults.set(hides, forKey: Key.notchHidesMenuBarIcon)
            if let saved { defaults.set(saved, forKey: Key.menuBarWiFi) }
            Defaults.settleMenuBarWiFi(in: defaults)
            // Onboarding ends after the first launch, which must not bring the glyph.
            defaults.set(true, forKey: Key.hasOnboarded)
            Defaults.settleMenuBarWiFi(in: defaults)
            suite.expect(defaults.object(forKey: Key.menuBarWiFi) as? Bool == expected,
                         "bars that show Wi-Fi keep it, and it never appears uninvited "
                            + "(\(onboarded), \(hides), \(saved.map(String.init) ?? "unset"))")
        }
    }

    private static func releaseChecks(_ suite: TestSuite) {
        // The bare test executable has no version of its own, so read the plist that ships.
        let plist = NSDictionary(contentsOfFile: "Resources/Info.plist")
        let version = (plist?["CFBundleShortVersionString"] as? String ?? "").split(separator: ".")
        suite.expect(version.count == 3 && version.allSatisfy { Int($0) != nil },
                     "the app version is a plain major.minor.patch release")
        suite.expect(Int(plist?["CFBundleVersion"] as? String ?? "") ?? 0 >= 107, "the bundle build only moves forward")
        suite.expect(AppInfo.checksForUpdates && AppInfo.updateRepository == "SantaDemolisher/bento"
                        && AppInfo.repositoryURL.absoluteString == "https://github.com/SantaDemolisher/bento",
                            "Bento checks its own releases")
    }
}
