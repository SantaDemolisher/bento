// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

struct HomeRoutineSettings: View {
    @ObservedObject private var service = HomeRoutineService.shared
    @State private var editor: HomeRoutine?
    @State private var confirmingRun: HomeRoutine?
    @State private var addingPlaylist = false // Bento: cues
    @State private var mousePermissionGranted = CGPreflightListenEventAccess()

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
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didActivateApplicationNotification
        )) { _ in mousePermissionGranted = CGPreflightListenEventAccess() }
        .sheet(item: $editor) { item in
            HomeRoutineEditor(routine: item, snapshot: nil) { updated in
                service.save(updated)
            }
        }
        .sheet(isPresented: $addingPlaylist) { // Bento: cues
            HomePlaylistSheet { service.save($0) }
        }
        .confirmationDialog("Run \(confirmingRun?.title ?? "routine")?",
                            isPresented: Binding(get: { confirmingRun != nil }, set: { if !$0 { confirmingRun = nil } }),
                            presenting: confirmingRun) { item in
            Button("Run Now") { service.runSaved(item) }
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
                    Button("Playlist Button…") { addingPlaylist = true } // Bento: cues
                    Divider()
                    Button("Lights Out Template") {
                        // Bento: automation — only the device steps this Mac can run.
                        Task {
                            let presence = await service.refreshDevices(maxAge: .seconds(30))
                            editor = HomeRoutine.lightsOut(for: presence, huePaired: service.hueHost != nil)
                        }
                    }
                    Button("Night Switch Template") { editor = HomeRoutine.template(.nightSwitch) }
                } label: {
                    Label("Add Routine", systemImage: "plus")
                }
                .fixedSize()
            }
            if service.routines.isEmpty {
                Text("Start with Lights Out or Night Switch, add a button that plays a playlist, or build a routine one action at a time.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(service.routines) { routine in
                Divider()
                routineRow(routine)
            }
            if !mousePermissionGranted && service.routines.contains(where: { routine in
                routine.steps.contains { [.mouseLightOff, .mouseColor, .nightSwitch].contains($0.action) }
            }) {
                HStack {
                    Text("Mouse lighting may need Input Monitoring.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Allow Input Monitoring…") {
                        mousePermissionGranted = CGPreflightListenEventAccess() || CGRequestListenEventAccess()
                    }
                }
            }
            if let status = service.status?.line(now: Date()) {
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
            Image(systemName: routine.scheduled ? "clock" : routine.symbolName)
                .foregroundStyle(.tertiary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(routine.title).fontWeight(.medium)
                if let date = routine.nextRun(after: Date()) {
                    Text("Next run \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(routine.isPlaylist ? "Plays in one click"
                         : "\(routine.steps.count) action\(routine.steps.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if service.runningID == routine.id {
                Button("Cancel") { service.cancel() }
            } else {
                Button(routine.isPlaylist ? "Play" : "Run") {
                    if routine.isPlaylist { service.runSaved(routine) } else { confirmingRun = routine }
                }
                .disabled(service.runningID != nil || routine.steps.isEmpty)
            }
            Button("Edit") { editor = routine }
            Menu {
                Button(routine.menuBar == true ? "Remove from Menu Bar" : "Show in Menu Bar") { // Bento: cues
                    service.setMenuBar(routine.menuBar != true, for: routine.id)
                }
                .disabled(routine.steps.isEmpty)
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
    /// Bento: final — the bridge being paired; shows the guided step.
    @State private var pairingHost: String?

    var body: some View {
        SettingsCard {
            HStack(spacing: 10) {
                PanelIconChip(symbol: "lightbulb.led.wide.fill", tint: PanelSectionID.home.accent, size: 26,
                              filled: service.hueHost != nil)
                Text("Philips Hue").font(.headline)
                Spacer()
                if service.connecting, pairingHost == nil { ProgressView().controlSize(.small) }
                if service.hueHost != nil {
                    Button("Refresh") { Task { await service.refreshLights() } }
                        .disabled(service.connecting)
                    Menu("Bridge") {
                        Button("Disconnect", role: .destructive) { service.disconnect() }
                    }
                    .fixedSize()
                }
            }
            if let pairing = pairingHost {
                HuePairingFlow(host: pairing) { pairingHost = nil }
            } else if let host = service.hueHost {
                Text(host).font(.caption.monospaced()).foregroundStyle(.secondary)
                if let snapshot = service.snapshot {
                    if snapshot.rooms.isEmpty {
                        Text("No rooms or zones were found.").foregroundStyle(.secondary)
                    }
                    ForEach(snapshot.rooms) { room in
                        Divider()
                        HueRoomControls(room: room, light: snapshot.light(for: room),
                                        scenes: snapshot.scenes.filter { $0.group?.rid == room.id },
                                        supportsColor: snapshot.supportsColor(in: room))
                    }
                }
            } else {
                connectSteps
            }
            if pairingHost == nil, let error = service.hueStatus {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if pairingHost == nil, service.hueNeedsPairing, service.hueHost != nil {
                HStack {
                    Text("Pairing again takes one button press on your bridge.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Pair Again…", action: repair)
                        .buttonStyle(.borderedProminent)
                        .tint(PanelSectionID.home.accent)
                        .disabled(service.connecting)
                }
            }
        }
        .task { await service.refreshLights() }
        .onAppear { if service.hueRepairRequested { repair() } }
        .onChange(of: service.hueRepairRequested) { _, requested in if requested { repair() } }
    }

    /// Not connected: one address, one button. A key from elsewhere is the
    /// rare case and waits behind a disclosure.
    private var connectSteps: some View {
        VStack(alignment: .leading, spacing: 12) {
            if service.canImportLightsOut {
                HStack {
                    Text("Use your existing Lights Out pairing.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Import from Lights Out") { Task { await service.importLightsOut() } }
                        .buttonStyle(.borderedProminent)
                        .tint(PanelSectionID.home.accent)
                }
                Divider()
            }
            HStack(alignment: .top, spacing: 10) {
                SetupStepNumber(number: 1, tint: PanelSectionID.home.accent, done: !host.isEmpty)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your bridge's address").fontWeight(.medium)
                    TextField("192.168.1.20", text: $host)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                    Text("In the Hue app: Settings › My Hue System › your bridge › IP address.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                SetupStepNumber(number: 2, tint: PanelSectionID.home.accent, done: false)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pair with one button press").fontWeight(.medium)
                    Button {
                        pairingHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
                    } label: {
                        Label("Pair with Bridge…", systemImage: "link")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PanelSectionID.home.accent)
                    .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.connecting)
                }
            }
            DisclosureGroup("I already have an app key") {
                VStack(alignment: .leading, spacing: 9) {
                    SecureField("Hue app key", text: $appKey)
                        .textFieldStyle(.roundedBorder)
                    Button("Connect with Key") {
                        Task {
                            if await service.connect(host: host, key: appKey) { appKey = "" }
                        }
                    }
                    .disabled(host.isEmpty || appKey.isEmpty)
                }
                .padding(.top, 8)
            }
            .font(.callout)
        }
        .disabled(service.connecting)
    }

    private func repair() {
        service.hueRepairRequested = false
        guard let current = service.hueHost else { return }
        host = current
        pairingHost = current
    }
}

/// A numbered step marker that turns into a tick when done.
struct SetupStepNumber: View {
    let number: Int
    var tint: Color = .accentColor
    var done: Bool

    var body: some View {
        ZStack {
            Circle().fill(done ? AnyShapeStyle(Color.green)
                          : AnyShapeStyle(LinearGradient(colors: [tint.opacity(0.85), tint],
                                                         startPoint: .top, endPoint: .bottom)))
            if done {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                    .transition(.scale.combined(with: .opacity))
            } else {
                Text("\(number)").font(.system(size: 11, weight: .bold, design: .rounded))
            }
        }
        .foregroundStyle(.white)
        .frame(width: 22, height: 22)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: done)
        .accessibilityHidden(true)
    }
}

/// Bento: final — "Press the button on your bridge": a big, friendly step
/// that keeps asking the bridge for a key for 30 seconds, so the owner can
/// walk to the bridge and press it without coming back to click anything.
struct HuePairingFlow: View {
    enum Phase: Equatable { case waiting, paired, timedOut }

    let host: String
    let finish: () -> Void
    /// Offscreen snapshots: a fixed phase and seconds left; nothing is sent.
    var preview: (phase: Phase, remaining: Int)?
    @ObservedObject private var service = HomeRoutineService.shared
    @State private var phase: Phase = .waiting
    @State private var pairingWindow = HuePairingWindow()
    @State private var attempt: Task<Void, Never>?
    @State private var pulse = false

    private var currentPhase: Phase { preview?.phase ?? phase }

    var body: some View {
        VStack(spacing: 14) {
            switch currentPhase {
            case .waiting: waiting
            case .paired: paired
            case .timedOut: timedOut
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.04)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 0.8)
        )
        .onAppear { if preview == nil { start() } }
        .onDisappear { attempt?.cancel() }
        .animation(.easeOut(duration: 0.25), value: currentPhase)
    }

    private var tint: Color {
        switch currentPhase {
        case .waiting: return PanelSectionID.home.accent
        case .paired: return .green
        case .timedOut: return .orange
        }
    }

    private var waiting: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let remaining = preview?.remaining ?? pairingWindow.secondsRemaining()
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(tint.opacity(0.15), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: CGFloat(remaining) / CGFloat(HuePairingWindow.seconds))
                        .stroke(LinearGradient(colors: [PanelPalette.amber, .orange], startPoint: .top,
                                               endPoint: .bottom),
                                style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: remaining)
                    bridgeDrawing
                }
                .frame(width: 112, height: 112)
                VStack(spacing: 5) {
                    Text("Press the button on your bridge")
                        .font(.title3.bold())
                    Text("It's the big round button on top of the Hue bridge. Bento keeps listening, so you don't need to click anything here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 360)
                }
                HStack(spacing: 10) {
                    Label("\(remaining)s left", systemImage: "timer")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .contentTransition(.numericText(countsDown: true))
                    Text("·").foregroundStyle(.tertiary)
                    Text(host).font(.callout.monospaced()).foregroundStyle(.secondary)
                }
                Button("Cancel", action: cancel)
                    .controlSize(.regular)
            }
        }
    }

    /// The bridge from above: a rounded square with its glowing button.
    private var bridgeDrawing: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [Color.white, Color(white: 0.86)], startPoint: .top, endPoint: .bottom))
                .frame(width: 56, height: 56)
                .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
            Circle()
                .fill(tint.opacity(0.35))
                .frame(width: 34, height: 34)
                .scaleEffect(pulse ? 1.25 : 0.9)
                .opacity(pulse ? 0 : 0.9)
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.97), Color(white: 0.82)], startPoint: .top,
                                     endPoint: .bottom))
                .overlay(Circle().strokeBorder(tint, lineWidth: 2))
                .frame(width: 26, height: 26)
            Image(systemName: "hand.point.down.fill")
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .offset(y: -26)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true }
        }
        .accessibilityHidden(true)
    }

    private var paired: some View {
        VStack(spacing: 10) {
            PanelIconChip(symbol: "checkmark", tint: .green, size: 52, filled: true)
            Text("Paired with your bridge").font(.title3.bold())
            Text(roomsLine).font(.callout).foregroundStyle(.secondary)
            Button("Done", action: finish)
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.large)
        }
    }

    private var roomsLine: String {
        guard let rooms = service.snapshot?.rooms.count, rooms > 0 else {
            return "Your rooms appear here and in the panel's Home tab."
        }
        return "Found \(rooms) room\(rooms == 1 ? "" : "s"). They're in the panel's Home tab too."
    }

    private var timedOut: some View {
        VStack(spacing: 10) {
            PanelIconChip(symbol: "hand.raised.fill", tint: .orange, size: 52)
            Text("The bridge didn't hear a press").font(.title3.bold())
            Text(service.hueStatus.flatMap { $0.contains("link button") ? nil : $0 }
                 ?? "Make sure the address is right and the bridge is on the same network, then try again.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360)
            HStack {
                Button("Cancel", action: cancel)
                Button("Try Again", action: start)
                    .buttonStyle(.borderedProminent)
                    .tint(PanelSectionID.home.accent)
            }
            .controlSize(.large)
        }
    }

    private func start() {
        attempt?.cancel()
        phase = .waiting
        let window = HuePairingWindow()
        pairingWindow = window
        attempt = Task { @MainActor in
            while .now < window.deadline, !Task.isCancelled {
                let paired = await service.pairNewBridge(host: host, before: window.deadline) {
                    phase = .paired
                    attempt = nil
                }
                if paired {
                    Task { await service.refreshLights() }
                    return
                }
                try? await Task.sleep(until: window.nextAttempt(), clock: .continuous)
            }
            if !Task.isCancelled { phase = .timedOut }
        }
    }

    private func cancel() {
        guard phase != .paired else { return }
        attempt?.cancel()
        finish()
    }
}

struct HueRoomControls: View {
    @ObservedObject private var service = HomeRoutineService.shared
    let room: HueResource
    let light: HueResource?
    let scenes: [HueResource]
    let supportsColor: Bool
    @State private var brightness: Double = 50
    @State private var editingBrightness = false
    @State private var pickerColor = Color.orange
    @State private var showColor = false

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
                    .toggleStyle(.switch)
                    .controlSize(.small)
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
            if let light, light.dimming != nil || supportsColor {
                HStack {
                    if light.dimming != nil {
                        Image(systemName: "sun.min").foregroundStyle(.secondary)
                        Slider(value: $brightness, in: 1...100, step: 1) { editing in
                            editingBrightness = editing
                            if !editing { change(.brightness(id: light.id, percent: brightness)) }
                        }
                        .accessibilityLabel("\(room.name) brightness")
                        Text("\(Int(brightness.rounded()))%")
                            .font(.caption.monospacedDigit())
                            .frame(width: 38, alignment: .trailing)
                    }
                    if supportsColor {
                        Button {
                            showColor.toggle()
                        } label: {
                            Image(systemName: "paintpalette")
                                .accessibilityLabel("Room color")
                        }
                        .help("Room color")
                        .popover(isPresented: $showColor, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 10) {
                                ColorPicker("Room color", selection: $pickerColor, supportsOpacity: false)
                                let operation = colorOperation(for: light.id)
                                let turnsOff = if case .room(_, false)? = operation { true } else { false }
                                Button(turnsOff ? "Turn Room Off" : "Apply Color") {
                                    guard let operation else { return }
                                    showColor = false
                                    change(operation)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(operation == nil)
                            }
                            .padding(14)
                            .frame(width: 205)
                        }
                    }
                }
            }
        }
        .onChange(of: light?.dimming?.displayBrightness, initial: true) { _, value in
            if !editingBrightness, let value { brightness = value }
        }
        .disabled(service.connecting)
    }

    private func colorOperation(for id: String) -> HueOperation? {
        guard let color = NSColor(pickerColor).usingColorSpace(.sRGB) else { return nil }
        return HueOperation.roomColor(id: id, red: color.redComponent, green: color.greenComponent,
                                      blue: color.blueComponent)
    }

    private func change(_ operation: HueOperation) {
        Task { await service.changeLight(operation) }
    }
}

struct HomeRoutineEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var service = HomeRoutineService.shared
    @State var routine: HomeRoutine
    let snapshot: HueSnapshot?
    /// Offscreen snapshots: fixed accessories and Shortcuts; nothing is probed.
    var previewDevices: HomeDevicePresence?
    var previewShortcuts: [String]?
    let save: (HomeRoutine) -> Void

    init(routine: HomeRoutine, snapshot: HueSnapshot?, previewDevices: HomeDevicePresence? = nil,
         previewShortcuts: [String]? = nil, save: @escaping (HomeRoutine) -> Void) {
        _routine = State(initialValue: routine)
        self.snapshot = snapshot
        self.previewDevices = previewDevices
        self.previewShortcuts = previewShortcuts
        self.save = save
    }

    private var devices: HomeDevicePresence { previewDevices ?? service.devices }
    private var shortcutNames: [String] { previewShortcuts ?? service.shortcutNames }
    private var hueSnapshot: HueSnapshot? { snapshot ?? service.snapshot }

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
                Toggle("Menu bar button", isOn: Binding(get: { routine.menuBar == true }, // Bento: cues
                                                        set: { routine.menuBar = $0 ? true : nil }))
                    .help("One click in the menu bar runs this routine.")
            }
            if routine.steps.contains(where: { $0.action == .nightSwitch }) {
                if routine.scheduling == .once {
                    Button(nightSwitchScheduleTitle) {
                        if let next = nightSwitchSchedule {
                            routine.date = next
                            routine.scheduled = true
                        }
                    }
                    .disabled(nightSwitchSchedule == nil)
                }
                Text("Night Switch requires an external display and keeps your Mac awake until the displays wake.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if routine.scheduled && routine.scheduling != .manual {
                Text("Scheduled routines run while Bento is open and the Mac is awake.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(routine.steps.enumerated()), id: \.element.id) { index, _ in
                        actionRow(index)
                    }
                    Menu {
                        let offered = HomeRoutine.Action.offered(with: devices)
                        ForEach(offered.filter { !Self.automation.contains($0) && !Self.cues.contains($0) }) { action in
                            Button(action.title) { routine.steps.append(.new(action)) }
                        }
                        Section("Music and Alexa") { // Bento: cues
                            ForEach(Self.cues) { action in
                                Button(action.title) { routine.steps.append(.new(action)) }
                            }
                        }
                        Section("Your own automation") {
                            ForEach(Self.automation) { action in
                                Button(action.title) { routine.steps.append(.new(action)) }
                            }
                        }
                    } label: {
                        Label("Add Action", systemImage: "plus")
                    }
                    .fixedSize()
                    // Bento: automation — look again for accessories as the menu is reached.
                    .onHover { inside in
                        if inside, previewDevices == nil { Task { await service.refreshDevices(maxAge: .seconds(5)) } }
                    }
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
                .disabled(routine.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || routine.steps.isEmpty
                          || (routine.scheduled && routine.scheduling == .once && routine.date <= Date()))
            }
        }
        .padding(22)
        .frame(width: 590, height: 460)
        .task {
            guard previewDevices == nil else { return }
            service.refreshShortcuts()
            await service.refreshDevices()
        }
        .onChange(of: routine.scheduling) { _, schedule in
            if schedule == .manual { routine.scheduled = false }
            if schedule == .once, routine.date <= Date() {
                routine.date = Date().addingTimeInterval(3600)
            }
        }
    }

    private var nightSwitchSchedule: Date? {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: routine.date)
        guard let hour = parts.hour, let minute = parts.minute else { return nil }
        return HomeRoutine.nightSwitchDate(hour: hour, minute: minute, after: Date())
    }

    private var nightSwitchScheduleTitle: String {
        nightSwitchSchedule.map { Calendar.current.isDateInToday($0) } == true
            ? "Schedule Tonight" : "Schedule Tomorrow"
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
            if step.wrappedValue.action.isMissingDevice(in: devices) {
                Label("This device isn't connected. The step stays in the routine and works again once it's back.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            switch step.wrappedValue.action {
            case .fireplace:
                resourcePicker("Scene", selection: step.argument, resources: hueSnapshot?.timedScenes ?? [],
                               placeholder: "Default Fireplace")
                HStack(spacing: 18) {
                    let brightness = Binding(get: { step.brightness.wrappedValue ?? HueOperation.windDownBrightness }, // Bento: cues
                                             set: { step.brightness.wrappedValue = $0 })
                    Stepper("Dim to \(brightness.wrappedValue)%", value: brightness, in: 1...100)
                    Stepper("Turn room off after \(step.count.wrappedValue) min", value: step.count, in: 1...1439)
                }
            case .hueScene:
                resourcePicker("Scene", selection: step.argument, resources: hueSnapshot?.scenes ?? [])
            case .roomOff:
                resourcePicker("Room", selection: step.argument, resources: hueSnapshot?.switchableRooms ?? [])
            case .mouseColor:
                ColorPicker("Mouse color", selection: Binding(get: {
                    let rgb = HomeMouseColor(hex: step.argument.wrappedValue) ?? .black
                    return Color(red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
                }, set: { picked in
                    guard let rgb = NSColor(picked).usingColorSpace(.sRGB) else { return }
                    func byte(_ channel: CGFloat) -> UInt8 { UInt8((min(max(channel, 0), 1) * 255).rounded()) }
                    step.argument.wrappedValue = HomeMouseColor(red: byte(rgb.redComponent), green: byte(rgb.greenComponent),
                                                                 blue: byte(rgb.blueComponent)).hex
                }), supportsOpacity: false)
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
            case .keyboardLightsOff:
                caption("Dims the Mac's keyboard backlight, and an EPOMAKER Galaxy70 when one is connected.")
            // Bento: automation
            case .shortcut:
                HStack {
                    TextField("Shortcut name", text: step.argument).textFieldStyle(.roundedBorder)
                    Menu("Choose") {
                        if shortcutNames.isEmpty {
                            Text("No shortcuts found")
                        }
                        ForEach(shortcutNames, id: \.self) { name in
                            Button(name) { step.argument.wrappedValue = name }
                        }
                    }
                    .fixedSize()
                }
                caption("Runs any shortcut from the Shortcuts app for up to a minute. Use one to control Apple Home (HomeKit) scenes and accessories.")
            case .webhook:
                webhookFields(step)
            case .script:
                TextField("Shell command", text: step.argument, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.callout.monospaced())
                    .textFieldStyle(.roundedBorder)
                caption("Runs with zsh for up to 30 seconds. A non-zero exit fails the step with its first error line.")
            case .openURL:
                TextField("https://…, home://, shortcuts://…", text: step.argument).textFieldStyle(.roundedBorder)
                if let problem = problem({ _ = try HomeLink.url(from: step.argument.wrappedValue) },
                                         when: step.argument.wrappedValue) {
                    problemLabel(problem)
                }
                caption("Opens a web page or an app link, such as home:// for the Home app or homeassistant:// for Home Assistant.")
            case .wait:
                HStack(spacing: 8) {
                    TextField("Seconds", value: Binding(get: { HomeWait.seconds(step.count.wrappedValue) },
                                                        set: { step.count.wrappedValue = HomeWait.seconds($0) }),
                              format: .number)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                    Stepper(step.count.wrappedValue == 1 ? "second" : "seconds", value: step.count, in: HomeWait.range)
                }
                caption("Pauses before the next action. Canceling the routine ends the wait.")
            // Bento: cues
            case .dockLightOff:
                caption("Cuts power to the empty USB sockets on a Dell D6000 dock, where a monitor light bar gets its power.")
                if previewDevices == nil { HomeDockLightTest() }
            case .playMusic:
                PlaylistField(link: step.argument)
            case .askAlexa:
                HStack(spacing: 6) {
                    Text("“Alexa,").foregroundStyle(.secondary)
                    TextField("play rain sounds", text: step.argument).textFieldStyle(.roundedBorder)
                    Text("”").foregroundStyle(.secondary)
                }
                caption("Your Mac says this out loud through its own speakers, so an Echo in the room hears it. Nothing is sent anywhere.")
            default:
                EmptyView()
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    // Bento: automation
    static let automation: [HomeRoutine.Action] = [.shortcut, .webhook, .script, .openURL, .wait]
    static let cues: [HomeRoutine.Action] = [.playMusic, .askAlexa]

    @ViewBuilder
    private func webhookFields(_ step: Binding<HomeRoutine.Step>) -> some View {
        let method = Binding(get: { step.wrappedValue.method ?? HomeWebhook.Method.post.rawValue },
                             set: { step.wrappedValue.method = $0 })
        HStack {
            Picker("Method", selection: method) {
                ForEach(HomeWebhook.Method.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            TextField("https://homeassistant.local:8123/api/webhook/…", text: step.argument)
                .textFieldStyle(.roundedBorder)
        }
        if method.wrappedValue == HomeWebhook.Method.post.rawValue {
            TextField("Content type (optional), e.g. application/json", text: Binding(
                get: { step.wrappedValue.contentType ?? "" }, set: { step.wrappedValue.contentType = $0 }))
                .textFieldStyle(.roundedBorder)
            TextField("Request body (optional), sent as-is", text: Binding(
                get: { step.wrappedValue.body ?? "" }, set: { step.wrappedValue.body = $0 }), axis: .vertical)
                .lineLimit(1...5)
                .font(.callout.monospaced())
                .textFieldStyle(.roundedBorder)
        }
        if let problem = problem({
            _ = try HomeWebhook.request(url: step.wrappedValue.argument, method: step.wrappedValue.method,
                                        body: step.wrappedValue.body, contentType: step.wrappedValue.contentType)
        }, when: step.wrappedValue.argument) {
            problemLabel(problem)
        }
        caption("Settings exports omit the webhook address and body. Enter them again if they are missing after import.")
        caption("For Home Assistant, IFTTT, Node-RED and the like. Bento sends it only when the routine runs; a reply outside 200–299 fails the step.")
    }

    /// The validation message for a field the user has started filling in.
    private func problem(_ validate: () throws -> Void, when text: String) -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do { try validate(); return nil } catch { return error.localizedDescription }
    }

    private func problemLabel(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.caption)
            .foregroundStyle(.orange)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func resourcePicker(_ title: String, selection: Binding<String>, resources: [HueResource],
                                placeholder: String = "Choose…") -> some View {
        Picker(title, selection: selection) {
            Text(placeholder).tag("")
            if !selection.wrappedValue.isEmpty, !resources.contains(where: { $0.id == selection.wrappedValue }) {
                Text("Unavailable").tag(selection.wrappedValue)
            }
            ForEach(resources) { resource in
                let group = hueSnapshot?.room(for: resource)
                Text(group.map { "\(resource.name) · \($0.name)" } ?? resource.name).tag(resource.id)
            }
        }
    }
}
