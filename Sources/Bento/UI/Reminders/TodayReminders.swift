// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// Today's reminders: what is overdue or due, each with a circle to tick.
struct TodayDueCard: View {
    let access: ReminderAccess
    let loaded: Bool
    let items: [ReminderItem]
    /// A day picked in the month, or nil for today and anything overdue.
    let day: Date?
    let now: Date

    @State private var showsAll = false
    @State private var problem: String?
    private let text = FeatureStrings.reminders
    private var service: ReminderService { .shared }

    var body: some View {
        let due = ReminderSupport.due(items, on: day, now: now)
        if day == nil || !due.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle(text.due).padding(.horizontal, 2)
                VStack(alignment: .leading, spacing: 0) {
                    if access != .granted {
                        permission
                    } else if due.isEmpty {
                        note("checkmark.circle", loaded ? "Nothing due today." : " ")
                    } else {
                        list(due)
                    }
                    if let problem {
                        Text(problem).font(.system(size: 10.5)).foregroundStyle(.red)
                            .padding(.leading, 34).padding([.trailing, .bottom], 10)
                    }
                }
                .panelCard(interactive: false, padded: false)
            }
        }
    }

    @ViewBuilder
    private func list(_ due: [ReminderItem]) -> some View {
        // One left over takes the same room as "1 more".
        let shown = showsAll || due.count <= ReminderSupport.shownInToday + 1 ? due : Array(due.prefix(ReminderSupport.shownInToday))
        ForEach(shown) { item in
            if item.id != shown.first?.id { Divider().padding(.leading, 34).opacity(0.5) }
            row(item)
        }
        if shown.count < due.count {
            Divider().padding(.leading, 34).opacity(0.5)
            Button(text.more(due.count - shown.count)) { showsAll = true }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 34)
                .padding(.vertical, 7)
        }
    }

    private func row(_ item: ReminderItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button { service.toggle(item) { problem = $0 } } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(nsColor: item.color))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle().inset(by: -5))
            }
            .buttonStyle(.plain)
            .help(item.isDone ? text.untick : text.tick)
            .accessibilityLabel((item.isDone ? text.untick : text.tick) + ": " + item.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? .secondary : .primary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(ReminderSupport.when(item.due, hasTime: item.hasTime, now: now))
                        .monospacedDigit()
                        .foregroundStyle(item.isOverdue(at: now) ? Color.red : Color.secondary)
                    if !item.list.isEmpty { Text(item.list).lineLimit(1) }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            if item.canMove {
                Button(text.inAnHour) { service.move(item, to: Date().addingTimeInterval(3600)) { problem = $0 } }
                Button(text.tomorrowMorning) {
                    service.move(item, to: ReminderSupport.tomorrowMorning(after: Date())) { problem = $0 }
                }
            }
            Button(text.openApp) { ReminderService.openApp() }
        }
    }

    private func note(_ symbol: String, _ line: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.tertiary)
            Text(line).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(access == .denied ? text.deniedHelp : text.allowHelp, systemImage: "checklist")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(access == .denied ? text.openPrivacy : text.allow) { service.requestAccess() }
                .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Whether Today's entry field makes an event or a reminder.
struct QuickKindSwitch: View {
    @Binding var reminder: Bool

    var body: some View {
        HStack(spacing: 0) {
            choice("calendar", "Event", false)
            choice("checklist", FeatureStrings.reminders.kind, true)
        }
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func choice(_ symbol: String, _ name: String, _ value: Bool) -> some View {
        Button { reminder = value } label: {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(reminder == value ? Color.accentColor : Color.secondary)
                .frame(width: 24, height: 18)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.accentColor.opacity(reminder == value ? 0.18 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(reminder == value ? .isSelected : [])
    }
}

/// The reminder rows of Settings › Menu Bar › Today.
struct ReminderSettingsRows: View {
    @ObservedObject private var service = ReminderService.shared
    @AppStorage(DefaultsKey.todayShowsReminders) private var shows = true
    private let text = FeatureStrings.reminders

    var body: some View {
        Toggle(isOn: $shows) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Show reminders that are due, and add them by typing")
                Text(text.settingsHelp).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { service.prepare() }
        // Back from System Settings. The calendar row above has the same news to catch up on.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            service.prepare()
            TodayCalendarService.shared.refreshAccess()
        }
        .onChange(of: shows) { _, _ in service.prepare() }
        if shows, service.access != .granted {
            HStack {
                Text(service.access == .denied ? text.deniedHelp : text.allowHelp)
                Spacer()
                Button(service.access == .denied ? text.openPrivacy : text.allow) { service.requestAccess() }
            }
        }
    }
}

extension View {
    /// Keeps reminders current while this view shows them.
    func watchesReminders(when enabled: Bool) -> some View { modifier(ReminderViewer(enabled: enabled)) }
}

private struct ReminderViewer: ViewModifier {
    let enabled: Bool
    // Says whether the panel is open; it keeps its views after closing.
    @Environment(\.weatherSurfaceVisible) private var surfaceVisible
    @State private var viewer = UUID()

    func body(content: Content) -> some View {
        let visible = enabled && surfaceVisible
        content
            .onAppear { ReminderService.shared.setVisible(visible, viewer: viewer) }
            .onChange(of: visible) { _, visible in ReminderService.shared.setVisible(visible, viewer: viewer) }
            .onDisappear { ReminderService.shared.setVisible(false, viewer: viewer) }
    }
}
