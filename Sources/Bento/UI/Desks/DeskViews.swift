// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

struct DeskSettings: View {
    @ObservedObject var service = DeskService.shared
    @ObservedObject private var permissions = Permissions.shared
    @State private var newName = ""
    private let text = DeskStrings()

    var body: some View {
        Section(text.title) {
            SettingsToggle(text.remember, DefaultsKey.desksRemember, caption: text.rememberCaption,
                           changed: service.syncWithPreferences)
            HStack(spacing: 8) {
                TextField(text.saveDesk, text: $newName, prompt: Text(text.namePlaceholder)).onSubmit(save)
                Button(service.desk(named: newName) == nil ? text.save : text.update, action: save)
                    .disabled(DeskService.cleanName(newName).isEmpty || !permissions.accessibility)
            }
            Caption(service.saved.desks.isEmpty ? text.empty : text.desksCaption)
            ForEach(service.saved.desks) { DeskRow(desk: $0, service: service, canMove: permissions.accessibility) }
        }
    }

    private func save() {
        guard permissions.accessibility else { return }
        service.saveDesk(named: newName)
        newName = ""
    }
}

private struct DeskRow: View {
    let desk: DeskLayout
    let service: DeskService
    let canMove: Bool
    @State private var name = ""
    @State private var problem = false
    @FocusState private var editing: Bool
    private let text = DeskStrings()

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                TextField(text.namePlaceholder, text: $name)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .focused($editing)
                    .onSubmit(rename)
                    .onChange(of: editing) { _, isEditing in if !isEditing { rename() } }
                if problem { Caption("Another desk has that name.", .orange) } else { Caption(text.deskSummary(desk)) }
            }
            Button(text.open) { service.open(desk) }.disabled(!canMove)
            Button(text.update) { service.saveDesk(named: desk.name ?? "") }.disabled(!canMove).help(text.updateHelp)
            Button { service.delete(desk.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(text.delete)
                .accessibilityLabel("\(text.delete) \(desk.name ?? "")")
        }
        .controlSize(.small)
        .onAppear { name = desk.name ?? "" }
        .onChange(of: desk.name) { _, new in name = new ?? "" }
    }

    private func rename() {
        problem = false
        guard name != desk.name else { return }
        if DeskService.cleanName(name).isEmpty { return name = desk.name ?? "" }
        problem = !service.rename(desk.id, to: name)
    }
}

/// The desks in the panel's Window Layout page, once there are any.
struct DeskPanelCard: View {
    @ObservedObject var service = DeskService.shared
    @ObservedObject private var permissions = Permissions.shared
    private let columns = [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)]

    var body: some View {
        if !service.saved.desks.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(DeskStrings().title.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.tertiary)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 7) {
                    ForEach(service.saved.desks) { desk in
                        Button { service.open(desk) } label: {
                            Label(desk.name ?? "", systemImage: "macwindow.on.rectangle")
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!permissions.accessibility)
                        .help(DeskStrings().deskSummary(desk))
                    }
                }
            }
            .panelCard()
        }
    }
}
