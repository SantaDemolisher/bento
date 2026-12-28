// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

struct HomeSection: View {
    let collapsible: Bool
    /// Offscreen snapshots pass fixed bridge contents; nothing is contacted.
    var fixture: HueSnapshot?

    var body: some View {
        PanelSection(.home, title: "Home & Routines", collapsible: collapsible) {
            if AppFeature.homeRoutines.isAvailable { HomePanelRoutines(fixture: fixture) }
            if AppFeature.autoClicker.isAvailable {
                HStack(spacing: 9) {
                    PanelIconChip(symbol: "cursorarrow.click.2", tint: PanelSectionID.home.accent)
                    Text("Auto Clicker").font(.system(size: 12, weight: .medium))
                    Spacer()
                    AutoClickerRunControls()
                }
                .panelCard()
            }
        }
    }
}

private struct HomePanelRoutines: View {
    var fixture: HueSnapshot?
    @ObservedObject private var service = HomeRoutineService.shared

    private var snapshot: HueSnapshot? { fixture ?? service.snapshot }

    var body: some View {
        // Every minute, so a finished routine's line goes away and a failure's time stays right.
        TimelineView(.everyMinute) { _ in content }
            .font(.callout)
            .task { if fixture == nil { await service.refreshLights() } }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Bento: polish — empty: one sentence and one button, like every
            // other tab. Otherwise the settings link sits under the list.
            if service.routines.isEmpty, snapshot?.rooms.isEmpty != false {
                HStack(alignment: .top, spacing: 10) {
                    PanelIconChip(symbol: "lightbulb.2.fill", tint: PanelSectionID.home.accent, size: 30)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Connect a Hue bridge or add a routine to control your lights from here.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Set Up Home…", action: openSettings)
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                            .tint(PanelSectionID.home.accent)
                    }
                }
                .panelHeroCard(tint: PanelSectionID.home.accent, active: false)
            }
            // Bento: final — every room is a card of its own: a switch, a
            // brightness slider and its colours or scenes.
            if let snapshot {
                ForEach(snapshot.rooms) { room in
                    HuePanelRoomCard(room: room, light: snapshot.light(for: room),
                                     scenes: snapshot.scenes.filter { $0.group?.rid == room.id },
                                     supportsColor: snapshot.supportsColor(in: room),
                                     interactive: fixture == nil)
                }
            }
            if !service.routines.isEmpty {
                VStack(spacing: 0) {
                    ForEach(service.routines) { routine in
                        HStack(spacing: 9) {
                            PanelIconChip(symbol: routine.scheduled ? "clock.fill" : routine.symbolName,
                                          tint: PanelSectionID.home.accent)
                            Text(routine.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Spacer()
                            if service.runningID == routine.id {
                                Button("Cancel") { service.cancel() }
                            } else {
                                Button(routine.isPlaylist ? "Play" : "Run") { service.runSaved(routine) }
                                    .disabled(service.runningID != nil)
                            }
                        }
                        .controlSize(.small)
                        .frame(minHeight: 28)
                    }
                }
                .panelCard()
            }
            if service.lightingHeld {
                Button("Restore Device Lighting") { service.restoreLighting() }
                    .controlSize(.small)
            }
            ForEach(HomeRoutineStatus.lines(hue: service.hueStatus, routine: service.status, now: Date()), id: \.self) { status in
                Label(status, systemImage: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if service.hueNeedsPairing, service.hueHost != nil {
                Button("Pair Again…") {
                    service.hueRepairRequested = true
                    openSettings()
                }
                .controlSize(.small)
                .help("Press the link button on the Hue bridge, then choose Pair in Settings.")
            }
            if !service.routines.isEmpty || snapshot?.rooms.isEmpty == false {
                HStack {
                    if let next = service.nextRun {
                        Label("Next routine \(next.formatted(date: .abbreviated, time: .shortened))",
                              systemImage: "clock")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Home Settings…", action: openSettings)
                        .controlSize(.small)
                }
            }
        }
    }

    private func openSettings() {
        SettingsRouter.shared.request(AppFeature.homeRoutines.settingsDestination)
        appDelegate()?.openSettingsWindow()
    }
}

/// Bento: final — one Hue room in the panel: an on/off switch, a brightness
/// slider that applies on release, colour swatches when the room has colour
/// lights, and its scenes. Every change goes through the room's grouped
/// light, like the room controls in Settings.
struct HuePanelRoomCard: View {
    let room: HueResource
    let light: HueResource?
    let scenes: [HueResource]
    let supportsColor: Bool
    var interactive = true
    @ObservedObject private var service = HomeRoutineService.shared
    @State private var brightness: Double = 50
    @State private var editingBrightness = false
    @Environment(\.colorScheme) private var colorScheme

    private struct Swatch: Identifiable {
        let id: String
        let color: Color
        let xy: HueResource.XY
    }

    /// Two whites, then a short colour wheel.
    private static let swatches: [Swatch] = [
        Swatch(id: "Warm white", color: Color(red: 1.0, green: 0.80, blue: 0.55), xy: .init(x: 0.4596, y: 0.4105)),
        Swatch(id: "Daylight", color: Color(red: 0.93, green: 0.95, blue: 1.0), xy: .init(x: 0.3227, y: 0.3290)),
        Swatch(id: "Red", color: Color(red: 1.0, green: 0.23, blue: 0.19), xy: .init(x: 0.6750, y: 0.3220)),
        Swatch(id: "Orange", color: Color(red: 1.0, green: 0.58, blue: 0.0), xy: .init(x: 0.5614, y: 0.4156)),
        Swatch(id: "Pink", color: Color(red: 1.0, green: 0.33, blue: 0.62), xy: .init(x: 0.4500, y: 0.2200)),
        Swatch(id: "Purple", color: Color(red: 0.62, green: 0.35, blue: 0.96), xy: .init(x: 0.2725, y: 0.1096)),
        Swatch(id: "Blue", color: Color(red: 0.0, green: 0.48, blue: 1.0), xy: .init(x: 0.1670, y: 0.0400)),
        Swatch(id: "Green", color: Color(red: 0.20, green: 0.80, blue: 0.35), xy: .init(x: 0.2151, y: 0.7106)),
    ]

    private var isOn: Bool { light?.on?.on ?? false }
    private var tint: Color { PanelSectionID.home.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                PanelIconChip(symbol: isOn ? "lightbulb.fill" : "lightbulb", tint: tint, size: 30, filled: isOn)
                VStack(alignment: .leading, spacing: 1) {
                    Text(room.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(stateLine)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: stateLine)
                }
                Spacer(minLength: 6)
                if !scenes.isEmpty { scenesMenu }
                if let light, let on = light.on?.on {
                    Toggle(room.name, isOn: Binding(get: { on }, set: { value in
                        change(.room(id: light.id, on: value))
                    }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(tint)
                    .accessibilityLabel("\(room.name) lights")
                }
            }
            if let light {
                if light.dimming != nil {
                    HStack(spacing: 8) {
                        Image(systemName: "sun.min.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Slider(value: $brightness, in: 1...100) { editing in
                            editingBrightness = editing
                            if !editing {
                                brightness = brightness.rounded()
                                change(.brightness(id: light.id, percent: brightness))
                            }
                        }
                        .tint(tint)
                        .controlSize(.small)
                        .accessibilityLabel("\(room.name) brightness")
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(tint)
                        Text("\(Int(brightness.rounded()))%")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .frame(width: 34, alignment: .trailing)
                    }
                    .opacity(isOn ? 1 : 0.55)
                }
                if supportsColor {
                    HStack(spacing: 7) {
                        ForEach(Self.swatches) { swatch in
                            Button {
                                change(.color(id: light.id, xy: swatch.xy))
                            } label: {
                                Circle()
                                    .fill(swatch.color)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.7))
                                    .frame(width: 18, height: 18)
                                    .shadow(color: swatch.color.opacity(colorScheme == .dark ? 0.55 : 0.35), radius: 2.5)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(swatch.id)
                            .accessibilityLabel("\(room.name): \(swatch.id)")
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 1)
                }
            } else {
                Text("This room has no light group the bridge can switch.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .panelHeroCard(tint: tint, active: isOn)
        .onChange(of: light?.dimming?.displayBrightness, initial: true) { old, level in
            guard !editingBrightness, let level else { return }
            // The first reading lands as is; later bridge updates glide.
            if old == level { brightness = level } else { withAnimation(.snappy) { brightness = level } }
        }
        .disabled(service.connecting && interactive)
    }

    private var stateLine: String {
        guard let light else { return scenes.isEmpty ? "No lights" : "\(scenes.count) scenes" }
        guard light.on?.on == true else { return "Off" }
        let level = light.dimming?.displayBrightness.map { "\(Int($0.rounded()))%" }
        return ["On", level].compactMap { $0 }.joined(separator: " · ")
    }

    private var scenesMenu: some View {
        Menu {
            ForEach(scenes) { scene in
                Button(scene.name) {
                    change(.scene(id: scene.id, dynamic: scene.auto_dynamic == true, brightness: nil))
                }
            }
        } label: {
            Label("Scenes", systemImage: "sparkles")
                .font(.system(size: 11, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Recall a scene in \(room.name)")
    }

    private func change(_ operation: HueOperation) {
        guard interactive else { return }
        Task { await service.changeLight(operation) }
    }
}
