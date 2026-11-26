// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct AutoClickerSettings: View {
    @ObservedObject private var clicker = AutoClickerService.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.autoClickerConfiguration) private var stored = Data()
    @State private var configuration = AutoClickerConfiguration()

    var body: some View {
        SettingsCard {
            HStack(spacing: 12) {
                Image(systemName: "cursorarrow.click.2")
                    .foregroundStyle(.tint)
                    .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Auto Clicker").font(.headline)
                    Text("Start a timed sequence of clicks at your pointer or a fixed spot.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                AutoClickerRunControls()
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Picker("Click", selection: $configuration.click) {
                    ForEach(AutoClickerConfiguration.Click.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Position", selection: $configuration.position) {
                    ForEach(AutoClickerConfiguration.Position.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                    GridRow {
                        quantity("Interval", value: $configuration.intervalMS, unit: "ms")
                        quantity("Start delay", value: $configuration.startDelaySeconds, unit: "sec")
                    }
                    GridRow {
                        quantity("Click limit", value: $configuration.countLimit, unit: "clicks")
                        quantity("Time limit", value: $configuration.timeLimitSeconds, unit: "sec")
                    }
                }
                Text("Set one limit to 0 to use only the other.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(clicker.state != .idle)
            Divider()
            ShortcutPreferenceRow(role: .autoClicker, isEnabled: clicker.state == .idle,
                                  label: "Start / Stop Shortcut") {
                clicker.syncWithPreferences()
            }
            if !permissions.accessibility {
                PermissionRow(kind: .accessibility)
            }
            if clicker.hotkeyReady {
                Label("Press Esc or \(clicker.shortcutLabel) to stop immediately.", systemImage: "stop.circle")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Label("The start and stop shortcut is unavailable. Esc still stops a run.", systemImage: "stop.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .onChange(of: stored, initial: true) { _, data in
            let decoded = AutoClickerConfiguration.decode(data)
            if decoded != configuration { configuration = decoded }
        }
        .onChange(of: configuration) { _, value in
            if let data = try? JSONEncoder().encode(value.sanitized), data != stored { stored = data }
        }
    }

    private func quantity(_ title: String, value: Binding<Int>, unit: String) -> some View {
        HStack(spacing: 7) {
            Text(title)
            Spacer(minLength: 3)
            TextField(title, value: value, format: .number.grouping(.never))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 64)
            Text(unit).foregroundStyle(.secondary).fixedSize().frame(minWidth: 44, alignment: .leading)
        }
    }
}

struct AutoClickerRunControls: View {
    @ObservedObject private var clicker = AutoClickerService.shared
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        HStack(spacing: 8) {
            if clicker.state != .idle {
                Text(clicker.state == .countdown ? "Starting in \(clicker.countdownSeconds)s" : "\(clicker.count) clicks")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("Stop", role: .destructive) { clicker.stop() }
                    .buttonStyle(.borderedProminent).tint(.red)
            } else {
                if let status = clicker.status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Button("Start") {
                    if !permissions.accessibility { permissions.requestAccessibility() }
                    else if CGPreflightListenEventAccess() || CGRequestListenEventAccess() { clicker.start() }
                    else { clicker.stop(message: "Enable Bento in Privacy & Security → Input Monitoring.") }
                }
                .buttonStyle(.bordered)
            }
        }
    }
}
