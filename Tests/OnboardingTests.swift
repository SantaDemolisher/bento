// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento: onboarding — starting point mapping, the opt-in gate for features
/// that rely on downloads or other software, and first run versus an
/// existing install.
enum OnboardingTests {
    static func run(_ suite: TestSuite) {
        mapping(suite)
        optIns(suite)
        selection(suite)
        reapplying(suite)
        launcherShortcut(suite)
        firstRun(suite)
        strings(suite)
    }

    private static let everything: (AppFeature) -> Bool = { _ in true }

    private static func mapping(_ suite: TestSuite) {
        suite.expect(OnboardingStartingPoint.launcher.features == [.commandBar]
                     && OnboardingStartingPoint.launcher.enableKeys == [DefaultsKey.commandBarShortcutEnabled],
                     "the launcher card installs the Command Bar and switches its shortcut on")
        suite.expect(OnboardingStartingPoint.menuBar.features.isSuperset(of: [
                         .menuBarClock, .wifiPanel, .bluetoothPanel, .mixer, .monitorPower]),
                     "menu bar essentials cover Today, Wi-Fi, Bluetooth, sound and battery")
        suite.expect(OnboardingStartingPoint.batteryFans.features == [.monitorPower, .fanControl]
                     && OnboardingStartingPoint.batteryFans.needsHelperApproval
                     && OnboardingStartingPoint.allCases.filter(\.needsHelperApproval) == [.batteryFans],
                     "battery and fans brings the charge limit and fan control, and says a helper is needed")
        suite.expect(OnboardingStartingPoint.aiUsage.features == [.agentUsage],
                     "AI usage installs the quota dashboard")
        suite.expect(OnboardingStartingPoint.homeFocus.features == [.homeRoutines, .focus, .keepAwake],
                     "home and focus brings routines, Focus and Keep Awake")
        suite.expect(OnboardingStartingPoint.windows.features == FeaturePreset.windows.features
                     && OnboardingStartingPoint.windows.enableKeys == FeaturePreset.windows.enableKeys,
                     "the windows card matches the hub's windows preset")
        suite.expect(OnboardingStartingPoint.filesLinks.features == [.clipboardHistory, .fileTools, .browserRouting],
                     "files and links covers clipboard history, file tools and browser routing")
        for point in OnboardingStartingPoint.allCases where point != .launcher {
            suite.expect(point.enableKeys.allSatisfy { key in
                             point.features.contains { $0.enabledKeys.contains(key) }
                         },
                         "\(point.rawValue) only switches on keys of its own features")
        }
        suite.expect(OnboardingStartingPoint.defaultSelection == [.launcher, .menuBar],
                     "launcher and menu bar essentials are preselected")
        suite.expect(OnboardingStartingPoint.defaultFeatures
                        == OnboardingStartingPoint.launcher.features.union(OnboardingStartingPoint.menuBar.features),
                     "the default features are exactly the preselected cards")
        suite.expect(!OnboardingStartingPoint.defaultFeatures.contains { !$0.isHardwareSupportedEverywhere },
                     "a new install starts with nothing whose hardware this Mac may lack")
        suite.expect(Set(OnboardingStartingPoint.allCases.map(\.symbolName)).count
                        == OnboardingStartingPoint.allCases.count,
                     "every card has its own symbol")
    }

    private static func optIns(_ suite: TestSuite) {
        suite.expect(OnboardingOptIn.features == [.recall, .selectionActions],
                     "Recall and selection actions (translation packs, Ollama rewrite) are the opt-ins")
        suite.expect(OnboardingStartingPoint.allCases.allSatisfy { $0.features.isDisjoint(with: OnboardingOptIn.features) },
                     "no starting point installs an opt-in")
        suite.expect(FeaturePreset.allCases.allSatisfy { $0.features.isDisjoint(with: OnboardingOptIn.features) },
                     "no hub preset installs an opt-in")
        suite.expect(OnboardingStartingPoint.defaultFeatures.isDisjoint(with: OnboardingOptIn.features),
                     "nothing that relies on downloads is preselected")
        suite.expect(OnboardingOptIn.features.allSatisfy { !$0.installedByDefault },
                     "opt-ins are not installed by the registered defaults either")
        let everyPoint = Set(OnboardingStartingPoint.allCases.flatMap(\.features))
        suite.expect(everyPoint.isDisjoint(with: OnboardingOptIn.features),
                     "picking every card still leaves Recall off")
        suite.expect(OnboardingOptIn.allCases.allSatisfy { OnboardingOptIn.optIn(for: $0.feature) == $0 }
                     && OnboardingOptIn.optIn(for: .commandBar) == nil,
                     "a feature row finds its opt-in note")
    }

    private static func selection(_ suite: TestSuite) {
        let defaults = OnboardingStartingPoint.defaultFeatures
        suite.expect(OnboardingStartingPoint.selected(in: defaults, isInstallable: everything)
                        == OnboardingStartingPoint.defaultSelection,
                     "the preinstalled defaults show as the two preselected cards")
        suite.expect(OnboardingStartingPoint.selected(in: [], isInstallable: everything).isEmpty,
                     "nothing installed, nothing selected")
        let withBattery = OnboardingStartingPoint.adding(.batteryFans, to: defaults, isInstallable: everything)
        suite.expect(withBattery == defaults.union([.fanControl]),
                     "adding a card installs only what is missing")
        suite.expect(OnboardingStartingPoint.removing(.batteryFans, from: withBattery, isInstallable: everything)
                        == defaults,
                     "removing battery and fans keeps the battery monitor the menu bar card shares")
        let menuOnlyRemoved = OnboardingStartingPoint.removing(.menuBar, from: withBattery, isInstallable: everything)
        suite.expect(menuOnlyRemoved.contains(.monitorPower) && menuOnlyRemoved.contains(.fanControl)
                     && !menuOnlyRemoved.contains(.wifiPanel) && menuOnlyRemoved.contains(.commandBar),
                     "removing the menu bar card keeps what battery and fans and the launcher still need")
        let withRecall = defaults.union([.recall])
        suite.expect(OnboardingStartingPoint.removing(.launcher, from: withRecall, isInstallable: everything)
                        == withRecall.subtracting([.commandBar]),
                     "removing a card never touches an opt-in picked by hand")
        suite.expect(!OnboardingStartingPoint.selected(in: defaults.subtracting([.wifiPanel]),
                                                       isInstallable: everything).contains(.menuBar),
                     "unticking one of a card's rows in the exact list unselects the card")

        let noFans: (AppFeature) -> Bool = { $0 != .fanControl }
        suite.expect(OnboardingStartingPoint.adding(.batteryFans, to: [], isInstallable: noFans) == [.monitorPower],
                     "a Mac without fans gets the charge limit but not fan control")
        suite.expect(OnboardingStartingPoint.selected(in: [.monitorPower], isInstallable: noFans)
                        .contains(.batteryFans),
                     "and the card still reads as picked there")
        suite.expect(OnboardingStartingPoint.selected(in: [], isInstallable: { _ in false }).isEmpty,
                     "a card with nothing installable never counts as picked")
    }

    private static func reapplying(_ suite: TestSuite) {
        let defaults = OnboardingStartingPoint.defaultFeatures
        let firstRun = OnboardingStartingPoint.alreadyApplied(hasOnboarded: false, onboardingStep: 0,
                                                              installed: defaults, isInstallable: everything)
        suite.expect(firstRun.isEmpty, "a new install has applied nothing yet")
        suite.expect(OnboardingStartingPoint.enableKeys(picked: OnboardingStartingPoint.defaultSelection,
                                                        alreadyApplied: firstRun)
                        == [DefaultsKey.commandBarShortcutEnabled],
                     "continuing on first run switches the launcher's shortcut on")

        let installed = defaults.union(OnboardingStartingPoint.windows.features)
        let showAgain = OnboardingStartingPoint.alreadyApplied(hasOnboarded: true, onboardingStep: 0,
                                                               installed: installed, isInstallable: everything)
        suite.expect(showAgain == [.launcher, .menuBar, .windows],
                     "Show Again starts from what is installed now")
        suite.expect(OnboardingStartingPoint.enableKeys(picked: showAgain, alreadyApplied: showAgain).isEmpty,
                     "continuing through Show Again unchanged switches nothing back on")
        suite.expect(OnboardingStartingPoint.enableKeys(picked: showAgain.union([.homeFocus]),
                                                        alreadyApplied: showAgain).isEmpty,
                     "a newly picked card without switches adds no enable keys")
        suite.expect(OnboardingStartingPoint.enableKeys(picked: [.launcher, .menuBar],
                                                        alreadyApplied: [.menuBar])
                        == [DefaultsKey.commandBarShortcutEnabled],
                     "only cards picked in this pass switch their features on")
        let resumed = OnboardingStartingPoint.alreadyApplied(hasOnboarded: false, onboardingStep: 2,
                                                             installed: installed, isInstallable: everything)
        suite.expect(resumed == showAgain,
                     "a walkthrough resumed after a relaunch keeps what its purpose step applied")
        let keys = OnboardingStartingPoint.enableKeys(picked: Set(OnboardingStartingPoint.allCases), alreadyApplied: [])
        suite.expect(keys.count == Set(keys).count, "enable keys are written once each")
    }

    private static func launcherShortcut(_ suite: TestSuite) {
        let option = GlobalShortcut.commandBarDefault.storageValue
        let command = OnboardingLauncherShortcut.commandSpaceShortcut.storageValue
        suite.expect(OnboardingLauncherShortcut.initial(savedStorageValue: nil, takenOver: false) == .optionSpace
                     && OnboardingLauncherShortcut.initial(savedStorageValue: option, takenOver: false) == .optionSpace,
                     "a new install opens the launcher with Option-Space")
        suite.expect(OnboardingLauncherShortcut.initial(savedStorageValue: command, takenOver: true) == .commandSpace,
                     "Command-Space taken over from Spotlight reads back as that choice")
        suite.expect(OnboardingLauncherShortcut.initial(savedStorageValue: command, takenOver: false) == .current,
                     "Command-Space without the takeover is someone's own setting, kept")
        let custom = GlobalShortcut(keyCode: 40, modifiers: [.control, .option]).storageValue
        suite.expect(OnboardingLauncherShortcut.initial(savedStorageValue: custom, takenOver: false) == .current,
                     "a custom shortcut is kept")
        suite.expect(OnboardingLauncherShortcut.change(from: .optionSpace, to: .commandSpace)
                        == .init(storageValue: command, takesOverSystemShortcut: true),
                     "choosing Command-Space saves it with the Spotlight takeover opt-in")
        suite.expect(OnboardingLauncherShortcut.change(from: .commandSpace, to: .optionSpace)
                        == .init(storageValue: option, takesOverSystemShortcut: false),
                     "going back to Option-Space gives Command-Space back to Spotlight")
        suite.expect(OnboardingLauncherShortcut.allCases.allSatisfy {
                         OnboardingLauncherShortcut.change(from: $0, to: $0) == nil
                     } && OnboardingLauncherShortcut.change(from: .optionSpace, to: .current) == nil,
                     "an unchanged choice writes nothing")
    }

    private static func firstRun(_ suite: TestSuite) {
        let name = "com.sachinmitra.bento.tests.onboarding.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "onboarding defaults suite can be created")
            return
        }
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.register(defaults: AppFeature.availabilityDefaults)
        func installed() -> Set<AppFeature> {
            Set(AppFeature.allCases.filter { defaults.bool(forKey: $0.availabilityKey) })
        }

        FeaturePreset.prepareFirstRunAvailability(in: defaults)
        suite.expect(installed() == OnboardingStartingPoint.defaultFeatures,
                     "a brand-new install loads only the preselected starting points")
        suite.expect(installed().isDisjoint(with: OnboardingOptIn.features),
                     "a brand-new install leaves Recall and selection actions off")
        suite.expect(!defaults.bool(forKey: DefaultsKey.hasOnboarded),
                     "preparing a first run does not mark the walkthrough as seen")

        // An existing user: onboarded, with their own mix. Nothing changes.
        let existing: Set<AppFeature> = [.switcher, .recall, .fanControl, .scrollInverter]
        for feature in AppFeature.allCases {
            defaults.set(existing.contains(feature), forKey: feature.availabilityKey)
        }
        defaults.set(true, forKey: DefaultsKey.hasOnboarded)
        FeaturePreset.prepareFirstRunAvailability(in: defaults)
        suite.expect(installed() == existing,
                     "an existing user's features are never reshaped by a launch")

        // Someone who upgraded with no onboarding record but a feature set
        // declared in their settings file keeps those declared choices.
        defaults.removeObject(forKey: DefaultsKey.hasOnboarded)
        let declared = AppFeature.recall.availabilityKey
        FeaturePreset.prepareFirstRunAvailability(in: defaults, preserving: [declared])
        suite.expect(defaults.bool(forKey: declared),
                     "a settings file that declares Recall is honoured, never overridden")
    }

    private static func strings(_ suite: TestSuite) {
        for language in AppLanguage.allCases {
            let text = FeatureStrings.onboarding(language)
            suite.expect(OnboardingStartingPoint.allCases.allSatisfy {
                             !text.card($0).title.isEmpty && !text.card($0).detail.isEmpty
                         } && OnboardingOptIn.allCases.allSatisfy { !text.note($0).isEmpty },
                         "every card and opt-in note has text (\(language.rawValue))")
        }
        let text = OnboardingStrings.english
        suite.expect(text.note(.recall).contains("screenpipe") && text.note(.recall).contains("gigabytes")
                     && text.note(.recall).contains("downloads nothing")
                     && text.note(.recall).contains("turn it off"),
                     "Recall's note says what it relies on, roughly how big, and that it can be turned off")
        suite.expect(text.note(.selectionActions).contains("language packs")
                     && text.note(.selectionActions).contains("Ollama")
                     && text.note(.selectionActions).contains("turn this off"),
                     "selection actions say what may be downloaded and that they can be turned off")
        suite.expect(text.launcherAINote.contains("never downloads a model"),
                     "the launcher card says Bento downloads no AI model")
        suite.expect(text.keepShortcutFormat.contains("%@") && text.doneLauncherFormat.contains("%@"),
                     "the shortcut formats take the shortcut")
        suite.expect(text.permissionsLater.contains("Set Up Bento"),
                     "the permissions step points to the setup checklist for the rest")
    }
}

private extension AppFeature {
    /// Features with a hardware gate in `FeatureRuntime` (only fan control
    /// today); the app's gate itself is not in the test build.
    var isHardwareSupportedEverywhere: Bool { self != .fanControl }
}
