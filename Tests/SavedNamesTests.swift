// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Names Bento used to save, some of which Vorssaint still uses. Everything
/// 3.5.0 saved keeps working, and anything that may be Vorssaint's is left
/// alone. Nothing here reads or changes the real system.
enum SavedNamesTests {
    static func run(_ suite: TestSuite) {
        let manager = FileManager.default
        let root = manager.temporaryDirectory
            .appendingPathComponent("bento-saved-names-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        func folder(_ name: String) -> URL {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try? manager.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        closedLidRuleOwnership(suite)
        closedLidRuleInstall(suite, folder: folder)
        wallpaperBackup(suite, folder: folder)
        settingsBackup(suite, folder: folder)
    }

    // MARK: Closed-lid rule

    private static func closedLidRuleOwnership(_ suite: TestSuite) {
        func installed(apps: Set<String> = [], files: Set<String> = []) -> Bool {
            SudoersSupport.vorssaintIsInstalled(hasApp: apps.contains, fileExists: files.contains,
                                                home: "/Users/someone")
        }
        suite.expect(!installed() && !installed(apps: ["com.sachinmitra.bento"], files: ["/Applications/Bento.app"]),
                     "Bento alone isn't taken for Vorssaint")
        suite.expect(installed(apps: ["com.vorssaint.utils"]) && installed(apps: ["com.vorssaint.utils.dev"]),
                     "Vorssaint is found by its identifier, wherever it is")
        suite.expect(["/Applications/Vorssaint.app", "/Users/someone/Applications/Vorssaint.app",
                      "/Applications/Vorssaint Utils.app"].allSatisfy { installed(files: [$0]) },
                     "Vorssaint is found in Applications even if macOS hasn't registered it")

        let own = "/etc/sudoers.d/bento-clamshell"
        let earlier = "/etc/sudoers.d/vorssaint-clamshell"
        suite.expect(SudoersSupport.removableRulePaths(vorssaintInstalled: false) == [own, earlier],
                     "without Vorssaint, the rule 3.5.0 saved is Bento's to remove")
        suite.expect(SudoersSupport.removableRulePaths(vorssaintInstalled: true) == [own],
                     "with Vorssaint installed, only Bento's own rule may be removed")

        func removable(_ files: Set<String>, vorssaint: Bool, visible: Bool = true, works: Bool = true) -> Bool {
            SudoersSupport.hasRemovableRule(vorssaintInstalled: vorssaint, fileExists: files.contains,
                                            canLookInFolder: visible, isConfigured: { works })
        }
        suite.expect(!removable([earlier], vorssaint: true),
                     "Vorssaint's working rule isn't reported as Bento's")
        suite.expect(removable([own, earlier], vorssaint: true) && removable([own], vorssaint: true, works: false),
                     "Bento's own rule is offered for removal next to Vorssaint's, even if it stopped working")
        suite.expect(removable([earlier], vorssaint: false, works: false),
                     "3.5.0's rule is offered for removal when Vorssaint isn't installed")
        suite.expect(!removable([], vorssaint: false) && !removable(["/etc/sudoers.d/vorss-clamshell"], vorssaint: false),
                     "a working rule Bento didn't save isn't Bento's to remove")
        suite.expect(removable([], vorssaint: false, visible: false)
                        && !removable([], vorssaint: false, visible: false, works: false),
                     "a working rule counts only when the folder can't be checked")
    }

    /// Runs the real install command with /bin/sh, in a temporary folder and
    /// with the rule check replaced by a command that passes or fails.
    private static func closedLidRuleInstall(_ suite: TestSuite, folder: (String) -> URL) {
        func contents(_ directory: URL) -> [String: String] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            return names.reduce(into: [:]) {
                $0[$1] = try? String(contentsOf: directory.appendingPathComponent($1), encoding: .utf8)
            }
        }
        func install(in directory: URL, vorssaint: Bool, checkPasses: Bool = true) -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", SudoersSupport.installCommand(
                uid: 501, vorssaintInstalled: vorssaint, folder: directory.path,
                visudo: checkPasses ? "/usr/bin/true" : "/usr/bin/false")]
            guard (try? process.run()) != nil else { return -1 }
            process.waitUntilExit()
            return process.terminationStatus
        }
        let rule = SudoersSupport.clamshellRule(uid: 501) + "\n"
        let others = ["vorssaint-utils-clamshell": "other", "unrelated": "other"]
        func seeded(_ name: String) -> URL {
            let directory = folder(name)
            for (file, text) in others.merging(["vorssaint-clamshell": "3.5.0"], uniquingKeysWith: { $1 }) {
                try? text.write(to: directory.appendingPathComponent(file), atomically: true, encoding: .utf8)
            }
            return directory
        }

        let alone = seeded("rules-alone")
        for pass in ["first", "second"] {
            suite.expect(install(in: alone, vorssaint: false) == 0
                            && contents(alone) == others.merging(["bento-clamshell": rule]) { $1 },
                         "the \(pass) install replaces 3.5.0's rule and leaves every other file")
            // The rule is written read-only. Root can write over it, but this
            // test can't, so start the second run from a writable one.
            chmod(alone.appendingPathComponent("bento-clamshell").path, 0o600)
        }
        let together = seeded("rules-together")
        suite.expect(install(in: together, vorssaint: true) == 0
                        && contents(together) == others.merging(["vorssaint-clamshell": "3.5.0",
                                                                 "bento-clamshell": rule]) { $1 },
                     "with Vorssaint installed, the install only adds Bento's rule")
        let failed = seeded("rules-failed")
        suite.expect(install(in: failed, vorssaint: false, checkPasses: false) != 0
                        && contents(failed) == others.merging(["vorssaint-clamshell": "3.5.0"]) { $1 },
                     "a rule that fails its check is rolled back and 3.5.0's keeps working")
    }

    // MARK: Wallpaper backup

    private static func wallpaperBackup(_ suite: TestSuite, folder: (String) -> URL) {
        let manager = FileManager.default
        func write(_ text: String, _ name: String, in directory: URL) {
            try? text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        func names(_ directory: URL) -> Set<String> {
            Set((try? manager.contentsOfDirectory(atPath: directory.path)) ?? [])
        }
        let current = WallpaperSupport.backupName, earlier = WallpaperSupport.earlierBackupName
        suite.expect(WallpaperSupport.existingBackup(in: folder("wallpaper-none")) == nil,
                     "with no wallpaper copy yet, the next apply makes one")

        let upgraded = folder("wallpaper-upgraded")
        write("original", earlier, in: upgraded)
        for pass in ["first", "second"] {
            let found = WallpaperSupport.existingBackup(in: upgraded)
            suite.expect(found?.lastPathComponent == current && names(upgraded) == [current]
                            && found.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "original",
                         "3.5.0's wallpaper copy gets the new name and keeps its contents (\(pass) read)")
        }

        let locked = folder("wallpaper-locked")
        write("original", earlier, in: locked)
        chmod(locked.path, 0o500)
        suite.expect(WallpaperSupport.existingBackup(in: locked)?.lastPathComponent == earlier,
                     "a wallpaper copy that can't be renamed still counts, so it's never replaced")
        chmod(locked.path, 0o700)

        let both = folder("wallpaper-both")
        write("original", current, in: both)
        write("later", earlier, in: both)
        write("other", "ClipboardHistory.json", in: both)
        suite.expect(WallpaperSupport.existingBackup(in: both).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
                        == "original" && names(both).contains(earlier),
                     "the current copy is used when both names exist, and neither is overwritten")
        WallpaperSupport.removeBackups(in: both)
        suite.expect(names(both) == ["ClipboardHistory.json"],
                     "removing the feature clears the copy under both names and nothing else")
    }

    // MARK: Settings backups

    /// A backup written the way 3.5.0 wrote it, with that version's key names
    /// and saved values. The names are spelled out here so renaming a
    /// constant can't hide a file that no longer loads.
    private static let backup350 = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>settings</key>
        <dict>
            <key>appAppearance</key>
            <string>dark</string>
            <key>appOutputDevices</key>
            <dict>
                <key>com.apple.Music</key>
                <string>vorssaint.output.airplay</string>
                <key>com.apple.Safari</key>
                <string>BuiltInSpeakerDevice</string>
            </dict>
            <key>keepAwakeActiveIcon</key>
            <string>vorssaint</string>
            <key>screenshotHideBentoWindows</key>
            <false/>
        </dict>
        <key>vorssaintBackupAppVersion</key>
        <string>3.5.0</string>
        <key>vorssaintBackupVersion</key>
        <integer>1</integer>
    </dict>
    </plist>
    """

    private static func settingsBackup(_ suite: TestSuite, folder: (String) -> URL) {
        let directory = folder("backups")
        let domain = "com.sachinmitra.bento.tests.saved-names.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: domain) else {
            suite.expect(false, "can create the saved names preferences")
            return
        }
        defer { defaults.removePersistentDomain(forName: domain) }
        let old = directory.appendingPathComponent("3.5.0.plist")
        try? Data(backup350.utf8).write(to: old)
        let routes = ["com.apple.Music": "bento.output.airplay", "com.apple.Safari": "BuiltInSpeakerDevice"]
        func isCurrent(_ values: (String) -> Any?) -> Bool {
            values(DefaultsKey.appearance) as? String == "dark"
                && values(DefaultsKey.keepAwakeActiveIcon) as? String == "bento"
                && values(DefaultsKey.screenshotHideBentoWindows) as? Bool == false
                && values(DefaultsKey.appOutputDevices) as? [String: String] == routes
        }
        for replacing in [true, false] {
            let read = SettingsFileTests.Backup.readSettings(at: old, replacingMissing: replacing)
            suite.expect(read.map { settings in isCurrent { settings[$0] } } == true && read?.count == 4,
                         "a 3.5.0 backup loads, with its renamed values converted (replacing: \(replacing))")
        }
        guard let imported = SettingsFileTests.Backup.readSettings(at: old) else { return }
        for pass in ["first", "second"] {
            SettingsFileTests.Backup.apply(settings: imported, in: defaults)
            suite.expect(isCurrent(defaults.object(forKey:)),
                         "importing a 3.5.0 backup restores its settings (\(pass) import)")
        }

        // Settings 3.5.0 saved on this Mac, next to the settings file it exported.
        defaults.set("vorssaint", forKey: DefaultsKey.keepAwakeActiveIcon)
        defaults.set(["com.apple.Music": "vorssaint.output.airplay", "com.apple.Safari": "BuiltInSpeakerDevice"],
                     forKey: DefaultsKey.appOutputDevices)
        _ = SettingsFileTests.Backup.applyConfigFileAtLaunch(
            arguments: ["Bento"], bundleID: "fixture", url: old, defaults: defaults, running: { _ in false })
        suite.expect(defaults.string(forKey: DefaultsKey.keepAwakeActiveIcon) == "vorssaint",
                     "a settings file doesn't count an old name for the same value as a change")
        defaults.set("eye", forKey: DefaultsKey.keepAwakeActiveIcon)
        _ = SettingsFileTests.Backup.applyConfigFileAtLaunch(
            arguments: ["Bento"], bundleID: "fixture", url: old, defaults: defaults, running: { _ in false })
        suite.expect(defaults.string(forKey: DefaultsKey.keepAwakeActiveIcon) == "bento"
                        && Defaults.sanitizedAppOutputDevices(
                            defaults.dictionary(forKey: DefaultsKey.appOutputDevices) ?? [:]) == routes,
                     "a 3.5.0 settings file still applies at launch, and an unconverted route still works")

        defaults.set("vorssaint", forKey: DefaultsKey.keepAwakeActiveIcon)
        let new = directory.appendingPathComponent("new.plist")
        suite.expect(SettingsFileTests.Backup.write(to: new, from: defaults),
                     "can write a new backup")
        let text = (try? String(contentsOf: new, encoding: .utf8)) ?? ""
        suite.expect(text.contains("<key>bentoBackupVersion</key>") && text.contains("<key>bentoBackupAppVersion</key>")
                        && !text.lowercased().contains("vorssaint"),
                     "a new backup uses only Bento's names, even when this Mac still has an old value")
        let reread = SettingsFileTests.Backup.readSettings(at: new)
        suite.expect(reread.map { settings in isCurrent { settings[$0] } } == true,
                     "a new backup reads back the same settings")

        suite.expect(SettingsBackupSupport.formatVersion(from: ["vorssaintBackupVersion": 1]) == 1
                        && SettingsBackupSupport.formatVersion(
                            from: ["bentoBackupVersion": 2, "vorssaintBackupVersion": 1]) == 2
                        && SettingsBackupSupport.formatVersion(
                            from: ["bentoBackupVersion": "bad", "vorssaintBackupVersion": 1]) == nil
                        && SettingsBackupSupport.formatVersion(from: ["settings": [:]]) == nil,
                     "the current version key wins, and the earlier one is read only without it")
    }
}
