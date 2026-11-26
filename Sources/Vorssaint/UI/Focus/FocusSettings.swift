// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

enum FocusSettingsTab: String, CaseIterable, Identifiable {
    case session = "Session", rules = "Block Rules", screenTime = "Screen Time"
    var id: Self { self }
}

struct FocusSettings: View {
    @ObservedObject var service = FocusService.shared
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var hard = FocusHardBlockClient.shared
    var readsHelperStatus = true

    private var text: FocusSettingsStrings { .localized(l10n.language) }

    static func open(_ tab: FocusSettingsTab = .session) {
        FocusService.shared.settingsTab = tab
        SettingsRouter.shared.request(FeatureSettingsDestination(.focus))
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack(spacing: 12) {
                    Image(systemName: "scope")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(.indigo)
                        .frame(width: 46, height: 46)
                        .background(.indigo.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(text.title).font(.title2.bold())
                        Text("Sessions, distractions, and time on this Mac.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Picker("Focus settings", selection: $service.settingsTab) {
                    ForEach(FocusSettingsTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                switch service.settingsTab {
                case .session: sessionSettings
                case .rules: FocusRuleSettings(service: service)
                case .screenTime: FocusUsageView(service: service)
                }
            }
            .frame(maxWidth: 660)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            // Reading status can connect to an existing helper. Registration
            // occurs solely from the explicit Hard Lock setup control.
            if readsHelperStatus { hard.refresh() }
        }
        .onChange(of: permissions.accessibility) { _, _ in service.sync() }
    }

    private var sessionSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: text.intention) {
                TextField("What do you want to work on?", text: service.binding(\.intention))
                    .accessibilityLabel("Your intention")
                Text("Your intention appears in the Focus panel, on the Island timer, and during mindful pauses.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SettingsCard(title: text.session) {
                FocusSessionControls(service: service, expanded: true)
                Divider()
                Toggle("Apply enabled block rules during focus", isOn: service.binding(\.blocksDuringSessions))
                Text("You can also apply selected rules on a schedule.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            FocusHardBlockSettings(service: service)
            SettingsCard(title: text.agenda) {
                Toggle("Show today’s Calendar events", isOn: service.binding(\.showsAgenda))
                if service.configuration.showsAgenda {
                    FocusAgendaRows(agenda: service.agenda, maxItems: 5)
                }
            }
            SettingsCard(title: text.doNotDisturb) {
                Text("Create two shortcuts in Apple Shortcuts, one to turn Do Not Disturb on and one to turn it off. Bento runs them when focus begins and when it pauses or ends.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Start shortcut name", text: service.binding(\.flipDNDOn))
                    .accessibilityLabel("Start shortcut name")
                TextField("End shortcut name", text: service.binding(\.flipDNDOff))
                    .accessibilityLabel("End shortcut name")
            }
            eyeBreakSettings
            history
        }
    }

    private var eyeBreakSettings: some View {
        SettingsCard(title: text.eyeBreaks) {
            Toggle("Remind me to look away from the screen", isOn: Binding(
                get: { service.configuration.eyeBreakMinutes != nil },
                set: { enabled in service.update { $0.eyeBreakMinutes = enabled ? 20 : nil } }
            ))
            if let minutes = service.configuration.eyeBreakMinutes {
                Stepper("Every \(minutes) minutes of active use", value: Binding(
                    get: { service.configuration.eyeBreakMinutes ?? 20 },
                    set: { value in service.update { $0.eyeBreakMinutes = value } }
                ), in: 5...60)
                Stepper("Break lasts \(service.configuration.eyeBreakSeconds ?? 20) seconds", value: Binding(
                    get: { service.configuration.eyeBreakSeconds ?? 20 },
                    set: { value in service.update { $0.eyeBreakSeconds = value } }
                ), in: 10...120, step: 5)
                Toggle("Hide Skip and Snooze", isOn: Binding(
                    get: { service.configuration.strictEyeBreaks == true },
                    set: { enabled in service.update { $0.strictEyeBreaks = enabled } }
                ))
                Text("Bento pauses the interval during sleep and extended inactivity.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Allow Fallback Notifications") { Notifier.requestPermission() }.buttonStyle(.link)
            }
        }
    }

    private var history: some View {
        SettingsCard(title: text.sessionHistory) {
            let sessions = service.historySnapshot().sessions.reversed()
            if sessions.isEmpty {
                Label("Focus periods appear here after they end.", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(Array(sessions.prefix(15))) { record in
                    HStack {
                        Image(systemName: record.completed ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(record.completed ? Color.indigo : .secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.pomodoro ? "Pomodoro" : "Focus")
                            Text(record.startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(FocusDisplay.duration(record.seconds))
                            .monospacedDigit().foregroundStyle(.secondary)
                        Text(record.completed ? "Complete" : "Ended early")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

extension FocusService {
    func binding<Value>(_ key: WritableKeyPath<FocusConfiguration, Value>) -> Binding<Value> {
        Binding(get: { self.configuration[keyPath: key] },
                set: { value in self.update { $0[keyPath: key] = value } })
    }
}

enum FocusDisplay {
    static func duration(_ seconds: TimeInterval) -> String {
        let duration = Duration.seconds(max(0, seconds))
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        return duration.formatted(.units(allowed: units, width: .abbreviated, maximumUnitCount: 2,
                                         fractionalPart: .hide(rounded: .down)))
    }

    static func pickApp(completion: @escaping (String, String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Choose an app for Focus"
        panel.prompt = "Choose App"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let choose: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
            completion(id, InstalledApps.displayName(fromFinderName: FileManager.default.displayName(atPath: url.path)))
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: choose) }
        else { panel.begin(completionHandler: choose) }
    }
}


struct FocusDurationPicker: View {
    @Binding var minutes: Int

    var body: some View {
        HStack(spacing: 8) {
            Text("Duration")
            Menu {
                ForEach([5, 10, 15, 25, 30, 45, 60, 90, 120, 180], id: \.self) { preset in
                    Button("\(preset) min") { minutes = preset }
                }
            } label: {
                Text("\(minutes) min").monospacedDigit()
            }
            .fixedSize()
            .accessibilityLabel("Duration")
            Stepper("Adjust by one minute", value: $minutes, in: 1...180)
                .labelsHidden()
                .help("Adjust by one minute")
        }
    }
}
