// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Compact uninstaller flow for the menu panel. It reuses AppUninstaller so the
/// scan and removal rules stay identical to the larger Settings page.
struct PanelUninstallerView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var uninstaller = AppUninstaller.shared
    @Environment(\.notchPresentation) private var inNotch
    @State private var dropTargeted = false
    @State private var showingAppPicker = false
    @State private var pendingHomebrewRemoval: AppUninstaller.HomebrewRemovalConfirmation?

    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
            UninstallerHomebrewLastLog(compact: true)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let app = urls.first(where: { $0.pathExtension == "app" }) ?? urls.first else { return false }
            let selected = uninstaller.select(appURL: app)
            // The empty state explains a refusal, so the list gives way to it too.
            if selected || uninstaller.refusal != nil {
                showingAppPicker = false
            }
            return selected
        } isTargeted: { dropTargeted = $0 }
        .onAppear {
            PanelInteractionState.shared.viewKeepsPopoverOpen = true
            uninstaller.clearRefusal()
        }
        .onDisappear {
            PanelInteractionState.shared.viewKeepsPopoverOpen = false
            homebrewRemoval.wrappedValue = nil
            uninstaller.clearRefusal()
        }
        .uninstallerHomebrewAlert(homebrewRemoval)
    }

    @ViewBuilder
    private var content: some View {
        if uninstaller.phase != .empty {
            UninstallerProgress(place: .panel, onCancel: uninstaller.reset, onRemove: remove,
                                onAnother: uninstaller.reset)
                .panelCard()
        } else if showingAppPicker {
            appPickerState
        } else {
            emptyState
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label(l10n.s.uninstallerName, systemImage: "trash")
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            Button {
                // Closing means cancel: a scan left running would come back
                // on the next open. A removal in progress is left alone.
                if uninstaller.phase == .scanning { uninstaller.reset() }
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(l10n.s.uninstallerCancel)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            UninstallerDropZone(place: .panel, isTargeted: dropTargeted)

            if let refusal = uninstaller.refusal {
                UninstallRefusalNote(refusal: refusal, compact: true)
            }

            Button {
                showingAppPicker = true
            } label: {
                Label(l10n.s.uninstallerChoose, systemImage: "plus.app")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Text(l10n.s.uninstallerEmptyNote)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if !permissions.fullDiskAccess {
                FullDiskAccessNote(compact: true)
            }
        }
        .panelCard()
    }

    private var appPickerState: some View {
        AppPickerView(compact: true, emptyNote: l10n.s.uninstallerPickerHiddenNote) {
            showingAppPicker = false
        } onSelect: { url in
            showingAppPicker = false
            uninstaller.select(appURL: url)
        } loadApps: { UninstallerSupport.offeredApplications() }
        .panelCard()
    }

    private var homebrewRemoval: Binding<AppUninstaller.HomebrewRemovalConfirmation?> {
        Binding {
            pendingHomebrewRemoval
        } set: {
            pendingHomebrewRemoval = $0
            PanelInteractionState.shared.isPresentingPopoverModal = $0 != nil
        }
    }

    private func remove() {
        guard let confirmation = uninstaller.homebrewRemovalConfirmation else { return uninstaller.removeSelected() }
        // The alert would hang from the island as a sheet; there it asks on its own.
        guard inNotch else { return homebrewRemoval.wrappedValue = confirmation }
        DispatchQueue.main.async {
            guard NSAlert.confirmAboveIsland(l10n.s.homebrewConfirmUninstallTitle,
                                             message: String(format: l10n.s.homebrewConfirmUninstallBodyFormat,
                                                             confirmation.package.displayName),
                                             action: l10n.s.homebrewUninstall, destructive: true,
                                             cancel: l10n.s.uninstallerCancel) else { return }
            uninstaller.removeSelectedWithHomebrew(confirmation: confirmation)
        }
    }
}
