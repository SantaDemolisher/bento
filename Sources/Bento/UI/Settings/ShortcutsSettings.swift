// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The central editor for every global shortcut belonging to an installed
/// feature. It writes the same preferences as each feature page, so there is
/// still one setting and one registration path for every action.
struct ShortcutsSettings: View {
    /// A feature's rows inside one group. Brightness has a row in two groups,
    /// and each opens on its own.
    struct Slot: Hashable {
        let group: FeatureGroup
        let feature: AppFeature
    }

    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var superKey = SuperKeyService.shared
    @ObservedObject private var router = SettingsRouter.shared
    @AppStorage(DefaultsKey.keyboardBrightnessShortcutsEnabled) private var keyboardLightEnabled = false
    @State private var expanded: Set<Slot> = [Slot(group: .tools, feature: .screenshot)]
    @State private var showsAppShortcuts = false
    private let s = L10n.shared.s
    private let hub = FeatureStrings.hub(L10n.shared.language)
    private let commandBar = FeatureStrings.commandBar(L10n.shared.language)

    var body: some View {
        let roles = GlobalShortcutRole.availableRoles(isAvailable: { $0.isAvailable }).filter {
            !$0.isKeyboardBrightness || BrightnessService.keyboardLightIsSupported
        }
        Form {
            Section { Caption(s.shortcutsPageCaption) }
            ForEach(FeatureGroup.allCases, id: \.self) { group in
                let shown = AppFeature.allCases.filter { !Self.rows($0, in: group, of: roles).isEmpty }
                if !shown.isEmpty {
                    Section(CommandBarCatalog.groupTitle(group, hub: hub)) {
                        ForEach(shown, id: \.self) { feature in
                            featureRows(Slot(group: group, feature: feature),
                                        Self.rows(feature, in: group, of: roles))
                        }
                    }
                }
            }
            if AppFeature.commandBar.isAvailable {
                Section {
                    Button { showsAppShortcuts = true } label: {
                        Label(commandBar.appCenterTitle, systemImage: "app.badge")
                    }
                    Caption(commandBar.appCenterCaption)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: revealKeyboardBrightnessShortcuts)
        .onChange(of: router.requestID) { _, _ in revealKeyboardBrightnessShortcuts() }
        .sheet(isPresented: $showsAppShortcuts) { CommandBarAppShortcutsView() }
    }

    enum Row: Hashable {
        case action(WindowLayoutAction)
        case role(GlobalShortcutRole)
        /// Each wheel answers to the shortcut saved in its own profile, and the
        /// radial menu's role key only seeds the first wheel until one is
        /// saved. A recorder for that key would then show a combination no
        /// wheel uses and change nothing, so this row lists what the wheels
        /// answer to and leaves the change to the Radial menu page.
        case wheels

        var isActive: Bool {
            switch self {
            case .action(let action):
                return UserDefaults.standard.bool(forKey: DefaultsKey.windowLayoutShortcutsEnabled)
                    && action.savedShortcut != nil
            case .role(let role):
                return role.assignedShortcut() != nil && Self.isOn(role)
            case .wheels:
                return !RadialMenuSupport.profileShortcuts().isEmpty && Self.isOn(.radialMenu)
            }
        }

        private static func isOn(_ role: GlobalShortcutRole) -> Bool {
            role.requiredEnableKeys.allSatisfy { UserDefaults.standard.bool(forKey: $0) }
        }
    }

    /// The shortcuts a feature lists in one group. Every capture tool's go
    /// into the screenshot slot together, the way they share a page.
    static func rows(_ feature: AppFeature, in group: FeatureGroup, of roles: [GlobalShortcutRole]) -> [Row] {
        if feature == .screenshot {
            return group == .tools ? GlobalShortcutRole.captureRoles(in: roles).map(Row.role) : []
        }
        if GlobalShortcutRole.captureFeatures.contains(feature) { return [] }
        let actions = feature == .windowLayout && group == .windowsDock && feature.isAvailable
            ? WindowLayoutAction.shortcutActions.map(Row.action) : []
        return actions + roles.filter { $0.feature == feature && $0.group == group }
            .map { $0 == .radialMenu ? .wheels : .role($0) }
    }

    @ViewBuilder
    private func featureRows(_ slot: Slot, _ rows: [Row]) -> some View {
        let isKeyboardLight = slot == Slot(group: .mouseKeyboard, feature: .brightness)
        if rows.count > 1 || slot.feature == .screenshot {
            if isKeyboardLight {
                header(slot, rows, title: FeatureStrings.brightness(L10n.shared.language).keyboardLight,
                       symbolName: "keyboard")
                    .settingsSectionAnchor(.keyboardBrightnessShortcuts)
            } else {
                header(slot, rows, title: slot.feature == .screenshot
                       ? FeatureStrings.screenshot(L10n.shared.language).screenCaptureTitle
                       : slot.feature.hubTitle(s, hub: hub), symbolName: slot.feature.symbolName)
            }
            if expanded.contains(slot) {
                Group {
                    if isKeyboardLight {
                        KeyboardBrightnessShortcutToggle()
                    } else if slot.feature == .brightness {
                        DisplayBrightnessShortcutControls(showsShortcutRows: false)
                    }
                    ForEach(rows, id: \.self) { row($0, isAlone: false) }
                }
                .disclosureIndent()
            }
        } else if let only = rows.first {
            row(only, isAlone: true)
        }
    }

    private func header(_ slot: Slot, _ rows: [Row], title: String, symbolName: String) -> some View {
        DisclosureHeaderRow(isExpanded: $expanded.contains(slot)) {
            ShortcutRowLabel(title: title, symbolName: symbolName, isActive: rows.contains(where: \.isActive))
            Spacer()
            Text("\(rows.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
    }

    /// `isAlone` names the feature too, for a row with no heading above it.
    @ViewBuilder
    private func row(_ row: Row, isAlone: Bool) -> some View {
        let superKeyModifiers = superKey.isRunning ? superKey.modifiers : nil
        switch row {
        case .action(let action):
            ShortcutRecorderRow(.windowLayout(action), superKeyModifiers: superKeyModifiers) {
                ShortcutRowLabel(title: action.title(FeatureStrings.windowLayout(L10n.shared.language)),
                                 symbolName: AppFeature.windowLayout.symbolName, isActive: row.isActive)
            }
        case .wheels: WheelShortcutsRow()
        case .role(let role):
            let title = role.title(s)
            let feature = role.feature.hubTitle(s, hub: hub)
            ShortcutRecorderRow(.role(role, additionalConflict: WindowLayoutService.shared.shortcutConflictTitle,
                                      sync: { FeatureRuntime.shared.sync(role.availabilityFeatures) }),
                                isEnabled: !role.isKeyboardBrightness || keyboardLightEnabled,
                                superKeyModifiers: superKeyModifiers,
                                reservesClearButtonSpace: role.feature == .windowLayout) {
                ShortcutRowLabel(
                    title: title,
                    symbolName: role == .screenshotScrolling ? ScreenCaptureTool.scrolling.systemImageName
                        : role.isKeyboardBrightness ? "keyboard" : role.feature.symbolName,
                    contextLabel: isAlone && title != feature ? feature : nil,
                    isActive: row.isActive)
            }
        }
    }

    private func revealKeyboardBrightnessShortcuts() {
        guard router.destination == FeatureSettingsDestination(
            .shortcuts, sectionAnchor: .keyboardBrightnessShortcuts) else { return }
        expanded.insert(Slot(group: .mouseKeyboard, feature: .brightness))
    }
}

/// What the radial menu's wheels answer to, with the way to their page.
struct WheelShortcutsRow: View {
    var body: some View {
        let s = L10n.shared.s
        let shortcuts = RadialMenuSupport.profileShortcuts().map(\.displayString)
        let feature = AppFeature.radialMenu
        HStack(alignment: .top, spacing: 8) {
            ShortcutRowLabel(title: GlobalShortcutRole.radialMenu.title(s), symbolName: feature.symbolName,
                             isActive: ShortcutsSettings.Row.wheels.isActive)
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(shortcuts.isEmpty ? s.shortcutNone : shortcuts.joined(separator: "\n"))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                Button(FeatureStrings.radialMenu(L10n.shared.language).manageButton) {
                    SettingsRouter.shared.request(feature.settingsDestination, sidebarFeature: feature)
                }
            }
        }
    }
}

private struct KeyboardBrightnessShortcutToggle: View {
    @ObservedObject private var brightness = BrightnessService.shared
    @AppStorage(DefaultsKey.keyboardBrightnessShortcutsEnabled) private var isOn = false

    var body: some View {
        SettingsToggle(FeatureStrings.brightness(L10n.shared.language).keyboardBrightnessShortcuts,
                       DefaultsKey.keyboardBrightnessShortcutsEnabled, changed: brightness.syncWithPreferences)
        if isOn, brightness.keyboardBrightnessShortcutRegistrationFailed { ShortcutUnavailable() }
    }
}
