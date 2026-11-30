// SPDX-License-Identifier: GPL-3.0-or-later

import Charts
import SwiftUI

struct FocusUsageView: View {
    @ObservedObject var service: FocusService
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @State var kind: FocusUsageKind = .app
    @State var weekly = false
    @State private var clear = false
    @State private var dayOffset = 0

    private var text: FocusSettingsStrings { .localized(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: text.screenTime) {
                HStack {
                    Picker("Report", selection: $weekly) {
                        Text("Day").tag(false)
                        Text("7 Days").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 160)
                    Spacer()
                    Picker("Usage type", selection: $kind) {
                        Text("Apps").tag(FocusUsageKind.app)
                        Text("Websites").tag(FocusUsageKind.website)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 175)
                }
                HStack {
                    Button("Previous", systemImage: "chevron.left") {
                        dayOffset = max(1 - service.configuration.retentionDays, dayOffset - (weekly ? 7 : 1))
                    }
                        .labelStyle(.iconOnly)
                        .disabled(dayOffset <= 1 - service.configuration.retentionDays)
                    Text(periodTitle).font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                    Button("Next", systemImage: "chevron.right") { dayOffset = min(0, dayOffset + (weekly ? 7 : 1)) }
                        .labelStyle(.iconOnly)
                        .disabled(dayOffset == 0)
                }
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    report(at: context.date)
                }
            }
            SettingsCard(title: text.retention) {
                Toggle("Record app usage", isOn: service.binding(\.tracksApps))
                Toggle("Record website usage", isOn: service.binding(\.tracksWebsites))
                if service.configuration.tracksWebsites && !permissions.accessibility {
                    Button("Allow Accessibility for Website Usage") { Permissions.shared.requestAccessibility() }
                        .buttonStyle(.link)
                }
                Text("Bento records foreground time and opens. For websites, it saves only the hostname. Screen time stays on this Mac and is excluded from Bento’s settings backup.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Keep history for")
                    Spacer()
                    Picker("History retention", selection: service.binding(\.retentionDays)) {
                        ForEach(Set([1, 7, 14, 30, 60, 90, 180, 365, service.configuration.retentionDays]).sorted(), id: \.self) { Text("\($0) days").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                Button("Clear Screen Time…", role: .destructive) { clear = true }
                    .confirmationDialog("Clear all screen time?", isPresented: $clear, titleVisibility: .visible) {
                        Button("Clear Screen Time", role: .destructive) { service.clearUsage() }
                    } message: {
                        Text("This removes app and website usage from this Mac. Your session history will still be available.")
                    }
            }
            FocusAppLimits(service: service)
        }
    }

    private var periodTitle: String {
        guard let end = Calendar.current.date(byAdding: .day, value: dayOffset, to: Date()) else { return "" }
        let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        guard weekly else { return dayOffset == 0 ? "Today" : end.formatted(format) }
        guard let start = Calendar.current.date(byAdding: .day, value: -6, to: end) else { return end.formatted(format) }
        return "\(start.formatted(format)) – \(end.formatted(format))"
    }

    @ViewBuilder private func report(at now: Date) -> some View {
        let calendar = Calendar.current
        let days = (0..<(weekly ? 7 : 1)).reversed().compactMap {
            calendar.date(byAdding: .day, value: dayOffset - $0, to: calendar.startOfDay(for: now))
        }
        let history = service.historySnapshot(at: now)
        let used = summary(history, days: days)
        let rows = used.sorted {
            if $0.value.seconds == $1.value.seconds { return $0.value.name < $1.value.name }
            return $0.value.seconds > $1.value.seconds
        }
        let total = used.values.reduce(0) { $0 + $1.seconds }
        if total > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(FocusDisplay.duration(total))
                    .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                Text(kind == .app ? "in apps" : "on websites")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if weekly {
                Chart(days, id: \.self) { day in
                    let seconds = summary(history, days: [day]).values.reduce(0) { $0 + $1.seconds }
                    BarMark(x: .value("Day", day, unit: .day), y: .value("Minutes", seconds / 60), width: .ratio(0.54))
                        .foregroundStyle(.indigo.gradient).cornerRadius(4)
                        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide)))
                        .accessibilityValue(FocusDisplay.duration(seconds))
                }
                .chartXAxis {
                    AxisMarks(values: days) { value in
                        if let date = value.as(Date.self) {
                            AxisValueLabel(date.formatted(.dateTime.weekday(.abbreviated)))
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine()
                        AxisValueLabel()
                    }
                }
                .chartYAxisLabel("Minutes", position: .leading)
                .frame(height: 135)
            }
            Divider()
            ForEach(Array(rows.prefix(weekly ? 5 : 10)), id: \.key) { entry in
                usageRow(entry.value, maximum: rows.first?.value.seconds ?? 0)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis").font(.title2).foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text(kind == .app ? "No app usage for this period" : "No website usage for this period")
                    .font(.subheadline.weight(.medium))
                if kind == .app ? !service.configuration.tracksApps : !service.configuration.tracksWebsites {
                    Text("Turn on recording below to start measuring.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 112)
        }
    }

    private func usageRow(_ usage: FocusUsage, maximum: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Image(systemName: kind == .app ? "app" : "globe").foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(usage.name).lineLimit(1)
                Spacer()
                Text("\(usage.opens) \(usage.opens == 1 ? "open" : "opens")")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Text(FocusDisplay.duration(usage.seconds)).monospacedDigit()
            }
            GeometryReader { geometry in
                Capsule()
                    .fill(.indigo.opacity(0.75))
                    .frame(width: geometry.size.width * min(1, usage.seconds / max(1, maximum)))
            }
            .frame(height: 4).accessibilityHidden(true)
            .background(.quaternary.opacity(0.4), in: Capsule())
        }
        .accessibilityElement(children: .combine)
    }

    private func summary(_ history: FocusHistory, days: [Date]) -> [FocusUsageKey: FocusUsage] {
        days.reduce(into: [FocusUsageKey: FocusUsage]()) { result, day in
            for (key, usage) in history.days[FocusHistory.dayKey(day)] ?? [:] where key.kind == kind {
                result[key, default: FocusUsage(name: usage.name)].seconds += usage.seconds
                result[key]?.opens += usage.opens
            }
        }
    }
}

private struct FocusAppLimits: View {
    @ObservedObject var service: FocusService
    @ObservedObject private var l10n = L10n.shared
    @State private var message: String?

    private var text: FocusSettingsStrings { .localized(l10n.language) }

    var body: some View {
        SettingsCard(title: text.appLimits) {
            Text(service.configuration.tracksApps
                 ? "After an app reaches its limit, Focus offers a mindful pause before more access."
                 : "Turn on app usage recording to enforce limits.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(service.configuration.dailyLimitMinutes.keys.sorted(), id: \.self) { id in
                let name = InstalledApps.name(for: id)
                HStack {
                    Label(name, systemImage: "app").lineLimit(1)
                    Spacer()
                    Stepper("\(service.configuration.dailyLimitMinutes[id, default: 30]) min", value: Binding(
                        get: { service.configuration.dailyLimitMinutes[id, default: 30] },
                        set: { minutes in service.update { $0.dailyLimitMinutes[id] = minutes } }
                    ), in: 1...1440).fixedSize()
                    Button {
                        service.update { $0.dailyLimitMinutes.removeValue(forKey: id) }
                    } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Remove limit for \(name)")
                }
            }
            Button("Add App Limit…", systemImage: "plus") {
                FocusDisplay.pickApp { id, _ in
                    guard FocusService.canBlockApp(id) else {
                        message = "Limits are available for apps other than supported browsers and essential system apps."
                        return
                    }
                    service.update { $0.dailyLimitMinutes[id] = $0.dailyLimitMinutes[id, default: 30] }
                    message = nil
                }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
