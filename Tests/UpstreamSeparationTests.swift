// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento neither contacts nor links to Vorssaint's servers, accounts or
/// repository, and settings saved while it still did keep loading.
enum UpstreamSeparationTests {
    /// Vorssaint's own addresses. Its plain name is fine: the copyright
    /// notices and the credit the GPL asks for keep it.
    private static let addresses = [
        "vorssaint.com", "vorssaint-utils", "github.com/vorssaint", "githubusercontent.com/vorssaint",
        "discord.gg/", "discord.com/invite", "buymeacoffee.com", "x.com/vorssaint", "twitter.com/vorssaint",
    ]
    /// A local file an old Vorssaint version left behind, which Bento cleans
    /// up. It is a path, not an address.
    private static let localPath = "/etc/sudoers.d/vorssaint-utils-clamshell"

    private static func address(in data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self).lowercased()
            .replacingOccurrences(of: localPath, with: "")
        return addresses.first { text.contains($0) }
    }

    static func run(_ suite: TestSuite) {
        for sample in ["https://screenshots.Vorssaint.com/v1", "https://github.com/vorssaint/vorssaint-utils",
                       "https://discord.gg/abc", "https://buymeacoffee.com/vorssaint", "https://x.com/vorssaint"] {
            suite.expect(address(in: Data(sample.utf8)) != nil, "the address scan recognizes \(sample)")
        }
        suite.expect(address(in: Data("// Copyright (C) 2026 Vorssaint\n\(localPath)".utf8)) == nil,
                     "copyright notices and the old cleanup path are not addresses")
        for (root, minimum) in [("Sources", 300), ("Resources", 20)] {
            let files = (FileManager.default.enumerator(
                at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isRegularFileKey])?
                .compactMap { $0 as? URL } ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            suite.expect(files.count >= minimum, "the address scan reads \(root) (\(files.count) files)")
            for file in files {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
                    suite.expect(false, "the address scan can read \(file.path)")
                    continue
                }
                let found = address(in: data)
                suite.expect(found == nil, "\(file.path) has no Vorssaint address (found \(found ?? ""))")
            }
        }

        suite.expect(IssueForm.bug.url.absoluteString
                == "https://github.com/SantaDemolisher/bento/issues/new?template=bug_report.yml"
                && IssueForm.feature.url.absoluteString
                == "https://github.com/SantaDemolisher/bento/issues/new?template=feature_request.yml",
               "feedback opens the issue forms in Bento's own repository")
        for form in IssueForm.allCases {
            suite.expect(FileManager.default.fileExists(atPath: ".github/ISSUE_TEMPLATE/\(form.rawValue)"),
                         "\(form.rawValue) is a form the repository has")
        }
        for language in AppLanguage.allCases {
            let strings = FeatureStrings.feedback(language)
            for text in [strings.sectionCaption, strings.publicNote] {
                suite.expect(text.contains("GitHub") && text.contains("public"),
                             "people learn that feedback opens GitHub and is public (\(language.rawValue))")
            }
        }
    }

    /// What 3.5.0 stored for features that are gone, all switched on. The one
    /// value of the wrong type must not block the import either.
    private static let retiredSettings: [String: Any] = [
        "screenshotSharingEnabled": true,
        "screenshotUploadShortcutEnabled": true,
        "screenshotUploadShortcut": "control+option+command:32",
        "screenshotUploadDuration": "not a number",
        "recorderSharingEnabled": true,
        "screenshotSharingDeveloperEndpoint": "https://example.com",
        "supportUpdateIntroVersion": "3.4.5-support",
        "updateHighlightsSeenVersion": "3.4.0",
        "updateShowcaseIntroVersion": "3.1.4",
        "updateShowcaseMediaOverride": "",
    ]

    /// Runs the production reader and importer on a full 3.5.0 backup, over
    /// preferences 3.5.0 saved on the same Mac.
    static func runSettings(_ suite: TestSuite) {
        let domain = "com.sachinmitra.bento.tests.retired-settings.\(UUID().uuidString)"
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).plist")
        let defaults = UserDefaults(suiteName: domain)!
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: file)
        }
        let retired = Set(retiredSettings.keys)
        suite.expect(SettingsBackupSupport.exportKeys().isDisjoint(with: retired)
                && Set(Defaults.registeredDefaults.keys).isDisjoint(with: retired),
               "removed settings are neither registered nor exported")

        var payload = SettingsBackupSupport.payload(appVersion: "3.5.0") { key in
            Defaults.registeredDefaults[key] ?? AppFeature.availabilityDefaults[key]
        }
        var settings = payload[SettingsBackupSupport.settingsKey] as? [String: Any] ?? [:]
        settings.merge(retiredSettings) { _, retired in retired }
        settings[DefaultsKey.appearance] = "dark"
        settings[DefaultsKey.screenshotLastCaptureShortcutEnabled] = true
        settings[DefaultsKey.systemShortcutTakeOverKeys] = ["screenshotUploadShortcut"]
        payload[SettingsBackupSupport.settingsKey] = settings
        guard let data = try? PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0),
              (try? data.write(to: file)) != nil else {
            suite.expect(false, "can write the 3.5.0 backup fixture")
            return
        }
        for replacing in [true, false] {
            let read = SettingsFileTests.Backup.readSettings(at: file, replacingMissing: replacing)
            suite.expect(read?[DefaultsKey.appearance] as? String == "dark"
                    && read.map { Set($0.keys).isDisjoint(with: retired) } == true,
                   "a 3.5.0 file loads without its removed settings (replacing: \(replacing))")
        }
        guard let imported = SettingsFileTests.Backup.readSettings(at: file) else { return }
        SettingsFileTests.Backup.apply(settings: imported, in: defaults)
        suite.expect(defaults.string(forKey: DefaultsKey.appearance) == "dark"
                && defaults.bool(forKey: DefaultsKey.screenshotLastCaptureShortcutEnabled)
                && retired.allSatisfy { defaults.persistentDomain(forName: domain)?[$0] == nil },
               "importing a 3.5.0 backup restores its other settings and writes none of the removed ones")

        // Settings 3.5.0 saved on this Mac stay where they are, unread.
        for (key, value) in retiredSettings { defaults.set(value, forKey: key) }
        SettingsFileTests.Backup.apply(settings: imported, in: defaults)
        suite.expect(defaults.string(forKey: "screenshotUploadShortcut") == "control+option+command:32"
                && defaults.bool(forKey: "screenshotUploadShortcutEnabled"),
               "an import leaves this Mac's old values alone")
        suite.expect(!GlobalShortcutRole.allCases.contains { retired.contains($0.storageKey) }
                && !GlobalShortcutRole.allCases.contains {
                    !retired.isDisjoint(with: $0.requiredEnableKeys)
                },
               "no shortcut reads the removed upload shortcut's settings")
        if let upload = GlobalShortcut(storageValue: "control+option+command:32") {
            for includeInactive in [true, false] {
                let holder = GlobalShortcutRole.conflict(
                    for: upload, excluding: nil, isOn: { _ in true }, isAvailable: { _ in true },
                    includeInactive: includeInactive, radialMenuShortcuts: { [] },
                    storedValue: { defaults.string(forKey: $0) })
                suite.expect(holder == nil,
                             "the old upload combination is free to use (inactive: \(includeInactive))")
            }
        } else {
            suite.expect(false, "the old upload combination reads back")
        }
    }
}
