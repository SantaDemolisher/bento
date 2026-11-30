// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Darwin

/// The generator supplies the production reader, writer, launch and restore
/// methods. Only the bundle, arguments, running-instance query and defaults
/// domain are supplied by the fixture.
enum SettingsFileTests {
    static func run(_ suite: TestSuite) {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let domain = "vorss.tests.settings-file.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: domain) else {
            suite.expect(false, "can create settings file preferences fixture")
            return
        }
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? manager.removeItem(at: root)
        }
        let link = root.appendingPathComponent("settings.plist")
        let target = root.appendingPathComponent("repo/settings.plist")
        func launch(_ arguments: [String] = ["Bento"], bundle: String? = "fixture",
                    running: Bool = false) -> Set<String> {
            Backup.applyConfigFileAtLaunch(arguments: arguments, bundleID: bundle, url: link,
                                          defaults: defaults, running: { _ in running })
        }
        func plist(_ values: [String: Any], version: Any = 1) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: [
                SettingsBackupSupport.formatVersionKey: version,
                SettingsBackupSupport.settingsKey: values,
            ], format: .xml, options: 0)
        }
        let snippets = Data(#"[{"id":"00000000-0000-0000-0000-000000000001","name":"Greeting","trigger":";hi","replacement":"Hello","expansion":"immediate","enabled":true}]"#.utf8)
        do {
            defaults.set(snippets, forKey: DefaultsKey.textSnippets)
            defaults.set("light", forKey: DefaultsKey.appearance)
            let delayKey = DefaultsKey.keepAwakePowerDisconnectDelay
            defaults.set(20, forKey: delayKey)
            suite.expect(Backup.write(to: target, from: defaults),
                         "an explicit export bootstraps its parent folder and snapshot")
            let permissions = try manager.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber
            suite.expect(permissions?.intValue == 0o600, "a new backup containing snippets is owner-only")
            let registered = SettingsBackupSupport.payload(appVersion: "1.0.0") { key in
                Defaults.registeredDefaults[key] ?? AppFeature.availabilityDefaults[key]
            }
            let complete = root.appendingPathComponent("defaults.plist")
            try PropertyListSerialization.data(fromPropertyList: registered, format: .xml, options: 0).write(to: complete)
            suite.expect(Backup.readSettings(at: complete) != nil, "a complete fresh-install backup remains restorable")
            let invalidURL = root.appendingPathComponent("invalid.plist")
            for values in [[:], ["unrecognized": 1], [DefaultsKey.appearance: 123]] as [[String: Any]] {
                try plist(values).write(to: invalidURL)
                suite.expect(Backup.readSettings(at: invalidURL) == nil,
                             "a backup with no usable preferences cannot replace local settings")
            }
            try plist([DefaultsKey.appearance: "dark", DefaultsKey.textSnippets: Data("broken".utf8)]).write(to: invalidURL)
            suite.expect(Backup.readSettings(at: invalidURL) == nil
                         && Backup.readSettings(at: invalidURL, replacingMissing: false)?[DefaultsKey.appearance] as? String == "dark",
                         "damaged snippets block a replacement but a declarative file can apply its valid keys")
            for version in [true as Any, 1.5 as Any] {
                try plist([DefaultsKey.appearance: "dark"], version: version).write(to: invalidURL)
                suite.expect(Backup.readSettings(at: invalidURL) == nil,
                             "a Boolean or fractional backup version cannot authorize a restore")
            }
            try exercisePrivateReplacements(in: root, defaults: defaults, suite: suite)
            try manager.createSymbolicLink(at: link, withDestinationURL: target)
            defaults.set("dark", forKey: DefaultsKey.appearance)
            defaults.set(MediaImageWatermarkKind.logo.rawValue, forKey: DefaultsKey.mediaImageWatermarkKind)
            suite.expect(Backup.write(to: link, from: defaults)
                         && Backup.readSettings(at: target)?[DefaultsKey.appearance] as? String == "dark",
                         "explicit export through a writable link updates the dotfiles target")
            let destination = try manager.destinationOfSymbolicLink(atPath: link.path)
            suite.expect(destination == target.path, "export leaves the user's link in place")
            if let exported = Backup.readSettings(at: link) {
                defaults.removeObject(forKey: DefaultsKey.textSnippets)
                defaults.set(5, forKey: delayKey)
                Backup.apply(settings: exported, in: defaults)
                suite.expect(defaults.string(forKey: DefaultsKey.mediaImageWatermarkKind) == MediaImageWatermarkKind.logo.rawValue,
                             "restoring this Mac’s own portable backup keeps its selected logo watermark")
                suite.expect(defaults.integer(forKey: delayKey) == 20,
                             "restoring a backup replaces the local Keep Awake power disconnect delay")
                let restored = TextSnippetSupport.decode(defaults.data(forKey: DefaultsKey.textSnippets))
                suite.expect(restored.count == 1 && restored[0].replacement == "Hello"
                             && restored[0].showsInLibrary && restored[0].folder.isEmpty,
                             "the existing backup path restores a snippet from before library options existed")
            } else { suite.expect(false, "explicit export can be read as a backup") }
            // Saving from the Advanced page writes this snapshot to the file the
            // next launch reads, so saving and relaunching must change nothing,
            // including volumes the file holds as gains rather than positions.
            defaults.set(["com.example.player": 0.4], forKey: DefaultsKey.appVolumes)
            defaults.set(true, forKey: DefaultsKey.appVolumesArePositions)
            let savedPresets = ScreenshotSupport.encodedWatermarkPresets([
                .init(kind: .image, imagePath: "/local/logo.png"), .init(kind: .text, text: "Work"),
            ])
            defaults.set(savedPresets, forKey: DefaultsKey.screenshotWatermarkPresets)
            suite.expect(Backup.writeConfigFile(to: link, from: defaults),
                         "saving to the settings file replaces the earlier snapshot")
            let beforeLaunch = defaults.persistentDomain(forName: domain) ?? [:]
            _ = launch()
            let afterSave = defaults.persistentDomain(forName: domain) ?? [:]
            let changed = Set(beforeLaunch.keys).union(afterSave.keys).filter {
                beforeLaunch[$0] as? NSObject != afterSave[$0] as? NSObject
            }
            suite.expect(changed.isEmpty,
                         "a launch after saving leaves preferences unchanged; changed keys: \(changed.sorted())")

            defaults.set("light", forKey: DefaultsKey.appearance)
            _ = launch()
            suite.expect(defaults.string(forKey: DefaultsKey.appearance) == "dark"
                         && (defaults.dictionary(forKey: DefaultsKey.appVolumes)?["com.example.player"] as? Double) == 0.4,
                         "restoring a different setting leaves matching mixer positions exactly as saved")
            suite.expect(defaults.string(forKey: DefaultsKey.screenshotWatermarkPresets) == savedPresets,
                         "restoring another setting keeps local and portable watermark presets in their original order")
            let ordered = #"{"name":"Test","style":{"a":0,"b":1}}"#
            let reordered = #"{"style":{"b":1,"a":0},"name":"Test"}"#
            let different = #"{"style":{"b":2,"a":0},"name":"Test"}"#
            suite.expect(SettingsBackupSupport.matchesPortableValue(ordered, local: reordered, key: DefaultsKey.screenshotWatermarkStyle)
                         && !SettingsBackupSupport.matchesPortableValue(ordered, local: different, key: DefaultsKey.screenshotWatermarkStyle)
                         && !SettingsBackupSupport.matchesPortableValue(ordered, local: reordered, key: DefaultsKey.appearance),
                         "only JSON settings compare by content even when nested object keys change order")
            let featureKey = AppFeature.textSnippets.availabilityKey
            let partial = try plist([DefaultsKey.appearance: "dark", featureKey: true,
                                     "futureSetting": ["new": "value"]], version: " 1 ")
            try partial.write(to: target, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: target.path)
            defaults.set("light", forKey: DefaultsKey.appearance)
            defaults.set("unrelated", forKey: DefaultsKey.screenshotWatermarkStyle)
            let pathsOnly = ["path:/local/editor"]
            defaults.set(pathsOnly, forKey: DefaultsKey.windowLayoutIgnoredApps)
            let features = launch()
            FeaturePreset.prepareFirstRunAvailability(in: defaults, preserving: features)
            suite.expect(defaults.string(forKey: DefaultsKey.appearance) == "dark"
                         && defaults.data(forKey: DefaultsKey.textSnippets) == snippets
                         && defaults.string(forKey: DefaultsKey.screenshotWatermarkStyle) == "unrelated"
                         && defaults.stringArray(forKey: DefaultsKey.windowLayoutIgnoredApps) == pathsOnly,
                         "a partial linked plist changes only declared settings and keeps local snippets")
            suite.expect(features == [featureKey] && defaults.bool(forKey: featureKey)
                         && defaults.bool(forKey: AppFeature.mixer.availabilityKey),
                         "first-run onboarding keeps both the declared choice and unspecified essential features")
            defaults.set("light", forKey: DefaultsKey.appearance)
            for flag in ["--export-settings", "--import-settings", "--selftest", "--uninstall",
                         SuperKeyMappingGuard.cleanupArgument, "--mouse-acceleration-cleanup"] {
                suite.expect(launch(["Bento", flag]).isEmpty, "\(flag) leaves the declarative file alone")
            }
            suite.expect(launch(bundle: nil).isEmpty && launch(running: true).isEmpty
                         && defaults.string(forKey: DefaultsKey.appearance) == "light",
                         "a bare binary and a second app instance leave local preferences alone")
            _ = launch()
            let afterLaunch = try Data(contentsOf: target)
            suite.expect(afterLaunch == partial && defaults.object(forKey: "futureSetting") == nil
                         && defaults.string(forKey: DefaultsKey.appearance) == "dark",
                         "a read-only source reasserts declared settings and preserves unknown keys on disk")
            if geteuid() != 0 {
                suite.expect(!Backup.write(to: link, from: defaults), "explicit export respects a read-only linked target")
                try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: target.path)
                defaults.set("light", forKey: DefaultsKey.appearance)
                suite.expect(launch().isEmpty && defaults.string(forKey: DefaultsKey.appearance) == "light",
                             "a failed read cannot authorize any settings changes")
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
                let afterFailure = try Data(contentsOf: target)
                suite.expect(afterFailure == partial, "an unreadable original survives the failed load")
            } else {
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            }
            try exerciseProfiles(at: target, defaults: defaults, launch: { _ = launch() }, suite: suite)
            defaults.set("pointer", forKey: DefaultsKey.notchDisplay)
            let old = try plist([DefaultsKey.appVolumes: ["fixture.app": 0.25], DefaultsKey.smoothScrollStep: 60])
            try old.write(to: target, options: .atomic)
            defaults.set(true, forKey: DefaultsKey.appVolumesArePositions)
            _ = launch()
            let position = defaults.dictionary(forKey: DefaultsKey.appVolumes)?["fixture.app"] as? Double
            suite.expect(position == MixerRoutingSupport.volume(forGain: 0.25)
                         && defaults.data(forKey: DefaultsKey.textSnippets) == snippets,
                         "an old gain-based backup migrates on an upgraded Mac without clearing its snippets")
            try plist([DefaultsKey.appVolumes: ["fixture.app": 0.5], DefaultsKey.appVolumesArePositions: "bad"])
                .write(to: target, options: .atomic)
            suite.expect(Backup.readSettings(at: target) == nil,
                         "a full restore refuses volumes with a malformed unit marker")
            _ = launch()
            suite.expect(defaults.dictionary(forKey: DefaultsKey.appVolumes)?["fixture.app"] as? Double == position
                         && defaults.bool(forKey: DefaultsKey.appVolumesArePositions),
                         "an invalid mixer unit in a partial file leaves the saved volume and its unit intact")
            defaults.set(true, forKey: DefaultsKey.hasOnboarded)
            let invalid = try plist([DefaultsKey.appearance: 123, DefaultsKey.textSnippets: Data("broken".utf8),
                                     DefaultsKey.hasOnboarded: "broken"])
            try invalid.write(to: target, options: .atomic)
            defaults.set("light", forKey: DefaultsKey.appearance)
            _ = launch()
            suite.expect(defaults.string(forKey: DefaultsKey.appearance) == "light"
                         && defaults.data(forKey: DefaultsKey.textSnippets) == snippets
                         && defaults.bool(forKey: DefaultsKey.hasOnboarded),
                         "wrong types cannot replace local libraries or restart onboarding")

            let links = try JSONEncoder().encode([CommandBarLink(name: "Example", destination: "https://example.com")])
            defaults.set(links, forKey: DefaultsKey.commandBarLinks)
            defaults.set(true, forKey: DefaultsKey.menuBarCPU)
            defaults.set("system,power", forKey: DefaultsKey.panelSectionOrder)
            for malformedLinks in [false, Data("broken".utf8)] as [Any] {
                try plist([DefaultsKey.commandBarLinks: malformedLinks, DefaultsKey.menuBarCPU: 0,
                           DefaultsKey.panelSectionOrder: [], DefaultsKey.appearance: "dark"])
                    .write(to: target, options: .atomic)
                suite.expect(Backup.readSettings(at: target) == nil,
                             "a malformed launcher library or layout blocks a full restore")
                defaults.set("light", forKey: DefaultsKey.appearance)
                _ = launch()
                suite.expect(defaults.data(forKey: DefaultsKey.commandBarLinks) == links
                             && defaults.bool(forKey: DefaultsKey.menuBarCPU)
                             && defaults.string(forKey: DefaultsKey.panelSectionOrder) == "system,power"
                             && defaults.string(forKey: DefaultsKey.appearance) == "dark",
                             "a partial file keeps saved links and layout while applying its valid appearance")
            }
            try plist([DefaultsKey.commandBarLinks: Data()]).write(to: target, options: .atomic)
            suite.expect(Backup.readSettings(at: target)?[DefaultsKey.commandBarLinks] as? Data == Data(),
                         "an empty launcher library in a backup is still valid")

            let mediaValues = [
                DefaultsKey.mediaImageProfiles: defaults.string(forKey: DefaultsKey.mediaImageProfiles) ?? "",
                DefaultsKey.screenshotWatermarkStyle: ScreenshotSupport.WatermarkStyle(kind: .text, text: "Work").encoded(),
                DefaultsKey.screenshotWatermarkPresets: savedPresets,
            ]
            for (key, value) in mediaValues {
                defaults.set(value, forKey: key)
                defaults.set("light", forKey: DefaultsKey.appearance)
                try plist([key: "{", DefaultsKey.appearance: "dark"]).write(to: target, options: .atomic)
                suite.expect(Backup.readSettings(at: target) == nil,
                             "a malformed media value blocks a full restore (\(key))")
                _ = launch()
                suite.expect(defaults.string(forKey: key) == value
                             && defaults.string(forKey: DefaultsKey.appearance) == "dark",
                             "a partial file keeps the saved media value and applies its valid appearance (\(key))")
            }

            let localPresets = try JSONEncoder().encode([RecorderEditPreset(name: "Work", document: RecorderEditDocument())])
            defaults.set(localPresets, forKey: DefaultsKey.recorderEditorPresets)
            let malformedPresets: [Any] = ["broken", Data("broken".utf8)]
            for invalidPresets in malformedPresets {
                try plist([DefaultsKey.recorderEditorPresets: invalidPresets]).write(to: target, options: .atomic)
                _ = launch()
                suite.expect(defaults.data(forKey: DefaultsKey.recorderEditorPresets) == localPresets,
                             "invalid recorder presets in a settings file preserve the saved collection")
            }

            for oldVertical in [false, true] {
                defaults.set(oldVertical, forKey: DefaultsKey.scrollInverterEnabled)
                defaults.removeObject(forKey: DefaultsKey.scrollInverterHorizontalEnabled)
                Defaults.migrateScrollInverterAxes(in: defaults)
                try plist([DefaultsKey.scrollInverterEnabled: !oldVertical]).write(to: target, options: .atomic)
                _ = launch()
                suite.expect(defaults.bool(forKey: DefaultsKey.scrollInverterEnabled) == !oldVertical
                             && defaults.bool(forKey: DefaultsKey.scrollInverterHorizontalEnabled) == oldVertical,
                             "a vertical-only declaration preserves the horizontal direction migrated from this Mac")
            }

            try plist([DefaultsKey.switcherShowWindowlessFinder: false,
                       DefaultsKey.screenshotOpenEditorDirectly: true]).write(to: target, options: .atomic)
            _ = launch()
            suite.expect(defaults.string(forKey: DefaultsKey.switcherWindowlessApps) ==
                            SwitcherWindowlessApps.migrated(showsWindowlessFinder: false).rawValue
                         && defaults.string(forKey: DefaultsKey.screenshotDefaultAction) == ScreenshotDefaultAction.edit.rawValue,
                         "a settings file using the former Finder and capture options configures the current pickers")

            try exerciseExternalEdits(of: target, defaults: defaults, launch: { _ = launch() }, suite: suite)
            try partial.write(to: target, options: .atomic)
            if let imported = Backup.readSettings(at: target) {
                defaults.set(15, forKey: delayKey)
                Backup.apply(settings: imported, in: defaults)
                suite.expect(defaults.integer(forKey: delayKey) == 0,
                             "restoring a backup from before the Keep Awake delay resets it to zero")
                suite.expect(defaults.data(forKey: DefaultsKey.textSnippets) == nil,
                             "an explicit full restore still clears omitted exportable settings")
                suite.expect(defaults.string(forKey: DefaultsKey.notchDisplay) == "pointer",
                             "an explicit backup from before Dynamic Island preserves the local island")
            } else { suite.expect(false, "old string-version backup remains readable") }

            let mixerKey = AppFeature.mixer.availabilityKey
            try plist([featureKey: true, mixerKey: false]).write(to: target, options: .atomic)
            if let imported = Backup.readSettings(at: target) {
                Backup.apply(settings: imported, in: defaults)
                FeaturePreset.prepareFirstRunAvailability(in: defaults, domainName: domain)
                suite.expect(defaults.bool(forKey: featureKey) && !defaults.bool(forKey: mixerKey)
                             && defaults.bool(forKey: AppFeature.commandBar.availabilityKey),
                             "first run keeps restored feature choices and fills in missing starting defaults")
            } else { suite.expect(false, "a backup without an onboarding record is readable") }

            try manager.removeItem(at: target)
            suite.expect(launch().isEmpty && !Backup.write(to: link, from: defaults),
                         "a dangling managed link is neither imported nor replaced on export")
            let danglingTarget = try manager.destinationOfSymbolicLink(atPath: link.path)
            suite.expect(danglingTarget == target.path && !manager.fileExists(atPath: target.path),
                         "an external deletion remains a deletion")

            let removedKeys: [String: Any] = [
                "releaseNotesOnUpdate": false,
                "whatsNewPendingVersion": "3.5.0",
                "whatsNewSeenVersion": "3.5.0",
                "whatsNewKnownFeatures": "brightness",
            ]
            let legacySettings = removedKeys.merging([DefaultsKey.appearance: "dark"]) { _, incoming in incoming }
            let legacyPayload: [String: Any] = [
                SettingsBackupSupport.formatVersionKey: SettingsBackupSupport.formatVersion,
                SettingsBackupSupport.appVersionKey: "3.5.1",
                SettingsBackupSupport.settingsKey: legacySettings,
            ]
            try PropertyListSerialization.data(fromPropertyList: legacyPayload, format: .xml, options: 0)
                .write(to: target, options: .atomic)
            for key in removedKeys.keys { defaults.set("existing value", forKey: key) }
            defaults.set("light", forKey: DefaultsKey.appearance)
            _ = launch()
            let appliedLegacySetting = defaults.string(forKey: DefaultsKey.appearance) == "dark"
            let legacyBackup = Backup.readSettings(at: target)
            defaults.set("light", forKey: DefaultsKey.appearance)
            if let legacyBackup { Backup.apply(settings: legacyBackup, in: defaults) }
            suite.expect(appliedLegacySetting && defaults.string(forKey: DefaultsKey.appearance) == "dark"
                         && legacyBackup?[DefaultsKey.appearance] as? String == "dark"
                         && removedKeys.keys.allSatisfy {
                             legacyBackup?[$0] == nil && defaults.string(forKey: $0) == "existing value"
                         },
                         "3.5.1 settings files and backups ignore the retired preview keys and preserve existing values")
        } catch { suite.expect(false, "settings file fixture failed: \(error)") }
    }

    private static func exercisePrivateReplacements(in root: URL, defaults: UserDefaults, suite: TestSuite) throws {
        let manager = FileManager.default
        let folder = root.appendingPathComponent("shared-dotfiles", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        // New files in this directory grant read access to everyone, even with POSIX mode 0600.
        guard let acl = acl_from_text("!#acl 1\ngroup::everyone::allow,file_inherit:read") else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        guard acl_set_file(folder.path, ACL_TYPE_EXTENDED, acl) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        let target = folder.appendingPathComponent("preferences.plist")
        let original = Data("previously shared".utf8)
        try original.write(to: target)
        try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
        func hasACL() throws -> Bool {
            guard let current = acl_get_file(target.path, ACL_TYPE_EXTENDED) else {
                if errno == ENOENT { return false }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            defer { acl_free(UnsafeMutableRawPointer(current)) }
            var entry: acl_entry_t?
            return acl_get_entry(current, Int32(ACL_FIRST_ENTRY.rawValue), &entry) == 0
        }
        suite.expect(try hasACL(), "the original dotfile inherits the shared folder's read ACL")
        let reader = try FileHandle(forReadingFrom: target)
        defer { try? reader.close() }
        let config = SettingsBackupSupport.configFileURL(environment: ["XDG_CONFIG_HOME": root.path],
                                                        home: root, isDeveloperBuild: false)
        try manager.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: config, withDestinationURL: target)
        suite.expect(Backup.writeConfigFile(to: config, from: defaults), "save replaces a shared dotfile through its XDG link")
        suite.expect(try manager.destinationOfSymbolicLink(atPath: config.path) == target.path,
                     "saving keeps the XDG link pointed at the same dotfile")
        suite.expect(try reader.readToEnd() == original, "an already-open reader sees only the old dotfile")
        let saved = Backup.readSettings(at: target)
        suite.expect(saved?[DefaultsKey.textSnippets] as? Data == defaults.data(forKey: DefaultsKey.textSnippets),
                     "the replacement contains the fixture's snippets")
        func mode() throws -> Int? {
            (try manager.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber)?.intValue
        }
        suite.expect(try mode() == 0o600 && !hasACL(), "the replacement grants access only to the owner")

        try original.write(to: target)
        try manager.setAttributes([.posixPermissions: 0o244], ofItemAtPath: target.path)
        suite.expect(!Backup.writeConfigFile(to: config, from: defaults),
                     "saving a launch configuration refuses a write-only target")
        suite.expect(try mode() == 0o244 && manager.destinationOfSymbolicLink(atPath: config.path) == target.path,
                     "the refusal preserves the target permissions and the XDG link")
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        suite.expect(try Data(contentsOf: target) == original, "the refused save keeps the original contents")
        try manager.setAttributes([.posixPermissions: 0o244], ofItemAtPath: target.path)
        suite.expect(Backup.write(to: target, from: defaults), "export can replace a file write-only for its owner")
        suite.expect(try mode() == 0o200, "export removes shared access and preserves the stricter owner mode")
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        suite.expect(Backup.readSettings(at: target)?[DefaultsKey.appearance] as? String == "light",
                     "the write-only export contains the new preferences")
        suite.expect(!Backup.write(to: folder, from: defaults), "export refuses a directory destination")
    }

    static func runRoutines(_ suite: TestSuite) {
        let domain = "com.sachinmitra.bento.tests.routine-settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist")
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: target)
        }
        do { try exerciseRoutines(at: target, defaults: defaults, suite: suite) }
        catch { suite.expect(false, "routine settings fixture failed: \(error)") }
    }

    private static func exerciseRoutines(at target: URL, defaults: UserDefaults, suite: TestSuite) throws {
        func launch() {
            _ = Backup.applyConfigFileAtLaunch(arguments: ["Bento"], bundleID: "fixture", url: target,
                                               defaults: defaults, running: { _ in false })
        }
        let key = DefaultsKey.homeRoutines
        let featureKey = AppFeature.homeRoutines.availabilityKey
        let webhook = HomeRoutine.Step(action: .webhook, argument: "https://fixture.invalid/secret",
                                       method: "POST", body: "private body", contentType: "text/plain")
        let routine = HomeRoutine(title: "Fixture", steps: [.init(action: .script, argument: "true"), webhook],
                                  scheduling: .daily, scheduled: true)
        func encode(_ routine: HomeRoutine) throws -> Data { try JSONEncoder().encode([routine]) }
        func stored() -> HomeRoutine? { HomeRoutine.decode(defaults.data(forKey: key)).first }
        func writeLegacy(_ routine: HomeRoutine) throws {
            let values: [String: Any] = [SettingsBackupSupport.formatVersionKey: 1,
                SettingsBackupSupport.settingsKey: [key: try encode(routine), featureKey: true]]
            try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: target)
        }

        try writeLegacy(routine)
        guard let legacy = Backup.readSettings(at: target) else {
            suite.expect(false, "legacy routines are readable")
            return
        }
        Backup.apply(settings: legacy, in: defaults)
        suite.expect(stored()?.scheduled == false && stored()?.scheduling == .daily
                     && defaults.bool(forKey: featureKey),
                     "a full backup restores the feature and schedule details with the schedule off")
        suite.expect(stored()?.steps.last == webhook, "a legacy backup still imports its webhook credentials")

        defaults.removeObject(forKey: key)
        launch()
        suite.expect(stored()?.scheduled == false, "a settings file cannot arm a new script routine")
        defaults.set(try encode(routine), forKey: key)
        launch()
        suite.expect(stored()?.scheduled == true, "launch keeps an unchanged routine armed locally")
        var changed = routine
        changed.steps[0].argument = "false"
        try writeLegacy(changed)
        launch()
        suite.expect(stored()?.scheduled == false && stored()?.steps.first?.argument == "false",
                     "a settings file cannot reuse schedule approval after changing the command")
        launch()
        suite.expect(stored()?.scheduled == false, "an unchanged legacy file cannot rearm a routine")
        changed.scheduled = true
        defaults.set(try encode(changed), forKey: key)
        launch()
        suite.expect(stored()?.scheduled == true, "an unchanged legacy file preserves local rearming")
        // The same text to Swift, but different bytes to a shell.
        let composed = "caf\u{e9}", decomposed = "cafe\u{301}"
        var accented = changed
        accented.steps[0].argument = composed
        defaults.set(try encode(accented), forKey: key)
        accented.steps[0].argument = decomposed
        suite.expect(composed == decomposed, "the fixture strings look equal to Swift")
        try writeLegacy(accented)
        launch()
        suite.expect(stored()?.scheduled == false && stored()?.steps.first.map { Array($0.argument.utf8) } == Array(decomposed.utf8),
                     "a command with different bytes can't keep its schedule")

        for damaged in [Data("not json".utf8), "text"] as [Any] {
            defaults.set(try encode(changed), forKey: key)
            let values: [String: Any] = [SettingsBackupSupport.formatVersionKey: 1,
                SettingsBackupSupport.settingsKey: [key: damaged, DefaultsKey.appearance: "dark"]]
            try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: target)
            suite.expect(Backup.readSettings(at: target) == nil, "a full import refuses damaged routines")
            launch()
            suite.expect(stored() == changed, "a settings file with damaged routines leaves the local ones alone")
        }

        suite.expect(Backup.writeConfigFile(to: target, from: defaults), "exports the settings file")
        guard let portable = Backup.readSettings(at: target) else {
            suite.expect(false, "redacted routines are readable")
            return
        }
        let exported = HomeRoutine.decode(portable[key] as? Data).first
        let redacted = exported?.steps.last
        suite.expect(exported?.scheduled == false && exported?.scheduling == .daily,
                     "the export keeps schedule details with the armed state off")
        suite.expect(redacted?.argument == "" && redacted?.body == nil && redacted?.contentType == "text/plain",
                     "the shared export writer omits webhook URLs and bodies")
        launch()
        suite.expect(stored() == changed, "a redacted settings file preserves a locally armed webhook")
        Backup.apply(settings: portable, in: defaults)
        suite.expect(stored()?.steps.last == webhook && stored()?.scheduled == false,
                     "restoring a redacted backup on the same Mac keeps its matching webhook and turns off its schedule")
        defaults.removeObject(forKey: key)
        Backup.apply(settings: portable, in: defaults)
        suite.expect(stored()?.steps.last?.argument == "" && stored()?.steps.last?.body == nil,
                     "a redacted backup imported on another Mac has no webhook credentials")
        defaults.removeObject(forKey: key)
    }

    private static func exerciseProfiles(at target: URL, defaults: UserDefaults,
                                         launch: () -> Void, suite: TestSuite) throws {
        var options = MediaImageOptions(quality: 0.8, maxDimension: 1200, format: .png, stripMetadata: true)
        options.watermark = MediaImageWatermark(kind: .logo, logoPath: "/local/logo.png")
        let logo = MediaImageProfile(id: "logo", name: "Logo", options: options)
        options.watermark = .off
        var other = MediaImageProfile(id: "other", name: "Other", options: options)
        let saved = try JSONEncoder().encode([logo, other])
        defaults.set(String(decoding: saved, as: UTF8.self), forKey: DefaultsKey.mediaImageProfiles)
        other.name = "Renamed"
        let reordered = try JSONEncoder().encode([other, logo])
        let payload = SettingsBackupSupport.payload(appVersion: "3.4.3") {
            $0 == DefaultsKey.mediaImageProfiles ? String(decoding: reordered, as: UTF8.self) : nil
        }
        let data = try PropertyListSerialization.data(fromPropertyList: payload, format: .binary, options: 0)
        try data.write(to: target, options: .atomic)
        launch()
        let raw = defaults.string(forKey: DefaultsKey.mediaImageProfiles) ?? ""
        let profiles = try JSONDecoder().decode([MediaImageProfile].self, from: Data(raw.utf8))
        suite.expect(profiles == [other, logo], "a renamed and reordered profile keeps the other profile's local logo by id")
    }

    private static func exerciseExternalEdits(of target: URL, defaults: UserDefaults,
                                               launch: () -> Void, suite: TestSuite) throws {
        func revision(_ step: Int) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: [
                SettingsBackupSupport.formatVersionKey: 1,
                SettingsBackupSupport.settingsKey: [DefaultsKey.smoothScrollStep: step, "future": step],
            ], format: .xml, options: 0)
        }
        let first = try revision(44), second = try revision(64), last = try revision(84)
        try first.write(to: target, options: .atomic)
        launch()
        suite.expect(defaults.integer(forKey: DefaultsKey.smoothScrollStep) == 44,
                     "the stable revision is applied before the external editor starts")
        let editor = DispatchGroup()
        DispatchQueue.global().async(group: editor) {
            do {
                for _ in 0..<8 {
                    try second.write(to: target, options: .atomic)
                    try first.write(to: target, options: .atomic)
                }
                try last.write(to: target, options: .atomic)
            } catch { return } // The final byte-for-byte assertion detects a failed edit.
        }
        for _ in 0..<4 {
            launch()
            suite.expect([44, 64, 84].contains(defaults.integer(forKey: DefaultsKey.smoothScrollStep)),
                         "a launch racing a plain file writer reads one complete revision")
        }
        editor.wait()
        launch()
        let final = try Data(contentsOf: target)
        suite.expect(final == last && defaults.integer(forKey: DefaultsKey.smoothScrollStep) == 84,
                     "the last external replacement is kept byte-for-byte and applied on the next launch")
    }
}
