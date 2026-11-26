// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

struct FocusRuleSettings: View {
    @ObservedObject var service: FocusService
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @State private var website = ""
    @State private var allowedWebsite = ""
    @State private var message: String?
    @State private var automationMessage: String?

    private var text: FocusSettingsStrings { .localized(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: text.blockList) {
                Text("Rules apply during focus or a schedule you configure. Add individual websites to keep school and work tabs reachable.")
                    .font(.caption).foregroundStyle(.secondary)
                if service.configuration.rules.isEmpty {
                    Text("Your block list is empty.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(service.configuration.rules) { rule in
                    ruleRow(rule)
                }
                if service.configuration.rules.count < 128 {
                    HStack {
                        TextField("Website, e.g. example.com", text: $website).onSubmit(addWebsite)
                        Button("Add Website", action: addWebsite)
                            .disabled(website.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Add App…", action: addApp)
                    }
                }
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
            SettingsCard(title: text.alwaysAllow) {
                Text("Add school and work domains before blocking a larger site. Exceptions override website rules and keep parent domains out of hard locks.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(service.configuration.allowedDomains, id: \.self) { domain in
                    HStack {
                        Label(domain, systemImage: "checkmark.shield").foregroundStyle(.primary)
                        Spacer()
                        Button {
                            service.update { $0.allowedDomains.removeAll { $0 == domain } }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove exception for \(domain)")
                    }
                }
                if service.configuration.allowedDomains.count < 128 {
                    HStack {
                        TextField("School or work domain", text: $allowedWebsite).onSubmit(addException)
                        Button("Add Exception", action: addException)
                            .disabled(allowedWebsite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            SettingsCard(title: text.mindfulPause) {
                HStack {
                    Text("Wait before allowing")
                    Spacer()
                    Stepper("\(service.configuration.pauseSeconds) seconds",
                            value: service.binding(\.pauseSeconds), in: 3...120)
                        .fixedSize()
                }
                HStack {
                    Text("Allow access for")
                    Spacer()
                    Stepper("\(service.configuration.accessMinutes) minutes",
                            value: service.binding(\.accessMinutes), in: 1...60)
                        .fixedSize()
                }
            }
            SettingsCard(title: text.schedules) {
                Text("Choose days, hours, and the rules each schedule applies. An end time before the start time runs overnight.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(service.configuration.schedules) { schedule in
                    FocusScheduleRow(service: service, schedule: schedule)
                    Divider()
                }
                Button("Add Schedule", systemImage: "plus") {
                    service.update { $0.schedules.append(FocusSchedule()) }
                }
                .disabled(service.configuration.rules.isEmpty || service.configuration.schedules.count >= 64)
            }
            SettingsCard(title: text.browserAccess) {
                Text("Accessibility lets Bento read the current website in Safari, Chrome, Arc, Zen, Edge, and Vivaldi. Automation allows tab redirection. When redirection is unavailable, Focus hides the browser on the blocked page.")
                    .font(.caption).foregroundStyle(.secondary)
                if permissions.accessibility {
                    Label("Accessibility enabled", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Button("Allow Accessibility") { Permissions.shared.requestAccessibility() }
                }
                Menu("Allow Tab Redirection") {
                    ForEach(FocusBrowser.allCases.filter(\.canRedirect), id: \.self) { browser in
                        Button(browser.name) {
                            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: browser.rawValue).isEmpty
                            if !running {
                                automationMessage = "Open \(browser.name) first, then try again."
                            } else if browser.checkAutomation(prompt: true) {
                                automationMessage = "\(browser.name) redirection is available."
                            } else {
                                automationMessage = "Allow Bento to control \(browser.name) in Privacy & Security → Automation."
                            }
                        }
                    }
                }
                .fixedSize()
                if let automationMessage { Text(automationMessage).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func ruleRow(_ rule: FocusRule) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Toggle(isOn: edit(rule, \.enabled)) {
                    Label(rule.displayName, systemImage: rule.kind == .website ? "globe" : "app")
                        .lineLimit(1)
                }
                .toggleStyle(.checkbox)
                Spacer()
                Picker("Action for \(rule.displayName)", selection: edit(rule, \.action)) {
                    ForEach(rule.kind == .website ? [FocusRuleAction.pause, .redirect] : [.pause, .hide, .quit]) {
                        Text($0.label).tag($0)
                    }
                }
                .labelsHidden().fixedSize()
                Button {
                    service.update { config in
                        config.rules.removeAll { $0.id == rule.id }
                        for index in config.schedules.indices { config.schedules[index].ruleIDs.remove(rule.id) }
                    }
                } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(rule.displayName)")
            }
            if rule.kind == .website {
                Toggle("Include subdomains", isOn: edit(rule, \.includesSubdomains))
                    .font(.caption).padding(.leading, 22)
            }
        }
    }

    private func edit<Value>(_ rule: FocusRule, _ key: WritableKeyPath<FocusRule, Value>) -> Binding<Value> {
        Binding(
            get: { service.configuration.rules.first { $0.id == rule.id }?[keyPath: key] ?? rule[keyPath: key] },
            set: { value in
                service.update { config in
                    if let index = config.rules.firstIndex(where: { $0.id == rule.id }) {
                        config.rules[index][keyPath: key] = value
                    }
                }
            }
        )
    }

    private func addWebsite() {
        guard let domain = FocusDomain.normalize(website) else {
            message = "Enter a complete website hostname."
            return
        }
        if service.configuration.rules.contains(where: { $0.kind == .website && $0.target == domain }) {
            message = "\(domain) is already on the block list."
            return
        }
        service.update { $0.rules.append(FocusRule(kind: .website, target: domain, name: "")) }
        website = ""
        message = nil
    }

    private func addApp() {
        FocusDisplay.pickApp { id, name in
            guard FocusService.canBlockApp(id) else {
                message = "Keep browsers and system apps available. Add individual websites to block browser distractions."
                return
            }
            guard !service.configuration.rules.contains(where: { $0.kind == .app && $0.target == id }) else {
                message = "\(name) is already on the block list."
                return
            }
            service.update { $0.rules.append(FocusRule(kind: .app, target: id, name: name)) }
            message = nil
        }
    }

    private func addException() {
        guard let domain = FocusDomain.normalize(allowedWebsite) else {
            message = "Enter a complete hostname to allow."
            return
        }
        service.update {
            if !$0.allowedDomains.contains(domain) { $0.allowedDomains.append(domain) }
        }
        allowedWebsite = ""
        message = nil
    }
}

private struct FocusScheduleRow: View {
    @ObservedObject var service: FocusService
    let schedule: FocusSchedule

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                HStack(spacing: 4) {
                    ForEach(orderedWeekdays, id: \.self) { day in
                        let selected = schedule.weekdays.contains(day)
                        Button {
                            edit {
                                if selected {
                                    if $0.weekdays.count > 1 { $0.weekdays.remove(day) }
                                } else {
                                    $0.weekdays.insert(day)
                                }
                            }
                        } label: {
                            Text(Calendar.current.shortWeekdaySymbols[day - 1])
                                .font(.caption.weight(.medium))
                                .foregroundStyle(selected ? Color.indigo : .secondary)
                                .frame(minWidth: 30, minHeight: 24)
                                .background(selected ? .indigo.opacity(0.14) : .clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Spacer()
                Button(role: .destructive) {
                    service.update { $0.schedules.removeAll { $0.id == schedule.id } }
                } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove schedule")
            }
            HStack {
                DatePicker("From", selection: time(\.startMinute), displayedComponents: .hourAndMinute)
                DatePicker("to", selection: time(\.endMinute), displayedComponents: .hourAndMinute)
                Spacer()
            }
            Menu(schedule.ruleIDs.isEmpty ? "Choose Rules" : "\(schedule.ruleIDs.count) selected") {
                ForEach(service.configuration.rules) { rule in
                    Toggle(rule.displayName, isOn: Binding(
                        get: { schedule.ruleIDs.contains(rule.id) },
                        set: { enabled in
                            edit {
                                if enabled { $0.ruleIDs.insert(rule.id) } else { $0.ruleIDs.remove(rule.id) }
                            }
                        }
                    ))
                }
            }.fixedSize()
        }
    }

    private var orderedWeekdays: [Int] {
        (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 }
    }

    private func edit(_ update: (inout FocusSchedule) -> Void) {
        service.update { config in
            guard let index = config.schedules.firstIndex(where: { $0.id == schedule.id }) else { return }
            update(&config.schedules[index])
        }
    }

    private func time(_ key: WritableKeyPath<FocusSchedule, Int>) -> Binding<Date> {
        Binding(
            get: {
                let minutes = schedule[keyPath: key]
                return Calendar.current.date(from: DateComponents(year: 2020, month: 1, day: 15,
                                                                  hour: minutes / 60, minute: minutes % 60)) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                edit {
                    if (key == \.startMinute && minutes != $0.endMinute)
                        || (key == \.endMinute && minutes != $0.startMinute) { $0[keyPath: key] = minutes }
                }
            }
        )
    }
}
