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
                    Button("Export settings…", systemImage: "square.and.arrow.up") {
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
                    Button("Save to settings file…", systemImage: "doc.badge.gearshape") {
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
                    Caption("This file is not a valid Bento backup.", .orange)
                }
            }

            Section("Permissions") {
                Caption(L10n.s.advancedResetDescription)
                Button(L10n.s.advancedClearButton, systemImage: "lock.slash", role: .destructive) {
                    showClearConfirm = true
                }
                .disabled(working)
                if cleared == true {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("Permissions cleared.").captionStyle(.green)
                    }
                } else if cleared == false {
                    Caption(L10n.s.advancedClearFailed, .orange)
                }
            }

            Section("Uninstall") {
                Caption(L10n.s.advancedUninstallDescription)
                Button(L10n.s.advancedUninstallButton, systemImage: "trash", role: .destructive) {
                    showUninstallConfirm = true
                }
                .disabled(working)
            }
        }
        .formStyle(.grouped)
        .alert("Clear all permissions?", isPresented: $showClearConfirm) {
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
            Text("Features that need permissions will stop working until you grant them again. Your settings are kept.")
        }
        .alert("Uninstall Bento?", isPresented: $showUninstallConfirm) {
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
        .alert("Uninstall stopped", isPresented: $uninstallFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(uninstallFailedBody)
        }
        .alert("Import these settings?", isPresented: $showImportConfirm) {
            Button(L10n.s.uninstallerCancel, role: .cancel) { pendingImport = nil }
            Button("Import and restart") {
                if let pendingImport {
                    SettingsBackup.applyAndRelaunch(settings: pendingImport)
                }
            }
        } message: {
            let body = SettingsBackupSupport.omitsDynamicIslandSettings(pendingImport ?? [:])
                ? backup.importMissingIslandBody : backup.importConfirmBody
            let routineNotice = pendingImport?[DefaultsKey.homeRoutines] != nil ? backup.importRoutineNotice : nil
            let configNotice = FileManager.default.fileExists(atPath: SettingsBackup.configFileURL.path)
                ? "On relaunch, settings in your XDG file take precedence over the imported values." : nil
            Text([body, routineNotice, configNotice].compactMap { $0 }.joined(separator: "\n\n"))
        }
        .alert("Save to the settings file?", isPresented: $showConfigFileConfirm) {
            Button(L10n.s.uninstallerCancel, role: .cancel) {}
            Button("Save") {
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
