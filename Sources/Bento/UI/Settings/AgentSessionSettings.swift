// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Claude Code session tracking under the AI page: the hooks Bento adds to
/// Claude Code, only on an explicit click, and which session changes alert.
struct AgentSessionSettings: View {
    @ObservedObject private var center = AgentSessionCenter.shared
    @AppStorage(DefaultsKey.agentSessionsAnswer) private var answer = false
    @State private var muted: [String] = []
    @State private var working = false
    @State private var failure: String?
    @State private var backup: URL?

    private var text: AgentSessionStrings { FeatureStrings.agentSessions }
    private var status: AgentHookInstaller.Status { center.hookStatus }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MinorHeading(text.settingsTitle)
            Text(text.settingsNote)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            hooksRow
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").captionStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Caption(text.settingsPrivacy + " " + "Bento saves a copy of the file next to it before each change.")
            if let backup {
                Button(backup.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
                    .buttonStyle(.link)
                    .font(.caption)
            }

            if status != .notInstalled {
                // Bento: answer-agents
                Text("Questions").font(.subheadline.weight(.medium)).padding(.top, 4)
                SettingsSwitch(symbol: "text.bubble", title: text.answer, key: DefaultsKey.agentSessionsAnswer)
                Caption(text.answerNote)
                if answer, status == .outdated {
                    Label(text.answerNeedsHooks, systemImage: "arrow.triangle.2.circlepath")
                        .captionStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Alert When a Session").font(.subheadline.weight(.medium)).padding(.top, 4)
                SettingsSwitch(symbol: "hand.raised", title: text.alertPermission,
                               key: DefaultsKey.agentSessionsAlertPermission)
                SettingsSwitch(symbol: "questionmark.bubble", title: text.alertInput,
                               key: DefaultsKey.agentSessionsAlertInput)
                SettingsSwitch(symbol: "xmark.octagon", title: text.alertFailed,
                               key: DefaultsKey.agentSessionsAlertFailed)
                SettingsSwitch(symbol: "speaker.wave.2", title: text.sound, key: DefaultsKey.agentSessionsSound)
                Caption("Finished sessions alert as set in “When a task finishes” above.")
                mutedSection
            }
        }
        .toggleStyle(.switch)
        .onChange(of: answer) {
            // Off lets go of every waiting question at once.
            center.refreshHookStatus()
        }
        .onAppear {
            center.refreshHookStatus()
            backup = installer?.latestBackup
            muted = UserDefaults.standard.stringArray(forKey: DefaultsKey.agentSessionsMuted) ?? []
        }
    }

    private var installer: AgentHookInstaller? { center.paths.map { AgentHookInstaller(paths: $0, answers: answer) } }

    private var hooksRow: some View {
        HStack(spacing: 12) {
            RowIcon(look.symbol, tint: look.tint, size: 13, weight: .medium, fill: 0.14).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text.hooks)
                Caption(look.text)
            }
            Spacer(minLength: 12)
            if working { ProgressView().controlSize(.small) }
            switch status {
            case .notInstalled:
                Button(text.install) { change(install: true) }.disabled(working)
            case .outdated:
                Button(text.reinstall) { change(install: true) }.disabled(working)
                Button(text.remove) { change(install: false) }.disabled(working)
            case .installed:
                Button(text.remove) { change(install: false) }.disabled(working)
            case .unreadable:
                Button(text.install) { change(install: true) }.disabled(true)
            }
        }
    }

    private var look: (symbol: String, tint: Color, text: String) {
        switch status {
        case .installed: return ("checkmark.circle.fill", .green, text.installed)
        case .outdated: return ("arrow.triangle.2.circlepath.circle.fill", .orange, "Installed, needs an update")
        case .notInstalled: return ("terminal", .secondary, text.notInstalled)
        case .unreadable: return ("exclamationmark.triangle.fill", .orange, text.settingsInvalid)
        }
    }

    /// Writes Claude Code's settings off the main thread, then reads the
    /// result back so the row shows what the file now says.
    private func change(install: Bool) {
        guard let installer else { return }
        working = true
        failure = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var message: String?
            do {
                if install { try installer.install() } else { try installer.remove() }
            } catch AgentHookInstaller.Failure.malformed {
                message = text.settingsInvalid
            } catch {
                message = text.installFailed
            }
            let latest = installer.latestBackup
            DispatchQueue.main.async {
                working = false
                failure = message
                backup = latest
                center.refreshHookStatus()
            }
        }
    }

    @ViewBuilder private var mutedSection: some View {
        Text(text.mutedTitle).font(.subheadline.weight(.medium)).padding(.top, 4)
        if muted.isEmpty {
            Caption("None. Right-click a session on the island to mute its project.")
        } else {
            ForEach(muted, id: \.self) { entry in
                SettingsProjectRow(symbol: "bell.slash", project: entry, button: text.unmute) { unmute(entry) }
            }
            Caption("Muted projects still show on the island, without alerts or sounds.")
        }
    }

    private func unmute(_ entry: String) {
        muted.removeAll { $0 == entry }
        UserDefaults.standard.set(muted, forKey: DefaultsKey.agentSessionsMuted)
        center.refreshRows()
    }
}

/// A project the person set aside, by folder or by name. Its own name is the
/// title, so it is laid out like a settings row rather than built from one.
struct SettingsProjectRow: View {
    let symbol: String
    let project: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            RowIcon(symbol).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text((project as NSString).lastPathComponent)
                if project.hasPrefix("/") {
                    Caption((project as NSString).abbreviatingWithTildeInPath)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 12)
            Button(button, action: action)
        }
    }
}
