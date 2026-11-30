// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento neither contacts nor links to Vorssaint's servers, accounts or
/// repository, its code and tools don't use Vorssaint's name, and settings
/// saved while it still did keep loading.
enum UpstreamSeparationTests {
    private static let addresses = [
        "vorssaint.com", "vorssaint-utils", "github.com/vorssaint", "githubusercontent.com/vorssaint",
        "discord.gg/m6bwwh4bjp", "discord.com/invite/m6bwwh4bjp", "buymeacoffee.com/vorssaint",
        "x.com/vorssaint", "twitter.com/vorssaint",
    ]

    /// A use of the name that has to stay: the exact text, in one file, and
    /// how many times it's there. Anything else fails the scan below.
    private struct AllowedUse {
        let file: String
        let text: String
        var count = 1
    }

    /// Copyright notices are allowed separately, as whole lines.
    private static let allowed: [AllowedUse] = {
        func uses(_ file: String, _ texts: String...) -> [AllowedUse] {
            texts.map { AllowedUse(file: file, text: $0) }
        }
        let core = "Sources/Bento/Core/", services = "Sources/Bento/Services/"
        let sudoers = services + "SudoersSupport.swift", shell = services + "ShellSupport.swift"
        let uninstall = "Tools/uninstall.sh"
        // Visible credit, and the Settings search word that finds it.
        return uses(core + "AppInfo.swift", "Bento · based on Vorssaint (GPL-3.0-or-later)")
            + uses("Sources/Bento/UI/Settings/SettingsView.swift", "Based on Vorssaint, GPL-3.0-or-later")
            + uses("Sources/Bento/UI/Settings/SettingsDirectory.swift", #""license", "Vorssaint"]"#)
            // Vorssaint's helper uses the same lock and marker. Sharing them
            // keeps the two apps from controlling the fans at the same time.
            + uses("Sources/FanControlHelper/main.swift", #""/var/run/vorssaint-fan-control.lock""#,
                   #""/var/run/vorssaint-fan-control.active""#)
            // Compiled into the reviewed helper, so it can't change here.
            // Developer builds have to set the flag it checks.
            + uses(services + "FanControl/FanControlXPC.swift", "#if VORSSAINT_DEVELOPMENT")
            + uses("build.sh", "(-D BENTO_DEVELOPMENT -D VORSSAINT_DEVELOPMENT)")
            // What 3.5.0 saved or documented, which Bento still reads or sets.
            + uses(core + "Defaults.swift", #"earlierBentoValue = "vorssaint""#)
            + uses(core + "SettingsBackupSupport.swift", #"earlierFormatVersionKey = "vorssaintBackupVersion""#)
            + uses(services + "Audio/AirPlayRouteManager.swift",
                   #"earlierAirPlaySentinelUID = "vorssaint.output.airplay""#)
            + uses(services + "DiskImageInstaller/DiskImageInstallerSupport.swift", #"".vorssaint-no-install""#)
            + uses(services + "FanControl/FanControlService.swift",
                   #"forInfoDictionaryKey: "VorssaintFanControlHelperVersion""#)
            + uses(services + "Homebrew/HomebrewEnvironment.swift",
                   #"earlierResolvingVariable = "VORSSAINT_RESOLVING_ENVIRONMENT""#)
            + uses(services + "Wallpaper/WallpaperSupport.swift",
                   #"earlierBackupName = "WallpaperIndex.vorssaint-bak""#)
            // Keeps Vorssaint's recent captures out of the cleaner.
            + uses(services + "Cleaner/CleanerPolicy.swift", #""com.vorssaint","#)
            // 3.5.0's rule has the same name as Vorssaint's. These check for
            // that app before removing it, and explain why.
            + uses(sudoers, #"earlierRuleName = "vorssaint-clamshell""#,
                   #"["com.vorssaint.utils", "com.vorssaint.utils.dev"]"#,
                   #"["Vorssaint", "Vorssaint (Developer)", "Vorssaint Utils", "Vorss"]"#,
                   "under this name, and so does Vorssaint, a", "func vorssaintIsInstalled(")
            + [AllowedUse(file: sudoers, text: "vorssaintInstalled", count: 8)]
            + uses(shell, "Vorssaint's rule has the name", "private static var vorssaintIsInstalled: Bool",
                   "SudoersSupport.vorssaintIsInstalled(")
            + [AllowedUse(file: shell, text: "vorssaintInstalled: vorssaintIsInstalled", count: 3)]
            + uses(uninstall, "So does Vorssaint, the separate app Bento", "and Vorssaint uses the same one",
                   #"EARLIER_RULE="/etc/sudoers.d/vorssaint-clamshell""#,
                   #"in Vorssaint "Vorssaint (Developer)" "Vorssaint Utils" Vorss;"#,
                   "in com.vorssaint.utils com.vorssaint.utils.dev;",
                   "because Vorssaint may be using it.", "If you no longer use Vorssaint, remove it")
            + [AllowedUse(file: uninstall, text: "vorssaint_may_be_installed", count: 2)]
    }()

    private static func address(in text: String) -> String? {
        let text = text.lowercased()
        return addresses.first { text.contains($0) }
    }

    /// The text without its copyright notices or the uses allowed in this
    /// file, with any allowed use that isn't there as often as listed.
    private static func withoutAllowedUses(_ text: String, file: String) -> (text: String, miscounted: [String]) {
        var rest = text.components(separatedBy: "\n")
            .filter { $0 != "// Copyright (C) 2026 Vorssaint" && $0 != "# Copyright (C) 2026 Vorssaint" }
            .joined(separator: "\n")
        var miscounted: [String] = []
        for use in allowed where use.file == file {
            let pieces = rest.components(separatedBy: use.text)
            if pieces.count - 1 != use.count { miscounted.append("\(use.text) (\(pieces.count - 1), not \(use.count))") }
            rest = pieces.joined(separator: "\n")
        }
        return (rest, miscounted)
    }

    private static func namesVorssaint(_ text: String) -> Bool {
        text.range(of: "vorssaint", options: .caseInsensitive) != nil
    }

    static func run(_ suite: TestSuite) {
        for sample in ["https://screenshots.Vorssaint.com/v1", "https://github.com/vorssaint/vorssaint-utils",
                       "https://discord.gg/M6BwWH4BJp", "https://buymeacoffee.com/vorssaint", "https://x.com/vorssaint"] {
            suite.expect(address(in: sample) != nil, "the address scan recognizes \(sample)")
        }
        for sample in ["// Copyright (C) 2026 Vorssaint", "https://discord.gg/abc", "https://buymeacoffee.com/abc"] {
            suite.expect(address(in: sample) == nil, "\(sample) is not a Vorssaint address")
        }
        for sample in ["let VORSSAINT_FLAG = 1", "// Copyright (C) 2027 Vorssaint",
                       "let x = 1 // Copyright (C) 2026 Vorssaint", "Sources/Vorssaint/main.swift"] {
            suite.expect(namesVorssaint(withoutAllowedUses(sample, file: "Sources/Bento/Core/AppInfo.swift").text),
                         "the name scan recognizes \(sample)")
        }
        let flag = "#if VORSSAINT_DEVELOPMENT"
        suite.expect(!namesVorssaint(withoutAllowedUses("// Copyright (C) 2026 Vorssaint\n" + flag,
                                                        file: "Sources/Bento/Services/FanControl/FanControlXPC.swift").text)
                        && namesVorssaint(withoutAllowedUses(flag, file: "Sources/Bento/Core/AppInfo.swift").text),
                     "a notice is allowed anywhere, and every other use only in its own file")

        var scanned = Set<String>()
        for (root, minimum) in [("Sources", 300), ("Resources", 20), ("Tools", 10), ("build.sh", 1), ("Package.swift", 1)] {
            let children = (try? FileManager.default.subpathsOfDirectory(atPath: root)) ?? []
            let paths = [root] + children.map { "\(root)/\($0)" }.filter { path in
                // Finder and Python leave these behind. They're never committed.
                !path.components(separatedBy: "/").contains { $0.hasPrefix(".") || $0 == "__pycache__" }
            }
            var files = 0
            for path in paths {
                suite.expect(!namesVorssaint(path), "\(path) has no Vorssaint in its path")
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                      !isDirectory.boolValue else { continue }
                guard let data = FileManager.default.contents(atPath: path) else {
                    suite.expect(false, "the separation scan can read \(path)")
                    continue
                }
                files += 1
                scanned.insert(path)
                let text = String(decoding: data, as: UTF8.self)
                let found = address(in: text)
                suite.expect(found == nil, "\(path) has no Vorssaint address (found \(found ?? ""))")
                let (rest, miscounted) = withoutAllowedUses(text, file: path)
                let line = rest.components(separatedBy: "\n").first(where: namesVorssaint)
                suite.expect(line == nil, "\(path) only names Vorssaint where that's allowed (found \(line ?? ""))")
                suite.expect(miscounted.isEmpty, "\(path) has each allowed use as listed: \(miscounted)")
            }
            suite.expect(files >= minimum, "the separation scan reads \(root) (\(files) files)")
        }
        // Pages people read can name Vorssaint, but can't load or link to its
        // addresses. README is left out because its link is the credit.
        let pages = ["CHANGELOG.md", "AGENTS.md", "CONTRIBUTING.md", "SUPPORT.md", "SECURITY.md"]
            + ["docs", ".github"].flatMap { root in
                ((try? FileManager.default.subpathsOfDirectory(atPath: root)) ?? [])
                    .filter { [".md", ".yml"].contains(where: $0.hasSuffix) }.map { "\(root)/\($0)" }
            }
        suite.expect(pages.contains("docs/PRIVACY.md") && pages.contains(".github/ISSUE_TEMPLATE/bug_report.yml"),
                     "the address scan finds the docs and GitHub templates")
        for page in pages {
            let found = FileManager.default.contents(atPath: page).map { address(in: String(decoding: $0, as: UTF8.self)) ?? "" }
            suite.expect(found == "", "\(page) has no Vorssaint address (found \(found ?? "no file"))")
        }
        let missing = Set(allowed.map(\.file)).subtracting(scanned).sorted()
        suite.expect(missing.isEmpty, "every file with an allowed use is scanned (missing \(missing))")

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
