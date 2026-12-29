// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct SuperKeySettings: View {
    @ObservedObject private var superKey = SuperKeyService.shared
    @AppStorage(DefaultsKey.superKeyEnabled) private var enabled = false
    @AppStorage(DefaultsKey.superKeySource) private var source = SuperKeySource.capsLock
    @AppStorage(DefaultsKey.superKeyModifiers) private var modifierStorage = SuperKeySupport.defaultModifierStorageValue
    @AppStorage(DefaultsKey.superKeySoloAction) private var soloAction = SuperKeySoloAction.none
    private let text = FeatureStrings.superKey

    var body: some View {
        Form {
            Section(text.pageTitle) {
                SettingsToggle(text.enableToggle, DefaultsKey.superKeyEnabled) {
                    superKey.syncWithPreferences()
                    if enabled { Permissions.shared.guideToAccessibility() }
                }
                ChoicePicker(text.sourceKey, $source, SuperKeySource.allCases.map { (text.sourceLabel($0), $0) })
                    .onChange(of: source) { _, _ in superKey.syncWithPreferences() }
                Caption(text.enableCaption)
                Label(text.modifierKeysNote, systemImage: "info.circle").captionStyle()
                diagram
                if enabled, let failure = superKey.mappingFailure {
                    Label(text.mappingFailure(failure), systemImage: "exclamationmark.triangle.fill")
                        .captionStyle(.orange)
                } else if enabled, superKey.isPausedForApplication {
                    Label("Paused while a selected app is open",
                          systemImage: "pause.circle")
                        .captionStyle()
                } else if enabled, superKey.isRunning {
                    ActiveNowLabel("Working now")
                }
            }
            Section(text.soloSection) {
                ChoicePicker(text.soloSection, $soloAction, [
                    ("Nothing", .none), ("Turn capitals on and off", .capsLock),
                    ("Switch input source; hold for Caps Lock", .inputSource), ("Press Escape", .escape),
                ])
                .labelsHidden()
                .pickerStyle(.radioGroup)
                .onChange(of: soloAction) { _, _ in superKey.syncWithPreferences() }
                Caption("What a quick tap does when no other key is pressed.")
            }
            .disabled(!enabled)
            if enabled { MouseExceptionsList(scope: .superKey) }
            NeededPermission(.accessibility, when: enabled)
        }
        .formStyle(.grouped)
    }

    /// The whole feature in one line: the key you hold, and the keys it stands
    /// for. Dimmed while the feature is off, so the page reads the same
    /// either way without pretending to be active.
    private var diagram: some View {
        HStack(spacing: 10) {
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    if source == .capsLock {
                        Image(systemName: "capslock").font(.system(size: 11, weight: .semibold))
                    }
                    Text(text.sourceLabel(source)).font(.system(size: 12, weight: .medium))
                }
                .frame(minWidth: 84, minHeight: 30)
                .keyShape(fill: .primary.opacity(0.06), stroke: .primary.opacity(0.12))
                Text(text.holdHint).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 14)
            HStack(spacing: 5) {
                modifierKey(.shift, "⇧", "Shift")
                modifierKey(.control, "⌃", "Control")
                modifierKey(.option, "⌥", "Option")
                modifierKey(.command, "⌘", "Command")
            }
            .padding(.bottom, 14)
        }
        .opacity(enabled ? 1 : 0.5)
        .animation(.easeInOut(duration: 0.18), value: enabled)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 4)
    }

    /// One key of the set the Super Key stands for. The last key that makes a
    /// shortcut possible cannot be taken out.
    private func modifierKey(_ modifier: GlobalShortcutModifiers, _ symbol: String, _ name: String) -> some View {
        let modifiers = SuperKeySupport.modifiers(from: modifierStorage)
        let selected = modifiers.contains(modifier)
        let toggled = modifiers.symmetricDifference(modifier)
        return Button {
            guard toggled.hasPrimaryModifier else { return }
            modifierStorage = SuperKeySupport.storageValue(for: toggled)
            superKey.syncWithPreferences()
        } label: {
            Text(symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(minWidth: 30, minHeight: 30)
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .keyShape(fill: selected ? .accentColor.opacity(0.14) : .primary.opacity(0.04),
                          stroke: selected ? .accentColor.opacity(0.45) : .primary.opacity(0.1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled || (selected && !toggled.hasPrimaryModifier))
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension View {
    func keyShape(fill: Color, stroke: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return background(shape.fill(fill)).overlay(shape.strokeBorder(stroke))
    }
}
