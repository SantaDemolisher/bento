// SPDX-License-Identifier: GPL-3.0-or-later

import ServiceManagement
import SwiftUI

struct FocusHardBlockSettings: View {
    @ObservedObject var service: FocusService
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var hard = FocusHardBlockClient.shared
    @ObservedObject private var timer = NotchTimerService.shared
    @State private var confirm = false

    private var text: FocusSettingsStrings { .localized(l10n.language) }

    var body: some View {
        SettingsCard(title: text.hardLock) {
            Text("Block selected hostnames system-wide until time expires, even after quitting Bento. This uses the system helper and covers exact hostnames.")
                .font(.caption).foregroundStyle(.secondary)
            if let endsAt = hard.endsAt {
                Label("Locked until \(endsAt.formatted(.dateTime.hour().minute()))", systemImage: "lock.shield.fill")
                    .foregroundStyle(.indigo)
            }
            if hard.state != .enabled {
                Button(hard.state == .requiresApproval ? "Open Login Items" : "Set Up System Helper…") { hard.enable() }
                Text("An administrator must approve the system helper.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if hard.endsAt == nil {
                if service.configuration.hardDomains.isEmpty {
                    Text("Add a website rule to choose sites for a hard lock.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Choose Websites…") { confirm = true }
                    .disabled(service.configuration.hardDomains.isEmpty || hard.isWorking
                              || (timer.session.hasSession && !timer.session.completed))
            }
            if hard.isWorking { ProgressView().controlSize(.small) }
            if hard.cleanupUnconfirmed {
                Text("The lock ended, but some sites may stay blocked until the system helper is on again.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let message = hard.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            if hard.state == .enabled, !hard.isWorking {
                Button("Refresh Helper Status") { hard.refresh() }.buttonStyle(.link)
            }
        }
        .sheet(isPresented: $confirm) {
            FocusHardBlockConfirmation(domains: service.configuration.hardDomains,
                                       minutes: service.configuration.focusMinutes,
                                       cancel: { confirm = false },
                                       start: { domains, minutes in
                confirm = false
                service.startHard(minutes: minutes, domains: domains)
            })
        }
    }
}

struct FocusHardBlockConfirmation: View {
    let domains: [String]
    @State var minutes: Int
    var cancel: () -> Void
    var start: ([String], Int) -> Void
    @State var selected = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("Start a hard lock", systemImage: "lock.shield")
                .font(.title2.bold()).foregroundStyle(.indigo)
            Text("Choose the exact hostnames to lock. Check that they are separate from your school and work tools. The lock ends when the timer expires.")
                .font(.subheadline).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(domains, id: \.self) { domain in
                        Toggle(domain, isOn: Binding(
                            get: { selected.contains(domain) },
                            set: { if $0 { selected.insert(domain) } else { selected.remove(domain) } }
                        ))
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(height: CGFloat(min(6, domains.count)) * 26 + 24)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
            FocusDurationPicker(minutes: $minutes)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Lock \(selected.count) \(selected.count == 1 ? "Website" : "Websites") for \(minutes) min") {
                    start(domains.filter { selected.contains($0) }, minutes)
                }
                .buttonStyle(.borderedProminent).tint(.indigo)
                .disabled(selected.isEmpty)
            }
        }
        .padding(23)
        .frame(width: 460)
    }
}
