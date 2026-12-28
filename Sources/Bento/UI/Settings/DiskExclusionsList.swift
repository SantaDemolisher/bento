// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The list of drives excluded from "Eject all disks".
/// Sits quietly as a single row when empty, shows a count badge,
/// and lets the user quickly pick connected drives or add custom volume names.
struct DiskExclusionsList: View {
    @ObservedObject private var protection = DiskProtectionService.shared
    @State private var isExpanded: Bool
    @State private var customDraft = ""
    @State private var showingCustomField = snapshotOpen

    private let strings = FeatureStrings.diskExclusions(L10n.shared.language)

    init() {
        _isExpanded = State(initialValue: !(UserDefaults.standard.stringArray(forKey: DefaultsKey.diskEjectExcludedVolumes) ?? []).isEmpty)
    }

    var body: some View {
        CountedDisclosure(title: strings.listTitle, count: protection.excludedVolumes.count,
                          isExpanded: $isExpanded) {
            ForEach(protection.excludedVolumes, id: \.self) { name in
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    Text(name).font(.system(size: 12)).lineLimit(1)
                    Spacer()
                    RemoveButton(label: strings.removeButton) { protection.removeExcludedVolume(name) }
                }
            }
            if showingCustomField {
                HStack(spacing: 8) {
                    TextField(strings.customPlaceholder, text: $customDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addCustom)
                    Button(strings.addButton, action: addCustom)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(customDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(L10n.shared.s.uninstallerCancel) {
                        customDraft = ""
                        showingCustomField = false
                    }
                    .buttonStyle(.plain)
                    .controlSize(.small)
                }
            } else {
                addMenu.controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            }
            Caption(strings.caption).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var addMenu: some View {
        let label = Label(strings.addButton, systemImage: "plus")
        let drives = mountedCandidateDrives
        if drives.isEmpty {
            Button { showingCustomField = true } label: { label }
        } else {
            Menu {
                ForEach(drives, id: \.self) { drive in
                    Button(drive) { protection.addExcludedVolume(drive) }
                }
                Divider()
                Button(strings.otherDrive) { showingCustomField = true }
            } label: {
                label
            }
        }
    }

    private var mountedCandidateDrives: [String] {
        let keys: Set<URLResourceKey> = [
            .volumeIsInternalKey, .volumeIsRemovableKey,
            .volumeIsEjectableKey, .volumeIsLocalKey,
            .volumeIsRootFileSystemKey,
            .volumeNameKey,
            .volumeLocalizedNameKey,
            .volumeUUIDStringKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys),
            options: [.skipHiddenVolumes]) else { return [] }
        let currentExcluded = Set(protection.excludedVolumes.map { $0.lowercased() })
        var results: [String] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            let isOfferable = QuickTogglesSupport.shouldOfferEject(
                isInternal: values.volumeIsInternal ?? false,
                isRemovable: values.volumeIsRemovable ?? false,
                isEjectable: values.volumeIsEjectable ?? false,
                isLocal: values.volumeIsLocal ?? false,
                isRootFileSystem: values.volumeIsRootFileSystem ?? (url.path == "/")
            )
            guard isOfferable else { continue }
            let name = values.volumeLocalizedName ?? values.volumeName ?? url.lastPathComponent
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            // The same exclusion test the eject paths use: an entry the user
            // typed as a volume UUID or a mount path excludes the drive just as
            // much as its name, so the picker must not offer it again.
            let alreadyExcluded = QuickTogglesSupport.isExcluded(
                volumeName: trimmed,
                volumeUUID: values.volumeUUIDString,
                mountPath: url.path,
                excludedVolumes: currentExcluded)
            if !trimmed.isEmpty, !alreadyExcluded, !results.contains(trimmed) {
                results.append(trimmed)
            }
        }
        return results.sorted()
    }

    private func addCustom() {
        let trimmed = customDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        protection.addExcludedVolume(trimmed)
        customDraft = ""
        showingCustomField = false
    }
}
