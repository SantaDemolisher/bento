// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

struct HomeRoutineSettings: View {
    @ObservedObject private var service = HomeRoutineService.shared
    @State private var editor: HomeRoutine?
    @State private var confirmingRun: HomeRoutine?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Home & Routines").font(.title2.bold())
                Text("Control your Hue lights and run actions together on a schedule.")
                    .foregroundStyle(.secondary)
            }
            HueSettingsCard()
            routinesCard
        }
        .sheet(item: $editor) { item in
            HomeRoutineEditor(routine: item, snapshot: service.snapshot) { updated in
                service.save(updated)
            }
        }
        .confirmationDialog("Run \(confirmingRun?.title ?? "routine")?",
                            isPresented: Binding(get: { confirmingRun != nil }, set: { if !$0 { confirmingRun = nil } }),
                            presenting: confirmingRun) { item in
            Button("Run Now") { service.run(item) }
        } message: { item in
            Text(item.steps.map { $0.action.title }.joined(separator: " · "))
        }
    }

    private var routinesCard: some View {
        SettingsCard {
            HStack {
                Text("Routines").font(.headline)
                Spacer()
                Menu {
                    Button("New Routine") { editor = HomeRoutine(title: "New routine", steps: []) }
                    Divider()
                    Button("Lights Out Template") { editor = HomeRoutine.template(.lightsOut) }
                    Button("Night Switch Template") { editor = HomeRoutine.template(.nightSwitch) }
                } label: {
                    Label("Add Routine", systemImage: "plus")
                }
                .fixedSize()
            }
            if service.routines.isEmpty {
                Text("Start with Lights Out or Night Switch, or build a routine one action at a time.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(service.routines) { routine in
                Divider()
                routineRow(routine)
            }
            if let status = service.status {
                Text(status).font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if service.lightingHeld {
                Button("Restore Device Lighting") { service.restoreLighting() }
            }
        }
    }

    private func routineRow(_ routine: HomeRoutine) -> some View {
        HStack(spacing: 12) {
            Image(systemName: routine.scheduled ? "clock" : "sparkles")
                .foregroundStyle(.tertiary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(routine.title).fontWeight(.medium)
                if let date = routine.nextRun(after: Date()) {
                    Text("Next run \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(routine.steps.count) actions")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if service.runningID == routine.id {
                Button("Cancel") { service.cancel() }
            } else {
                Button("Run") { confirmingRun = routine }.disabled(service.runningID != nil || routine.steps.isEmpty)
            }
            Button("Edit") { editor = routine }
            Menu {
                Button("Delete Routine", role: .destructive) { service.delete(routine.id) }
            } label: {
                Image(systemName: "ellipsis.circle").accessibilityLabel("Routine options")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}

private struct HueSettingsCard: View {
    @ObservedObject private var service = HomeRoutineService.shared
    @State private var host = ""
    @State private var appKey = ""

    var body: some View {
        SettingsCard {
            HStack(spacing: 10) {
                Image(systemName: "lightbulb.led.wide.fill").foregroundStyle(.tint)
                Text("Philips Hue").font(.headline)
                Spacer()
                if service.connecting { ProgressView().controlSize(.small) }
                if service.hueHost != nil {
                    Button("Refresh") { Task { await service.refreshLights() } }
                        .disabled(service.connecting)
                    Menu("Bridge") {
                        Button("Disconnect", role: .destructive) { service.disconnect() }
                    }
                    .fixedSize()
                }
            }
            if let host = service.hueHost {
                Text(host).font(.caption.monospaced()).foregroundStyle(.secondary)
                if let snapshot = service.snapshot {
                    if snapshot.rooms.isEmpty {
                        Text("No rooms or zones were found.").foregroundStyle(.secondary)
                    }
                    ForEach(snapshot.rooms) { room in
                        Divider()
                        HueRoomControls(room: room, light: snapshot.light(for: room),
                                        scenes: snapshot.scenes.filter { $0.group?.rid == room.id })
                    }
                }
            } else {
                if service.canImportLightsOut {
                    HStack {
                        Text("Use your existing Lights Out pairing.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Import from Lights Out") { Task { await service.importLightsOut() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
                DisclosureGroup("Connect a bridge manually") {
                    VStack(alignment: .leading, spacing: 9) {
                        TextField("Bridge address", text: $host)
                            .textFieldStyle(.roundedBorder)
                        SecureField("Hue app key", text: $appKey)
                            .textFieldStyle(.roundedBorder)
                        Button("Connect") {
                            Task {
                                if await service.connect(host: host, key: appKey) { appKey = "" }
                            }
                        }
                        .disabled(host.isEmpty || appKey.isEmpty)
                    }
                    .padding(.top, 8)
                }
                .disabled(service.connecting)
            }
            if let error = service.hueStatus {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .task { await service.refreshLights() }
    }
}

struct HueRoomControls: View {
    @ObservedObject private var service = HomeRoutineService.shared
    let room: HueResource
    let light: HueResource?
    let scenes: [HueResource]
    @State private var brightness: Double = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(room.name).fontWeight(.medium)
                Spacer()
                if let light, let on = light.on?.on {
                    Toggle(room.name, isOn: Binding(get: { on }, set: { value in
                        change(.room(id: light.id, on: value))
                    }))
                    .labelsHidden()
                    .accessibilityLabel("\(room.name) lights")
                }
                if !scenes.isEmpty {
                    Menu("Scenes") {
                        ForEach(scenes) { scene in
                            Button(scene.name) {
                                change(.scene(id: scene.id, dynamic: scene.auto_dynamic == true, brightness: nil))
                            }
                        }
                    }
                    .fixedSize()
                }
            }
            if let light, light.dimming != nil {
                HStack {
                    Image(systemName: "sun.min").foregroundStyle(.secondary)
                    Slider(value: $brightness, in: 1...100, step: 1) { editing in
                        if !editing { change(.brightness(id: light.id, percent: brightness)) }
                    }
                    .accessibilityLabel("\(room.name) brightness")
                    Text("\(Int(brightness.rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 38, alignment: .trailing)
                    if light.color != nil {
                        Menu {
                            Button("Candlelight") { change(.color(id: light.id, xy: .init(x: 0.55, y: 0.41))) }
                            Button("Daylight") { change(.color(id: light.id, xy: .init(x: 0.31, y: 0.33))) }
                            Button("Rose") { change(.color(id: light.id, xy: .init(x: 0.55, y: 0.27))) }
                            Button("Lavender") { change(.color(id: light.id, xy: .init(x: 0.27, y: 0.15))) }
                            Button("Ocean") { change(.color(id: light.id, xy: .init(x: 0.16, y: 0.26))) }
                        } label: { Image(systemName: "paintpalette").accessibilityLabel("Room color") }
                        .fixedSize()
                    }
                }
            }
        }
        .onChange(of: light?.dimming?.brightness, initial: true) { _, value in
            if let value, value.isFinite { brightness = min(max(value, 1), 100) }
        }
        .disabled(service.connecting)
    }

    private func change(_ operation: HueOperation) {
        Task { await service.changeLight(operation) }
    }
}

struct HomeRoutineEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var routine: HomeRoutine
    let snapshot: HueSnapshot?
    let save: (HomeRoutine) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Routine").font(.title2.bold())
            TextField("Routine name", text: $routine.title)
                .textFieldStyle(.roundedBorder)
            HStack {
                Picker("Run", selection: $routine.scheduling) {
                    ForEach(HomeRoutine.Repeat.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                if routine.scheduling != .manual {
                    DatePicker("Run time", selection: dateBinding, displayedComponents: routine.scheduling == .once
                               ? [.date, .hourAndMinute] : [.hourAndMinute])
                    .labelsHidden()
                    Toggle("Scheduled", isOn: $routine.scheduled).toggleStyle(.switch)
                }
                Spacer()
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(routine.steps.enumerated()), id: \.element.id) { index, _ in
                        actionRow(index)
                    }
                    Menu {
                        ForEach(HomeRoutine.Action.allCases) { action in
                            Button(action.title) { routine.steps.append(.init(action: action)) }
                        }
                    } label: {
                        Label("Add Action", systemImage: "plus")
                    }
                    .fixedSize()
                }
            }
            .defaultScrollAnchor(.top)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Routine") {
                    save(routine)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(routine.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || routine.steps.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 590, height: 460)
        .onChange(of: routine.scheduling) { _, schedule in
            if schedule == .manual { routine.scheduled = false }
            if schedule == .once, routine.date <= Date() {
                routine.date = Date().addingTimeInterval(3600)
            }
        }
    }

    private var dateBinding: Binding<Date> {
        Binding(get: {
            if routine.scheduling == .once { return routine.date }
            return Calendar.current.date(bySettingHour: routine.hour, minute: routine.minute, second: 0, of: Date()) ?? Date()
        }, set: { date in
            if routine.scheduling == .once {
                routine.date = date
            } else {
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                routine.hour = components.hour ?? 23
                routine.minute = components.minute ?? 0
            }
        })
    }

    private func actionRow(_ index: Int) -> some View {
        let step = $routine.steps[index]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(step.wrappedValue.action.title).fontWeight(.medium)
                Spacer()
                Button { routine.steps.swapAt(index, index - 1) } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0).help("Move action up").accessibilityLabel("Move action up")
                Button { routine.steps.swapAt(index, index + 1) } label: { Image(systemName: "chevron.down") }
                    .disabled(index == routine.steps.count - 1).help("Move action down").accessibilityLabel("Move action down")
                Button(role: .destructive) { routine.steps.remove(at: index) } label: { Image(systemName: "minus.circle") }
                    .help("Remove action").accessibilityLabel("Remove action")
            }
            .buttonStyle(.borderless)
            switch step.wrappedValue.action {
            case .fireplace:
                Stepper("Turn room off after \(step.count.wrappedValue) min", value: step.count, in: 1...1439)
            case .hueScene:
                resourcePicker("Scene", selection: step.argument, resources: snapshot?.scenes ?? [])
            case .roomOff:
                resourcePicker("Room", selection: step.argument, resources: snapshot?.rooms ?? [])
            case .keepAwake:
                Stepper(step.count.wrappedValue == 0 ? "Until stopped" : "\(step.count.wrappedValue) min",
                        value: step.count, in: 0...720, step: 5)
            case .focus:
                TextField("Shortcuts shortcut name", text: step.argument).textFieldStyle(.roundedBorder)
            case .quitApp:
                Button(step.argument.wrappedValue.isEmpty ? "Choose Application…" : step.argument.wrappedValue) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.applicationBundle]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    if panel.runModal() == .OK, let url = panel.url,
                       let bundleID = Bundle(url: url)?.bundleIdentifier {
                        step.argument.wrappedValue = bundleID
                    }
                }
            case .wallpaper:
                Button(step.argument.wrappedValue.isEmpty ? "Choose Image…" : URL(fileURLWithPath: step.argument.wrappedValue).lastPathComponent) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    if panel.runModal() == .OK, let url = panel.url {
                        step.argument.wrappedValue = url.path
                    }
                }
            default:
                EmptyView()
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func resourcePicker(_ title: String, selection: Binding<String>, resources: [HueResource]) -> some View {
        Picker(title, selection: selection) {
            Text("Choose…").tag("")
            if !selection.wrappedValue.isEmpty, !resources.contains(where: { $0.id == selection.wrappedValue }) {
                Text("Unavailable").tag(selection.wrappedValue)
            }
            ForEach(resources) { Text($0.name).tag($0.id) }
        }
    }
}
