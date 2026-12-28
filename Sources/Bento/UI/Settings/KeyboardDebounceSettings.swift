// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct KeyboardDebounceSettings: View {
    @ObservedObject private var debounce = KeyboardDebounceService.shared
    @AppStorage(DefaultsKey.keyboardDebounceEnabled) private var enabled = false
    @AppStorage(DefaultsKey.keyboardDebounceWindowMs) private var globalWindow = Defaults.defaultKeyboardDebounceWindowMs
    @AppStorage(DefaultsKey.keyboardDebounceKeyWindows) private var keyWindowsRaw = ""
    @State private var selectedKeyCode: Int64?
    @State private var selectedWindow = Defaults.defaultKeyboardDebounceWindowMs
    private let s = L10n.shared.s

    var body: some View {
        Form {
            Section(s.keyDebounceName) {
                SettingsToggle(s.keyDebounceEnable, DefaultsKey.keyboardDebounceEnabled, caption: s.keyDebounceCaption) {
                    debounce.syncWithPreferences()
                    if enabled { Permissions.shared.guideToAccessibility() }
                }
                if enabled, debounce.isRunning { ActiveNowLabel(s.keyDebounceActiveNow) }
                stepper($globalWindow) {
                    HStack {
                        Text(s.keyDebounceGlobalWindow)
                        Spacer()
                        milliseconds(globalWindow)
                    }
                }
                .disabled(!enabled)
            }
            Section(s.keyDebouncePerKeySection) {
                Caption(s.keyDebouncePerKeyCaption)
                HStack(spacing: 8) {
                    Picker(s.keyDebounceKeyLabel, selection: $selectedKeyCode) {
                        Text(s.keyDebounceKeyLabel).tag(Int64?.none)
                        ForEach(KeyboardDebounceKeyCatalog.common) { Text($0.label).tag(Optional($0.code)) }
                    }
                    .frame(minWidth: 160)
                    stepper($selectedWindow) { Text("\(selectedWindow) ms").monospacedDigit() }
                    Button(s.keyDebounceAddKey) {
                        if let selectedKeyCode { setWindow(selectedWindow, for: selectedKeyCode) }
                    }
                    .disabled(!enabled || selectedKeyCode == nil)
                }
                if keyWindows.isEmpty {
                    Text(s.keyDebounceNoOverrides).font(.caption).foregroundStyle(.tertiary)
                }
                ForEach(keyWindows.sorted { label($0.key) < label($1.key) }, id: \.key) { keyCode, window in
                    HStack(spacing: 8) {
                        Text(label(keyCode))
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 70, alignment: .leading)
                        stepper(Binding(get: { window }, set: { setWindow($0, for: keyCode) })) {
                            milliseconds(window)
                        }
                        Button { setWindow(nil, for: keyCode) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help(s.keyDebounceRemoveKey)
                    }
                }
            }
            .disabled(!enabled)
            NeededPermission(.accessibility, when: enabled)
        }
        .formStyle(.grouped)
        .sanitizing($globalWindow, Defaults.sanitizedKeyboardDebounceWindow, changed: debounce.syncWithPreferences)
    }

    private func stepper(_ value: Binding<Int>, @ViewBuilder label: () -> some View) -> some View {
        Stepper(value: value, in: Defaults.allowedKeyboardDebounceWindowRange,
                step: Defaults.keyboardDebounceWindowStep, label: label)
    }

    private func milliseconds(_ value: Int) -> some View {
        Text("\(value) ms").foregroundStyle(.secondary).monospacedDigit()
    }

    private func label(_ keyCode: Int64) -> String { KeyboardDebounceKeyCatalog.label(for: keyCode) }

    private var keyWindows: [Int64: Int] { KeyboardDebounceConfig.decodeKeyWindows(keyWindowsRaw) }

    private func setWindow(_ value: Int?, for keyCode: Int64) {
        var windows = keyWindows
        windows[keyCode] = value.map(Defaults.sanitizedKeyboardDebounceWindow)
        keyWindowsRaw = KeyboardDebounceConfig.encodeKeyWindows(windows)
        debounce.syncWithPreferences()
    }
}
