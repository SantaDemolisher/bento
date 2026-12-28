// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct QuitProtectionSettings: View {
    @ObservedObject private var service = QuitProtectionService.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.quitProtectionQuitEnabled) private var quitEnabled = false
    @AppStorage(DefaultsKey.quitProtectionCloseEnabled) private var closeEnabled = false
    private let text = FeatureStrings.quitProtection(L10n.shared.language)

    var body: some View {
        Form {
            Section {
                Caption(text.intro)
                Label(text.accessibilityCaption, systemImage: "hand.raised.fill").captionStyle()
            }
            ForEach(QuitProtectionShortcut.allCases) { ProtectedShortcutSection(shortcut: $0) }
            if quitEnabled || closeEnabled, !permissions.accessibility {
                Section(text.accessibilityCaption) { PermissionRow(kind: .accessibility) }
            }
        }
        .formStyle(.grouped)
        .onAppear { service.syncWithPreferences() }
    }
}

extension QuitProtectionShortcut {
    /// Both shortcuts keep the same settings, under names that differ in one word.
    func key(_ setting: String) -> String {
        "quitProtection" + (self == .quit ? "Quit" : "Close") + setting
    }
}

/// How ⌘Q or ⌘W is held back, and where.
private struct ProtectedShortcutSection: View {
    let shortcut: QuitProtectionShortcut
    @ObservedObject private var service = QuitProtectionService.shared
    @AppStorage private var enabled: Bool
    @AppStorage private var mode: QuitProtectionMode
    @AppStorage private var holdDuration: Double
    @AppStorage private var doubleInterval: Double
    @AppStorage private var extraModifier: QuitProtectionExtraModifier
    @AppStorage private var scope: QuitProtectionScope
    private let text = FeatureStrings.quitProtection(L10n.shared.language)

    init(shortcut: QuitProtectionShortcut) {
        self.shortcut = shortcut
        _enabled = AppStorage(wrappedValue: false, shortcut.key("Enabled"))
        _mode = AppStorage(wrappedValue: .hold, shortcut.key("Mode"))
        _holdDuration = AppStorage(wrappedValue: QuitProtectionSupport.defaultHoldDurationMilliseconds,
                                   shortcut.key("HoldDurationMs"))
        _doubleInterval = AppStorage(wrappedValue: QuitProtectionSupport.defaultDoublePressIntervalMilliseconds,
                                     shortcut.key("DoubleIntervalMs"))
        _extraModifier = AppStorage(wrappedValue: .shift, shortcut.key("ExtraModifier"))
        _scope = AppStorage(wrappedValue: .all, shortcut.key("Scope"))
    }

    var body: some View {
        Section(shortcut.symbol) {
            SettingsToggle(text.enabled, shortcut.key("Enabled"), caption: text.enabledCaption, changed: sync)
            ChoicePicker(text.mode, $mode, [(text.hold, .hold), (text.doublePress, .doublePress),
                                            (text.extraModifier, .extraModifier)])
                .onChange(of: mode) { _, _ in sync() }
            switch mode {
            case .hold:
                milliseconds(text.holdDuration, $holdDuration, in: QuitProtectionSupport.holdDurationRange,
                             from: "250 ms", to: "2 s")
            case .doublePress:
                milliseconds(text.doublePressInterval, $doubleInterval,
                             in: QuitProtectionSupport.doublePressIntervalRange, from: "200 ms", to: "1.5 s")
            case .extraModifier:
                ChoicePicker(text.modifier, $extraModifier, [("\(text.shiftKey) (⇧)", .shift),
                                                             ("\(text.optionKey) (⌥)", .option),
                                                             ("\(text.controlKey) (⌃)", .control)])
                    .onChange(of: extraModifier) { _, _ in sync() }
                Caption((extraModifier == .shift ? "⇧" : extraModifier == .option ? "⌥" : "⌃") + shortcut.symbol)
            }
            ChoicePicker(text.appScope, $scope, [(text.allApps, .all), (text.selectedOnly, .selectedOnly),
                                                 (text.allExceptSelected, .allExceptSelected)])
                .onChange(of: scope) { _, _ in sync() }
            if scope != .all { apps }
            SettingsToggle(text.feedback, shortcut.key("ShowFeedback"), changed: sync)
        }
    }

    private var apps: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(text.exceptions).font(.subheadline.weight(.semibold))
            let listed = service.exceptions(for: shortcut)
            if listed.isEmpty { Caption(text.noExceptions) }
            AppRows(bundleIDs: listed, iconSize: 20, removeLabel: L10n.shared.s.actionRemove) {
                service.removeException($0, for: shortcut)
            }
            AppAddButton(title: text.addApp, listed: listed) { service.addException($0, for: shortcut) }
        }
        .disabled(!enabled)
    }

    @ViewBuilder
    private func milliseconds(_ title: String, _ value: Binding<Double>, in range: ClosedRange<Double>,
                              from low: String, to high: String) -> some View {
        Slider(value: value, in: range, step: 50) {
            Text(title)
        } minimumValueLabel: {
            Text(low).font(.caption2)
        } maximumValueLabel: {
            Text(high).font(.caption2)
        }
        .onChange(of: value.wrappedValue) { _, _ in sync() }
        Caption("\(Int(value.wrappedValue.rounded())) ms")
    }

    private func sync() { service.syncWithPreferences() }
}
