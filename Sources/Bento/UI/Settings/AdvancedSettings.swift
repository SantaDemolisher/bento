// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Advanced page: a clean way to reset every permission the app holds, and a
/// full self-uninstall. Both actions are confirmation-gated and scoped entirely
/// to this app (see `SelfUninstall`).
struct AdvancedSettings: View {
    @State private var showClearConfirm = false
    @State private var showUninstallConfirm = false
    @State private var uninstallFailed = false
    @State private var uninstallFailedBody = ""
    @State private var working = false
    @State private var cleared: Bool?
    @State private var exported: Bool?
    @State private var importFailed = false
    @State private var pendingImport: [String: Any]?
    @State private var showImportConfirm = false
    @State private var showConfigFileConfirm = false

    private var backup: BackupFeatureStrings {
        FeatureStrings.backup
    }

    var body: some View {
        Form {
            Section(backup.title) {
                Caption(backup.description)
                FlowLayoutLite(spacing: 10) {
                    Button(backup.exportButton, systemImage: "square.and.arrow.up") {
                        importFailed = false
                        exported = SettingsBackup.runExportPanel()
                    }
                    Button(backup.importButton, systemImage: "square.and.arrow.down") {
                        exported = nil
                        importFailed = false
                        guard let url = SettingsBackup.runImportPanel() else { return }
                        if let settings = SettingsBackup.readSettings(at: url) {
                            pendingImport = settings
                            showImportConfirm = true
                        } else {
                            importFailed = true
                        }
                    }
                    Button(backup.configFileButton, systemImage: "doc.badge.gearshape") {
                        exported = nil
                        importFailed = false
                        showConfigFileConfirm = true
                    }
                }
                if exported == true {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(backup.exported).captionStyle(.green)
                    }
                } else if exported == false {
                    Caption(backup.exportFailed, .orange)
                }
                if importFailed {
                    Caption(backup.invalidFile, .orange)
                }
            }

            Section(L10n.s.advancedResetSection) {
                Caption(L10n.s.advancedResetDescription)
                Button(L10n.s.advancedClearButton, systemImage: "lock.slash", role: .destructive) {
                    showClearConfirm = true
                }
                .disabled(working)
                if cleared == true {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(L10n.s.advancedCleared).captionStyle(.green)
                    }
                } else if cleared == false {
                    Caption(L10n.s.advancedClearFailed, .orange)
                }
            }

            Section(L10n.s.advancedUninstallSection) {
                Caption(L10n.s.advancedUninstallDescription)
                Button(L10n.s.advancedUninstallButton, systemImage: "trash", role: .destructive) {
                    showUninstallConfirm = true
                }
                .disabled(working)
            }
        }
        .formStyle(.grouped)
        .alert(L10n.s.advancedClearConfirmTitle, isPresented: $showClearConfirm) {
            Button(L10n.s.uninstallerCancel, role: .cancel) {}
            Button(L10n.s.advancedClearButton, role: .destructive) {
                working = true
                cleared = nil
                SelfUninstall.clearPermissions { succeeded in
                    working = false
                    cleared = succeeded
                }
            }
        } message: {
            Text(L10n.s.advancedClearConfirmBody)
        }
        .alert(L10n.s.advancedUninstallConfirmTitle, isPresented: $showUninstallConfirm) {
            Button(L10n.s.uninstallerCancel, role: .cancel) {}
            Button(L10n.s.advancedUninstallButton, role: .destructive) {
                working = true
                SelfUninstall.uninstallCompletely { body in
                    working = false
                    uninstallFailedBody = body
                    // Stopping leaves the Mac exactly as it was, so the only
                    // thing left to do is say so: the button going quiet on
                    // its own reads as the app ignoring the request.
                    uninstallFailed = true
                }
            }
        } message: {
            Text(L10n.s.advancedUninstallConfirmBody)
        }
        .alert(L10n.s.advancedUninstallFailedTitle, isPresented: $uninstallFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(uninstallFailedBody)
        }
        .alert(backup.importConfirmTitle, isPresented: $showImportConfirm) {
            Button(L10n.s.uninstallerCancel, role: .cancel) { pendingImport = nil }
            Button(backup.importAction) {
                if let pendingImport {
                    SettingsBackup.applyAndRelaunch(settings: pendingImport)
                }
            }
        } message: {
            let body = SettingsBackupSupport.omitsDynamicIslandSettings(pendingImport ?? [:])
                ? backup.importMissingIslandBody : backup.importConfirmBody
            let routineNotice = pendingImport?[DefaultsKey.homeRoutines] != nil ? backup.importRoutineNotice : nil
            let configNotice = FileManager.default.fileExists(atPath: SettingsBackup.configFileURL.path)
                ? backup.importConfigFileNotice : nil
            Text([body, routineNotice, configNotice].compactMap { $0 }.joined(separator: "\n\n"))
        }
        .alert(backup.configFileConfirmTitle, isPresented: $showConfigFileConfirm) {
            Button(L10n.s.uninstallerCancel, role: .cancel) {}
            Button(backup.configFileAction) {
                exported = SettingsBackup.writeConfigFile()
            }
        } message: {
            // The path names the folder XDG_CONFIG_HOME selected, so a user
            // can tell which file a dotfiles manager will see change.
            Text(String(format: backup.configFileConfirmFormat,
                        (SettingsBackup.configFileURL.path as NSString).abbreviatingWithTildeInPath))
        }
    }
}
