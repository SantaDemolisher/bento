// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// Bento: cues — paste a link, name it, done: a routine that plays one thing.
struct HomePlaylistSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var link: String
    @State private var name: String
    @State private var menuBar = true
    let save: (HomeRoutine) -> Void

    init(link: String = "", name: String = "", save: @escaping (HomeRoutine) -> Void) {
        _link = State(initialValue: link)
        _name = State(initialValue: name)
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Playlist Button").font(.title2.bold())
            PlaylistField(link: $link)
            TextField("Name, such as Focus or Wind Down", text: $name)
                .textFieldStyle(.roundedBorder)
            Toggle("Show it in the menu bar", isOn: $menuBar)
            Text("It's also in the panel's Home tab and the launcher, where “play” and its name find it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Button") {
                    save(.playlist(named: name, link: link, menuBar: menuBar))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled((try? HomeMusic.target(from: link)) == nil)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}

/// The link or playlist name a music step plays, with what is wrong with it.
struct PlaylistField: View {
    @Binding var link: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("https://open.spotify.com/playlist/…", text: $link)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Playlist link")
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text("In Spotify, choose Share › Copy link to playlist. The first time, macOS asks to let Bento start Spotify. You can also type the name of a playlist in the Music app; other links just open.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var problem: String? {
        guard !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do { _ = try HomeMusic.target(from: link); return nil } catch { return error.localizedDescription }
    }
}

/// Only eyes can tell whether a light with no data connection went off, so
/// this cuts the sockets and asks.
struct HomeDockLightTest: View {
    enum Phase { case idle, cutting, asking, works, stayedOn, unavailable }

    @State var phase = Phase.idle

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch phase {
            case .idle, .cutting:
                Button("Test My Light…", action: start).disabled(phase == .cutting)
            case .asking:
                HStack {
                    Text("Did your light go off?")
                    Button("Yes") { finish(.works) }
                    Button("No") { finish(.stayedOn) }
                }
            case .works:
                Label("Lights Out can switch this light.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .stayedOn:
                Label("This socket keeps its power on, as charging sockets do. Plug the light into a different one on the dock, the back ones first, and test again. If none works, a smart plug in your Hue room will switch it.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Test Again", action: start)
            case .unavailable:
                Text("No empty, powered socket was found on the dock. If a routine is holding the lights off, restore them first.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again", action: start)
            }
        }
        .font(.callout)
        .controlSize(.small)
        .onDisappear {
            if phase == .asking { HomeRoutineService.shared.endDockLightTest() }
            phase = .idle
        }
    }

    private func start() {
        phase = .cutting
        Task {
            let cut = await HomeRoutineService.shared.testDockLight()
            // Closed before the dock answered: nobody is left to say Yes or No.
            guard phase == .cutting else { return HomeRoutineService.shared.endDockLightTest() }
            phase = cut ? .asking : .unavailable
        }
    }

    private func finish(_ result: Phase) {
        phase = result
        HomeRoutineService.shared.endDockLightTest()
    }
}
