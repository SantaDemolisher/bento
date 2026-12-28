// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Claude Code session tracking under the AI page: the hooks Bento adds to
/// Claude Code, only on an explicit click, and which session changes alert.
struct AgentSessionSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var center = AgentSessionCenter.shared
    @AppStorage(DefaultsKey.agentSessionsAlertPermission) private var alertPermission = true
    @AppStorage(DefaultsKey.agentSessionsAlertInput) private var alertInput = true
    @AppStorage(DefaultsKey.agentSessionsAlertFailed) private var alertFailed = true
    @AppStorage(DefaultsKey.agentSessionsSound) private var sound = false
    @AppStorage(DefaultsKey.agentSessionsAnswer) private var answer = false
    @State private var muted: [String] = []
    @State private var working = false
    @State private var failure: String?
    @State private var backup: URL?
    /// Set only by snapshots, which show a state without touching any file.
    var previewStatus: AgentHookInstaller.Status?
    var previewMuted: [String]?

    private var text: AgentSessionStrings { AgentSessionStrings.language(l10n.language) }
    private var status: AgentHookInstaller.Status { previewStatus ?? center.hookStatus }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text.settingsTitle).font(.subheadline.weight(.medium))
            Text(text.settingsNote)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            hooksRow
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(text.settingsPrivacy + " " + text.backupNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let backup {
                Button(backup.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
                    .buttonStyle(.link)
                    .font(.caption)
            }

            if status != .notInstalled {
                // Bento: answer-agents
                Text(text.answerTitle).font(.subheadline.weight(.medium)).padding(.top, 4)
                switchRow("text.bubble", text.answer, isOn: $answer)
                Text(text.answerNote).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if answer, status == .outdated {
                    Label(text.answerNeedsHooks, systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(text.alertsTitle).font(.subheadline.weight(.medium)).padding(.top, 4)
                switchRow("hand.raised", text.alertPermission, isOn: $alertPermission)
                switchRow("questionmark.bubble", text.alertInput, isOn: $alertInput)
                switchRow("xmark.octagon", text.alertFailed, isOn: $alertFailed)
                switchRow("speaker.wave.2", text.sound, isOn: $sound)
                Text(text.alertFinished).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                mutedSection
            }
        }
        .toggleStyle(.switch)
        .onChange(of: answer) {
            // Off lets go of every waiting question at once.
            if previewStatus == nil { center.refreshHookStatus() }
        }
        .onAppear {
            guard previewStatus == nil else { return }
            center.refreshHookStatus()
            backup = installer?.latestBackup
            muted = UserDefaults.standard.stringArray(forKey: DefaultsKey.agentSessionsMuted) ?? []
        }
    }

    private var installer: AgentHookInstaller? { center.paths.map { AgentHookInstaller(paths: $0, answers: answer) } }

    private var hooksRow: some View {
        HStack(spacing: 12) {
            Image(systemName: statusSymbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(statusTint)
                .frame(width: 26, height: 26)
                .background(statusTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text.hooks)
                Text(statusText).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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

    private var statusSymbol: String {
        switch status {
        case .installed: return "checkmark.circle.fill"
        case .outdated: return "arrow.triangle.2.circlepath.circle.fill"
        case .notInstalled: return "terminal"
        case .unreadable: return "exclamationmark.triangle.fill"
        }
    }

    private var statusTint: Color {
        switch status {
        case .installed: return .green
        case .outdated, .unreadable: return .orange
        case .notInstalled: return .secondary
        }
    }

    private var statusText: String {
        switch status {
        case .installed: return text.installed
        case .outdated: return text.needsUpdate
        case .notInstalled: return text.notInstalled
        case .unreadable: return text.settingsInvalid
        }
    }

    /// Writes Claude Code's settings off the main thread, then reads the
    /// result back so the row shows what the file now says.
    private func change(install: Bool) {
        guard previewStatus == nil, let installer else { return }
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
        let muted = previewMuted ?? self.muted
        Text(text.mutedTitle).font(.subheadline.weight(.medium)).padding(.top, 4)
        if muted.isEmpty {
            Text(text.mutedNone).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ForEach(muted, id: \.self) { entry in mutedRow(entry) }
            Text(text.mutedHint).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A project's own name is the row's title, so it is laid out like a
    /// settings row rather than built from one.
    private func mutedRow(_ entry: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "bell.slash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26, height: 26)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text((entry as NSString).lastPathComponent)
                if entry.hasPrefix("/") {
                    Text((entry as NSString).abbreviatingWithTildeInPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 12)
            Button(text.unmute) { unmute(entry) }
        }
    }

    private func unmute(_ entry: String) {
        guard previewMuted == nil else { return }
        muted.removeAll { $0 == entry }
        UserDefaults.standard.set(muted, forKey: DefaultsKey.agentSessionsMuted)
        center.refreshRows()
    }

    private func switchRow(_ symbol: String, _ title: String, isOn: Binding<Bool>) -> some View {
        SettingsRow(symbol: symbol, title: title) {
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }
}
