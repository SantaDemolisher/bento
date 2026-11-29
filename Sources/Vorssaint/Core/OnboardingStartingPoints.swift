// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Carbon.HIToolbox
import Foundation

/// Bento: onboarding — the first-run walkthrough's starting points. Each card
/// says what someone wants Bento for and installs only the features that
/// serve it. Cards combine freely; the exact feature list under them stays
/// for fine control. Pure, so the mapping and the first-run rules are tested
/// without a window.
enum OnboardingStartingPoint: String, CaseIterable, Identifiable {
    case launcher, menuBar, batteryFans, aiUsage, homeFocus, windows, filesLinks

    var id: String { rawValue }

    /// What a new install starts with, and what the walkthrough preselects.
    static let defaultSelection: Set<OnboardingStartingPoint> = [.launcher, .menuBar]

    /// The features installed before the walkthrough's first screen, so the
    /// preselected cards match what is actually loaded.
    static var defaultFeatures: Set<AppFeature> {
        Set(defaultSelection.flatMap(\.features))
    }

    /// The features each card installs. Recall and anything else that relies
    /// on downloads or extra software never appears here: those are
    /// `OnboardingOptIn` and only install when picked one by one.
    var features: Set<AppFeature> {
        switch self {
        case .launcher:
            return [.commandBar]
        case .menuBar:
            // Overview and Today lead the panel; the rows they summarise
            // come from these features.
            return [.menuBarClock, .wifiPanel, .bluetoothPanel, .mixer,
                    .monitorCPU, .monitorGPU, .monitorMemory,
                    .monitorNetwork, .monitorDisk, .monitorPower]
        case .batteryFans:
            // The charge limit lives with the battery monitor.
            return [.monitorPower, .fanControl]
        case .aiUsage:
            return [.agentUsage]
        case .homeFocus:
            return [.homeRoutines, .focus, .keepAwake]
        case .windows:
            return [.switcher, .windowLayout, .dockPreview, .dockClick, .windowMaximizer]
        case .filesLinks:
            return [.clipboardHistory, .fileTools, .browserRouting]
        }
    }

    /// Switches turned on when the card is newly picked, so its features work
    /// at once instead of arriving as more toggles to find.
    var enableKeys: [String] {
        switch self {
        case .launcher:
            return [DefaultsKey.commandBarShortcutEnabled]
        case .windows:
            return FeaturePreset.windows.enableKeys
        case .menuBar, .batteryFans, .aiUsage, .homeFocus, .filesLinks:
            return []
        }
    }

    var symbolName: String {
        switch self {
        case .launcher: return "command"
        case .menuBar: return "menubar.rectangle"
        case .batteryFans: return "battery.75percent"
        case .aiUsage: return AppFeature.agentUsage.symbolName
        case .homeFocus: return "house.fill"
        case .windows: return "macwindow.on.rectangle"
        case .filesLinks: return "doc.on.clipboard"
        }
    }

    /// Charge limit and fan control write to the SMC through a privileged
    /// helper that macOS asks the person to approve on first use.
    var needsHelperApproval: Bool { self == .batteryFans }

    /// The card's features this Mac can install. A card with none (fan
    /// control alone on a Mac without fans) cannot be picked.
    func installableFeatures(_ isInstallable: (AppFeature) -> Bool) -> Set<AppFeature> {
        features.filter(isInstallable)
    }

    /// Cards whose installable features are all chosen. Derived rather than
    /// stored, so ticking rows in the exact list keeps the cards honest.
    static func selected(in chosen: Set<AppFeature>,
                         isInstallable: (AppFeature) -> Bool) -> Set<OnboardingStartingPoint> {
        Set(allCases.filter { point in
            let features = point.installableFeatures(isInstallable)
            return !features.isEmpty && features.isSubset(of: chosen)
        })
    }

    static func adding(_ point: OnboardingStartingPoint, to chosen: Set<AppFeature>,
                       isInstallable: (AppFeature) -> Bool) -> Set<AppFeature> {
        chosen.union(point.installableFeatures(isInstallable))
    }

    /// Removes a card's features, except those another chosen card shares
    /// (the battery monitor belongs to both the menu bar and battery cards).
    static func removing(_ point: OnboardingStartingPoint, from chosen: Set<AppFeature>,
                         isInstallable: (AppFeature) -> Bool) -> Set<AppFeature> {
        let others = selected(in: chosen, isInstallable: isInstallable).subtracting([point])
        let shared = Set(others.flatMap { $0.installableFeatures(isInstallable) })
        return chosen.subtracting(point.features.subtracting(shared))
    }

    /// The cards whose choice was already applied when the walkthrough
    /// opened. A brand-new install has applied nothing yet, even though its
    /// default features are preinstalled, so the default cards still switch
    /// their features on. "Show Again" and a walkthrough resumed after a
    /// relaunch have, so continuing changes nothing the person set since.
    static func alreadyApplied(hasOnboarded: Bool, onboardingStep: Int,
                               installed: Set<AppFeature>,
                               isInstallable: (AppFeature) -> Bool) -> Set<OnboardingStartingPoint> {
        guard hasOnboarded || onboardingStep >= 2 else { return [] }
        return selected(in: installed, isInstallable: isInstallable)
    }

    /// Enable keys for the cards picked in this pass only, in card order.
    static func enableKeys(picked: Set<OnboardingStartingPoint>,
                           alreadyApplied: Set<OnboardingStartingPoint>) -> [String] {
        var seen = Set<String>()
        return allCases
            .filter { picked.contains($0) && !alreadyApplied.contains($0) }
            .flatMap(\.enableKeys)
            .filter { seen.insert($0).inserted }
    }
}

/// Features that rely on extra software or downloads. They are never part of
/// a starting point, a hub preset or a new install, never preselected, and
/// when picked the walkthrough says plainly what they need. Bento itself
/// downloads nothing for any of them.
enum OnboardingOptIn: String, CaseIterable, Identifiable {
    /// Screen history read from screenpipe, a separate recorder the person
    /// installs and runs; it records continuously and keeps gigabytes.
    case recall
    /// Translate uses Apple's on-device language packs, which macOS offers
    /// to download per language; Rewrite uses a local Ollama model.
    case selectionActions

    var id: String { rawValue }

    var feature: AppFeature {
        switch self {
        case .recall: return .recall
        case .selectionActions: return .selectionActions
        }
    }

    static var features: Set<AppFeature> { Set(allCases.map(\.feature)) }

    static func optIn(for feature: AppFeature) -> OnboardingOptIn? {
        allCases.first { $0.feature == feature }
    }
}

/// The launcher's shortcut choice on its card: Bento's own ⌥Space, or ⌘Space
/// taken over from Spotlight through the existing opt-in. A shortcut the
/// person set themselves shows as "keep" and is never overwritten.
enum OnboardingLauncherShortcut: String, CaseIterable, Identifiable {
    case optionSpace, commandSpace, current

    var id: String { rawValue }

    static let commandSpaceShortcut = GlobalShortcut(keyCode: Int64(kVK_Space), modifiers: [.command])

    var shortcut: GlobalShortcut? {
        switch self {
        case .optionSpace: return .commandBarDefault
        case .commandSpace: return Self.commandSpaceShortcut
        case .current: return nil
        }
    }

    static func initial(savedStorageValue: String?, takenOver: Bool) -> OnboardingLauncherShortcut {
        let saved = savedStorageValue.flatMap(GlobalShortcut.init(storageValue:)) ?? .commandBarDefault
        if saved == .commandBarDefault { return .optionSpace }
        if saved == commandSpaceShortcut && takenOver { return .commandSpace }
        return .current
    }

    struct Change: Equatable {
        let storageValue: String
        let takesOverSystemShortcut: Bool
    }

    /// What to write when the person changed the choice; nothing otherwise,
    /// so replaying the walkthrough never resets a shortcut.
    static func change(from initial: OnboardingLauncherShortcut,
                       to chosen: OnboardingLauncherShortcut) -> Change? {
        guard chosen != initial, let shortcut = chosen.shortcut else { return nil }
        return Change(storageValue: shortcut.storageValue,
                      takesOverSystemShortcut: chosen == .commandSpace)
    }
}
