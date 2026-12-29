// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import EventKit
import SwiftUI

/// Settings › Menu Bar › Full-screen alerts.
struct EventAlertSettings: View {
    @ObservedObject private var service = EventAlertService.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.eventAlertsEnabled) private var enabled = false
    @AppStorage(DefaultsKey.eventAlertsLead) private var lead = 1
    @State private var chosen = EventAlertRules(.standard).calendars
    @State private var choices: [NotchCalendarChoice] = []
    var sample: (access: EKAuthorizationStatus, choices: [NotchCalendarChoice])?

    private let text = EventAlertStrings.current
    private var access: EKAuthorizationStatus { sample?.access ?? permissions.calendarAccess }

    var body: some View {
        Section {
            Toggle(isOn: $enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.toggle)
                    Text(text.toggleHelp).font(.caption).foregroundStyle(.secondary)
                }
            }
            .onChange(of: enabled) { _, _ in service.syncWithPreferences() }
            if enabled {
                if access == .fullAccess {
                    Picker(text.lead, selection: $lead) {
                        ForEach(EventAlertRules.leadChoices, id: \.self) { Text(text.leadName($0)).tag($0) }
                    }
                    .onChange(of: lead) { _, _ in service.syncWithPreferences() }
                    calendars
                } else {
                    permissionRow
                }
                if let until = service.mutedUntil {
                    LabeledContent(text.mutedUntil(until)) { Button(text.unmute) { service.setMuted(false) } }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(text.quiet).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 16)
                Button(text.preview) { service.showPreview() }
            }
        } header: {
            Text(text.title)
        }
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in Task { await reload() } }
        .onChange(of: permissions.calendarAccess) { _, _ in Task { await reload() } }
    }

    private var calendars: some View {
        let excluded = NotchCalendarSupport.excludedCalendars()
        let offered = NotchCalendarSupport.grouped((sample?.choices ?? choices).filter { !excluded.contains($0.id) }).flatMap { $0 }
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text.calendars)
                Text(text.calendarsHelp + (excluded.isEmpty ? "" : " " + text.hiddenCalendars))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(offered) { choice in
                Toggle(isOn: Binding(get: { chosen.contains(choice.id) }, set: { choose(choice.id, $0) })) {
                    HStack(spacing: 6) {
                        Circle().fill(choice.color.color).frame(width: 8, height: 8)
                        Text(choice.title).lineLimit(1)
                        Text(choice.source).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .toggleStyle(.checkbox)
                .accessibilityLabel(choice.title)
            }
        }
    }

    private var permissionRow: some View {
        HStack {
            Text(access == .notDetermined ? text.needsAccess : text.deniedHelp)
            Spacer()
            if access == .notDetermined {
                Button(text.allow) { permissions.requestCalendar() }
            } else {
                Button(text.openPrivacy) { permissions.openCalendarSettings() }
            }
        }
    }

    private func reload() async {
        guard sample == nil else { return }
        choices = await NotchCalendarService.shared.calendarChoices()
    }

    private func choose(_ id: String, _ on: Bool) {
        if on { chosen.insert(id) } else { chosen.remove(id) }
        UserDefaults.standard.set(chosen.sorted(), forKey: DefaultsKey.eventAlertsCalendars)
        service.syncWithPreferences()
    }
}

/// In a Today row: says that this event will fill the screen.
struct EventAlertBell: View {
    let event: TodayEvent
    let now: Date
    @ObservedObject private var service = EventAlertService.shared

    var body: some View {
        if event.start > now, service.willAlert(event) {
            Image(systemName: "bell.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .frame(height: 22)
                .help(EventAlertStrings.current.willAlert)
                .accessibilityLabel(EventAlertStrings.current.willAlert)
        }
    }
}

struct EventAlertMenuItem: View {
    let event: TodayEvent
    let now: Date
    @ObservedObject private var service = EventAlertService.shared

    var body: some View {
        if let marked = service.mark(of: event, now: now) {
            Button(marked ? EventAlertStrings.current.unmark : EventAlertStrings.current.mark) {
                service.setMarked(!marked, event)
            }
        }
    }
}
