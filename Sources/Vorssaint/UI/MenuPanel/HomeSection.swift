// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct HomeSection: View {
    let collapsible: Bool

    var body: some View {
        PanelSection(.home, title: "Home & Routines", collapsible: collapsible) {
            if AppFeature.homeRoutines.isAvailable { HomePanelRoutines() }
            if AppFeature.autoClicker.isAvailable {
                HStack {
                    Label("Auto Clicker", systemImage: "cursorarrow.click.2")
                    Spacer()
                    AutoClickerRunControls()
                }
            }
        }
    }
}

private struct HomePanelRoutines: View {
    @ObservedObject private var service = HomeRoutineService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let next = service.nextRun {
                    Text("Next routine \(next.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Home Settings") {
                    SettingsRouter.shared.request(AppFeature.homeRoutines.settingsDestination)
                    appDelegate()?.openSettingsWindow()
                }
                .buttonStyle(.link)
            }
            ForEach(service.routines) { routine in
                HStack {
                    Label(routine.title, systemImage: routine.scheduled ? "clock" : "sparkles")
                    Spacer()
                    if service.runningID == routine.id {
                        Button("Cancel") { service.cancel() }
                    } else {
                        Button("Run") { service.run(routine) }.disabled(service.runningID != nil)
                    }
                }
            }
            if service.lightingHeld {
                Button("Restore Device Lighting") { service.restoreLighting() }
            }
            if let snapshot = service.snapshot {
                ForEach(snapshot.rooms) { room in
                    HueRoomControls(room: room, light: snapshot.light(for: room),
                                    scenes: snapshot.scenes.filter { $0.group?.rid == room.id })
                }
            } else if let status = service.hueStatus {
                Text(status).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .task { await service.refreshLights() }
    }
}
