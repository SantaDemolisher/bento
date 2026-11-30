// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

struct ChargingSettings: View {
    @ObservedObject private var service = PowerControlService.shared
    @State private var showSetup = false
    @State private var editingTask: ScheduledTask?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ChargingPolicySettings(
                status: ChargeControlStatus(service),
                preferences: Binding(get: { service.preferences }, set: { value in service.update { $0 = value } }),
                toggleEnabled: service.setEnabled,
                authorize: { showSetup = true },
                lastCalibration: service.lastCalibration)
            ChargeScheduleSettings(
                tasks: service.schedule, log: service.scheduleLog, catchUp: service.preferences.catchUp,
                toggleCatchUp: { value in service.update { $0.catchUp = value } },
                edit: { editingTask = $0 }, update: service.upsert, remove: service.removeSchedule)
        }
        .onAppear { service.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in service.refresh() }
        .sheet(isPresented: $showSetup) {
            ChargeHelperSetup(access: service.access, authorize: service.authorize)
        }
        .sheet(item: $editingTask) { task in
            ChargeScheduleEditor(task: task, backend: service.capabilities.backend, save: service.upsert)
        }
    }
}

struct ChargingPolicySettings: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnitRaw = TemperatureUnit.localeDefault().rawValue
    private var temperatureUnit: TemperatureUnit { TemperatureUnit(rawValue: temperatureUnitRaw) ?? .localeDefault() }
    let status: ChargeControlStatus
    @Binding var preferences: ChargingPreferences
    let toggleEnabled: (Bool) -> Void
    let authorize: () -> Void
    var lastCalibration: Date?

    var body: some View {
        let strings = ChargingSettingsStrings.localized(l10n.language)
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: strings.charging) {
                SettingsRow(symbol: "battery.75percent", title: strings.manageCharging,
                            caption: status.subtitle) {
                    if status.access == .ready {
                        Toggle(strings.manageCharging,
                               isOn: Binding(get: { status.enabled }, set: toggleEnabled))
                            .labelsHidden()
                            .disabled(!status.enabled && (!status.verifiedHelper || status.conflict != nil || status.backend == nil))
                    } else {
                        Button(status.access == .approval ? "Approve…" : (status.access == .update ? "Update…" : "Set Up…"),
                               action: authorize)
                    }
                }
                Divider()
                limitControl(label: "Charge limit",
                             value: Binding(get: { ChargeLimitRange.clamp(preferences.limit, backend: status.backend) },
                                            set: { preferences.limit = $0 }),
                             range: ChargeLimitRange.range(for: status.backend), unit: "%")
                    .disabled(status.calibration != nil)
                if status.backend == .native {
                    Label("On this Mac, Bento sets macOS's own charge limit, which goes from 80% to 100%.",
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if preferences.limit < 50 {
                    Label("A low limit leaves less reserve when you unplug.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Discharge to the limit when connected above it", isOn: $preferences.automaticDischarge)
                    .disabled(!status.canDischarge)
                let limit = ChargeLimitRange.clamp(preferences.limit, backend: status.backend)
                let band = ChargeLimitRange.sailingBand(30, limit: limit, backend: status.backend)
                Toggle("Sailing mode", isOn: $preferences.sailing)
                    .disabled(band == 0 || limit == 100)
                if preferences.sailing, band > 0, limit < 100 {
                    if band == 1 {
                        Text("Resume after dropping by 1%").font(.callout)
                    } else {
                        limitControl(label: "Resume after dropping by",
                                     value: Binding(get: { min(band, preferences.sailingBand) }, set: { preferences.sailingBand = $0 }),
                                     range: 1...band, unit: "%")
                    }
                }
                Toggle("Pause charging when the battery gets hot", isOn: $preferences.heatProtection)
                if preferences.heatProtection {
                    // Each step changes the stored whole-Celsius threshold.
                    limitControl(label: "Pause at", value: $preferences.maximumTemperature, range: 25...50) {
                        MetricFormat.temperature(Double($0), unit: temperatureUnit)
                    }
                }
            }

            SettingsCard(title: strings.powerSources) {
                Picker("On battery", selection: $preferences.batteryMode) {
                    powerModes
                }
                Picker("On power adapter", selection: $preferences.adapterMode) {
                    powerModes
                }
                Picker("MagSafe light", selection: $preferences.ledMode) {
                    ForEach(ChargeLEDMode.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!status.hasMagSafeLED)
                Divider()
                Toggle("Keep the Mac awake until the charge limit", isOn: Binding(
                    get: { preferences.keepAwakeUntilLimit },
                    set: { value in
                        preferences.keepAwakeUntilLimit = value
                        if value { preferences.pauseWhileSleeping = false }
                    }))
                Toggle("Pause charging while asleep", isOn: Binding(
                    get: { preferences.pauseWhileSleeping },
                    set: { value in
                        preferences.pauseWhileSleeping = value
                        if value { preferences.keepAwakeUntilLimit = false }
                    }))
                if let lastCalibration {
                    Text("Last calibration \(lastCalibration.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.switch)
    }

    private var powerModes: some View {
        ForEach(PowerModePreference.allCases) { Text($0.label).tag($0) }
    }

    private func limitControl(label: LocalizedStringKey, value: Binding<Int>,
                              range: ClosedRange<Int>, unit: String = "",
                              display: ((Int) -> String)? = nil) -> some View {
        let shown = display?(value.wrappedValue) ?? "\(value.wrappedValue)\(unit)"
        return HStack {
            Text(label)
                .frame(minWidth: 145, alignment: .leading)
            Slider(value: Binding(get: { Double(value.wrappedValue) },
                                  set: { value.wrappedValue = Int($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { Text(label) }
                .labelsHidden()
                .accessibilityValue(Text(shown))
            Text(shown)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
        }
    }
}

struct ChargeScheduleSettings: View {
    @ObservedObject private var l10n = L10n.shared
    let tasks: [ScheduledTask]
    let log: [ScheduleLogEntry]
    let catchUp: Bool
    let toggleCatchUp: (Bool) -> Void
    let edit: (ScheduledTask) -> Void
    let update: (ScheduledTask) -> Void
    let remove: (UUID) -> Void

    var body: some View {
        let strings = ChargingSettingsStrings.localized(l10n.language)
        SettingsCard(title: strings.schedule) {
            if tasks.isEmpty {
                Text("Schedule a top-up, charge limit, calibration or power mode while Bento is running.")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            } else {
                ForEach(tasks.sorted { $0.fireDate < $1.fireDate }) { task in
                    taskRow(task)
                }
            }
            HStack {
                Button {
                    edit(ScheduledTask(name: "", action: .topUp,
                                       fireDate: Date().addingTimeInterval(3600), repeatRule: .once))
                } label: { Label("New Task", systemImage: "plus") }
                Menu("Templates") {
                    ForEach(ScheduledTask.templates) { task in
                        Button(task.name) { edit(task) }
                    }
                }
                .fixedSize()
                Spacer()
                Toggle("Catch up missed tasks", isOn: Binding(get: { catchUp }, set: toggleCatchUp))
            }
            if !log.isEmpty {
                Divider()
                DisclosureGroup("Recent activity") {
                    ForEach(log.reversed()) { entry in
                        HStack {
                            Text(entry.taskName)
                            Spacer(minLength: 8)
                            Text(entry.outcome).foregroundStyle(.secondary)
                            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        .padding(.top, 4)
                    }
                }
            }
        }
        .toggleStyle(.switch)
    }

    private func taskRow(_ task: ScheduledTask) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar")
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.name)
                Text("\(task.action.label) · \(task.fireDate.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                Toggle(task.name, isOn: Binding(get: { task.enabled }, set: { value in
                    var task = task
                    task.enabled = value
                    if value, task.fireDate <= Date() {
                        task.fireDate = ScheduleMath.nextFireDate(after: task.fireDate, rule: task.repeatRule.rawValue,
                                                                  reference: Date()) ?? Date().addingTimeInterval(3600)
                    }
                    update(task)
                }))
                .labelsHidden()
                Button("Edit") { edit(task) }
                Button(role: .destructive) { remove(task.id) } label: {
                    Image(systemName: "trash").accessibilityLabel("Remove \(task.name)")
                }
                .help("Remove task")
            }
            .controlSize(.small)
        }
    }
}

struct ChargeScheduleEditor: View {
    @State var task: ScheduledTask
    var backend: ChargeBackend?
    let save: (ScheduledTask) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Scheduled charging task").font(.title2.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Text("Name")
                    TextField("Task name", text: $task.name).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Action")
                    Picker("Action", selection: $task.action) {
                        ForEach(ScheduledActionKind.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                }
                if task.action == .setChargeLimit {
                    GridRow {
                        Text("Limit")
                        let limit = Binding(get: { ChargeLimitRange.clamp(task.limitValue, backend: backend) },
                                            set: { task.limitValue = $0 })
                        Stepper("\(limit.wrappedValue)%", value: limit, in: ChargeLimitRange.range(for: backend))
                    }
                }
                GridRow {
                    Text("Next run")
                    DatePicker("Next run", selection: $task.fireDate).labelsHidden()
                }
                GridRow {
                    Text("Repeat")
                    Picker("Repeat", selection: $task.repeatRule) {
                        ForEach(ScheduleRepeat.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    var edited = task
                    edited.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if edited.action == .setChargeLimit {
                        edited.limitValue = ChargeLimitRange.clamp(edited.limitValue, backend: backend)
                    }
                    save(edited)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(task.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 430)
    }
}
