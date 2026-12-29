// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct UninstallerHomebrewLastLog: View {
    @ObservedObject private var uninstaller = AppUninstaller.shared
    @ObservedObject private var homebrew = HomebrewManager.shared
    let compact: Bool

    var body: some View {
        let showingPackage = uninstaller.phase == .results && !uninstaller.homebrewCheckFailed
            ? uninstaller.selectedHomebrewPackage?.id : nil
        if let status = homebrew.uninstallerLastLog(showingPackageID: showingPackage) {
            HomebrewOperationOutputView(homebrew: homebrew, output: .lastLog(status), compact: compact)
                .id(status.startedAt)
                .padding(compact ? 8 : 12)
        }
    }
}

/// The uninstaller, embedded as a Settings page: drop an app (or pick one),
/// review the leftover files it found with their sizes, then move the selected
/// ones to the Trash and see the space recovered.
struct UninstallerView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var uninstaller = AppUninstaller.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.uninstallerCommandBarEnabled) private var commandBarEnabled = false
    @AppStorage(DefaultsKey.uninstallerWatchesTrash) private var watchesTrash = false
    @State private var dropTargeted = false
    @State private var showingAppPicker = false
    @State private var pendingHomebrewRemoval: AppUninstaller.HomebrewRemovalConfirmation?

    var body: some View {
        VStack(spacing: 0) {
            content
            UninstallerHomebrewLastLog(compact: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { uninstaller.clearRefusal() }
        .onDisappear { uninstaller.clearRefusal() }
        .uninstallerHomebrewAlert($pendingHomebrewRemoval)
    }

    @ViewBuilder
    private var content: some View {
        if uninstaller.phase == .empty {
            GeometryReader { viewport in
                ScrollView {
                    emptyState.frame(maxWidth: .infinity, minHeight: viewport.size.height)
                }
            }
        } else {
            UninstallerProgress(place: .settings, onCancel: uninstaller.reset, onRemove: {
                pendingHomebrewRemoval = uninstaller.homebrewRemovalConfirmation
                if pendingHomebrewRemoval == nil { uninstaller.removeSelected() }
            }, onAnother: uninstaller.reset)
        }
    }

    // MARK: Empty / drop

    private var commandBarToggle: some View {
        Form {
            Section {
                Toggle(l10n.s.uninstallerCommandBarToggle, isOn: $commandBarEnabled)
                Text(l10n.s.uninstallerCommandBarCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(l10n.s.uninstallerWatchTrashToggle, isOn: $watchesTrash)
                    .onChange(of: watchesTrash) { _, _ in TrashAppWatcher.shared.syncWithPreferences() }
                Text(l10n.s.uninstallerWatchTrashCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 360)
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Spacer()
            UninstallerDropZone(place: .settings, isTargeted: dropTargeted)

            if let refusal = uninstaller.refusal {
                UninstallRefusalNote(refusal: refusal).frame(width: 360)
            }

            Button(l10n.s.uninstallerChoose) { showingAppPicker = true }
                .controlSize(.large)

            Text(l10n.s.uninstallerEmptyNote)
                .font(.caption)
                .foregroundStyle(.tertiary)

            commandBarToggle

            if !permissions.fullDiskAccess {
                FullDiskAccessNote().frame(width: 360)
            }
            Spacer()
        }
        .padding(28)
        .sheet(isPresented: $showingAppPicker) {
            AppPickerView(emptyNote: l10n.s.uninstallerPickerHiddenNote) {
                showingAppPicker = false
            } onSelect: { url in
                showingAppPicker = false
                uninstaller.select(appURL: url)
            } loadApps: { UninstallerSupport.offeredApplications() }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let app = urls.first(where: { $0.pathExtension == "app" }) ?? urls.first else { return false }
            return uninstaller.select(appURL: app)
        } isTargeted: { dropTargeted = $0 }
    }
}

/// The same failed-check state in Settings, the panel and Command Bar.
struct UninstallerHomebrewFailureNote: View {
    @ObservedObject private var l10n = L10n.shared
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(l10n.s.uninstallerHomebrewCheckFailed, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Button(l10n.s.homebrewRefresh, action: onRetry)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
