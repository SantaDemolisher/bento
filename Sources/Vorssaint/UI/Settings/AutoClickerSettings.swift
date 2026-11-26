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
                Stepper("Interval · \(configuration.intervalMS) ms",
                        value: $configuration.intervalMS, in: 25...60_000, step: 25)
                Stepper("Start delay · \(configuration.startDelaySeconds) sec",
                        value: $configuration.startDelaySeconds, in: 0...30)
                Stepper(configuration.countLimit == 0 ? "Click limit · Off" : "Click limit · \(configuration.countLimit)",
                        value: $configuration.countLimit, in: 0...100_000)
                Stepper(configuration.timeLimitSeconds == 0 ? "Time limit · Off" : "Time limit · \(configuration.timeLimitSeconds) sec",
                        value: $configuration.timeLimitSeconds, in: 0...86_400)
            }
            .disabled(clicker.state != .idle)
            Divider()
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
}

struct AutoClickerRunControls: View {
    @ObservedObject private var clicker = AutoClickerService.shared
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        HStack(spacing: 8) {
            if clicker.state != .idle {
                Text(clicker.state == .countdown ? "Starting…" : "\(clicker.count) clicks")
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
                    else if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
                    else { clicker.start() }
                }
                .buttonStyle(.bordered)
            }
        }
    }
}
