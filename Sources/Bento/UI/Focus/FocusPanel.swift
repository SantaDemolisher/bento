// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct FocusPanel: View {
    var collapsible = true
    @ObservedObject var service = FocusService.shared
    @ObservedObject var timer = NotchTimerService.shared

    var body: some View {
        PanelSection(.focus, title: "Focus", collapsible: collapsible) {
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("One thing", systemImage: "scope")
                        .font(.caption.weight(.semibold)).foregroundStyle(.indigo)
                    TextField("What are you working on?", text: service.binding(\.intention))
                        .accessibilityLabel("Your intention")
                }
                FocusSessionControls(service: service, timer: timer)
                if service.configuration.showsAgenda {
                    Divider()
                    Text("Today").font(.subheadline.weight(.semibold))
                    FocusAgendaRows(agenda: service.agenda, maxItems: 3)
                }
                Divider()
                HStack {
                    Button("Screen Time") { FocusSettings.open(.screenTime) }
                    Spacer()
                    Button("Block Rules") { FocusSettings.open(.rules) }
                }
                .font(.caption)
                .buttonStyle(.link)
                MacSettingsLink(title: "macOS Focus Settings…", page: .focus,
                                help: "Do Not Disturb and your other macOS Focus modes")
            }
        }
    }
}

struct FocusSessionControls: View {
    @ObservedObject var service: FocusService
    var expanded = false
    @ObservedObject var timer = NotchTimerService.shared
    @ObservedObject private var hard = FocusHardBlockClient.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if timer.session.isFocusOwned {
                active
            } else if let endsAt = hard.endsAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Label("Hard lock · \(FocusDisplay.duration(endsAt.timeIntervalSince(context.date)))",
                          systemImage: "lock.shield.fill")
                        .foregroundStyle(.indigo)
                }
            } else {
                if timer.session.hasSession {
                    Label("A separate Island timer is active.", systemImage: "timer")
                        .font(.caption).foregroundStyle(.secondary)
                }
                FocusDurationPicker(minutes: service.binding(\.focusMinutes))
                .disabled(timer.session.hasSession)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { startButtons }.fixedSize()
                    VStack(alignment: .leading, spacing: 6) { startButtons }
                }
                .disabled(timer.session.hasSession || hard.isWorking)
            }
            if expanded, !NotchTimerSupport.isEnabled() {
                Text("Enable the timer in Dynamic Island settings to show sessions at the top of the screen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let message = service.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var startButtons: some View {
        Button { service.start(pomodoro: false) } label: {
            Label("Start Focus", systemImage: "play.fill")
        }
        .buttonStyle(.borderedProminent)
        .tint(.indigo)
        Button("Pomodoro") { service.start(pomodoro: true) }
            .buttonStyle(.bordered)
    }

    private var active: some View {
        let session = timer.session
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(phaseTitle(session), systemImage: session.isFocusLocked ? "lock.shield.fill" : "scope")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.indigo)
                    if session.mode == .pomodoro {
                        Text("Round \(session.sessionNumber) of \(session.configuration.totalSessions)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if session.isRunning {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in clock(session) }
                } else {
                    clock(session)
                }
            }
            // Bento: pin — how far through this phase, filling as it runs.
            if session.duration > 0, !session.countsUp, !session.completed {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    PanelLevelBar(fraction: 1 - session.reading(at: timer.now) / session.duration,
                                  colors: session.phase == .focus ? PanelVibrance.focusColors
                                      : [Color.teal.opacity(0.8), .mint],
                                  height: 5)
                }
                .frame(height: 5)
            }
            HStack {
                if session.canStartNext {
                    Button(session.nextPhase == .focus ? "Start Focus" : "Start Break") { service.nextPhase() }
                        .buttonStyle(.borderedProminent).tint(.indigo)
                } else if !session.completed, !session.isFocusLocked {
                    Button(session.isPaused ? "Resume" : "Pause") { service.resumeOrPause() }
                }
                if !session.isFocusLocked || session.completed {
                    Button(session.completed && !session.canStartNext ? "Done" : "End") { service.dismissSession() }
                }
            }
        }
    }

    private func clock(_ session: NotchTimerSession) -> some View {
        Text(NotchTimerSupport.clockText(for: session, at: timer.now))
            .font(.system(size: 29, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(.primary).contentTransition(.numericText(countsDown: true))
    }

    private func phaseTitle(_ session: NotchTimerSession) -> String {
        if session.completed { return session.canStartNext ? "Round complete" : "Session complete" }
        if session.isPaused { return "Paused" }
        if session.isFocusLocked { return "Hard lock" }
        return session.phase == .focus ? "Focus in progress" : "Break"
    }
}

struct FocusAgendaRows: View {
    @ObservedObject var agenda: FocusAgenda
    var maxItems: Int

    var body: some View {
        if !agenda.authorized {
            Button("Allow Calendar Access") { agenda.requestAccess() }
                .buttonStyle(.link)
        } else if agenda.events.isEmpty {
            Text("Nothing on your calendar today.").font(.caption).foregroundStyle(.secondary)
        } else {
            ForEach(Array(agenda.events.prefix(maxItems))) { event in
                Button { agenda.open(event) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(Color(red: event.color.red, green: event.color.green, blue: event.color.blue))
                            .frame(width: 6, height: 6).accessibilityHidden(true)
                        Text(event.title.isEmpty ? "Untitled event" : event.title).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(event.allDay ? "All day" : event.start.formatted(.dateTime.hour().minute()))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .font(.caption)
                }
                .buttonStyle(.plain)
                .help("Open in Calendar")
            }
        }
    }
}
