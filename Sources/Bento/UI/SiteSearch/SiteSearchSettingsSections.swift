// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The launcher's site searches in Settings: which sites answer to a
/// keyword, what that keyword is, and the person's own sites.
struct SiteSearchSettingsSections: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.launcherSiteSearchEnabled) private var enabled = true
    @AppStorage(DefaultsKey.launcherSiteSearches) private var raw = ""

    private var text: SiteSearchStrings { SiteSearchStrings.language(l10n.language) }

    private var settings: LauncherSiteSearchSettings {
        get { LauncherSiteSearchSettings.decode(raw) }
        nonmutating set { raw = newValue == LauncherSiteSearchSettings() ? "" : newValue.encoded }
    }

    /// Keywords in effect, to say which ones did not take.
    private var inEffect: [String: LauncherSiteSearch] {
        Dictionary(LauncherSiteSearches.sites(settings).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        Section {
            Toggle(text.settingsEnabled, isOn: $enabled)
            Text(text.settingsNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if enabled {
                ForEach(LauncherSiteSearches.builtIn) { site in
                    builtInRow(site)
                }
                if settings != LauncherSiteSearchSettings(custom: settings.custom) {
                    Button(text.settingsRestore) {
                        settings = LauncherSiteSearchSettings(custom: settings.custom)
                    }
                    .controlSize(.small)
                }
            }
        } header: {
            Text(text.settingsTitle)
        }

        if enabled {
            Section {
                ForEach(settings.custom) { custom in
                    customRow(custom)
                }
                Button {
                    settings.custom.append(.init())
                } label: {
                    Label(text.settingsAdd, systemImage: "plus")
                }
                .disabled(settings.custom.count >= 30)
                Text(text.settingsCustomNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text(text.settingsCustomTitle)
            }
        }
    }

    // MARK: - Rows

    private func builtInRow(_ site: LauncherSiteSearch) -> some View {
        let isOn = !settings.disabled.contains(site.id)
        let effective = inEffect[site.id]
        let shortTaken = isOn && effective?.shortKeyword != keywordBinding(for: site).wrappedValue
            && !keywordBinding(for: site).wrappedValue.isEmpty
        return HStack(spacing: 10) {
            PanelIconChip(symbol: site.symbolName, tint: site.color.swiftUIColor, size: 24, filled: isOn)
            VStack(alignment: .leading, spacing: 1) {
                Text(site.name)
                    .font(.system(size: 12, weight: .medium))
                Text(shortTaken ? text.settingsTaken : keywordSummary(site, effective: effective))
                    .font(.caption)
                    .foregroundStyle(shortTaken ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            TextField(text.settingsKeyword, text: keywordBinding(for: site))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 76)
                .disabled(!isOn)
                .accessibilityLabel("\(site.name) \(text.settingsKeyword)")
            Toggle("", isOn: Binding(
                get: { isOn },
                set: { on in
                    if on { settings.disabled.remove(site.id) } else { settings.disabled.insert(site.id) }
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel(site.name)
        }
    }

    /// "yt · youtube: · youtube.com"
    private func keywordSummary(_ site: LauncherSiteSearch, effective: LauncherSiteSearch?) -> String {
        let words = (effective ?? site).keywords.filter { !$0.isEmpty }
        let long = words.dropFirst().map { "\($0):" }
        return (long + [site.host]).joined(separator: " · ")
    }

    private func keywordBinding(for site: LauncherSiteSearch) -> Binding<String> {
        Binding(
            get: { settings.keywords[site.id] ?? site.shortKeyword },
            set: { value in
                let clean = LauncherSiteSearches.cleanKeyword(value)
                if clean.isEmpty || clean == site.shortKeyword {
                    settings.keywords[site.id] = nil
                } else {
                    settings.keywords[site.id] = clean
                }
            })
    }

    private func customRow(_ custom: LauncherSiteSearchSettings.Custom) -> some View {
        let site = inEffect["custom.\(custom.id.uuidString)"]
        let complete = !custom.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !LauncherSiteSearches.cleanKeyword(custom.keyword).isEmpty
        let warning: String? = {
            guard complete else { return nil }
            if !LauncherSiteSearches.isUsableTemplate(custom.template) { return text.settingsBadAddress }
            if site == nil { return text.settingsTaken }
            return nil
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                PanelIconChip(symbol: "globe", tint: LauncherSiteSearches.customColor.swiftUIColor, size: 24,
                              filled: site != nil)
                TextField(text.settingsName, text: customBinding(custom.id, \.name))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                TextField(text.settingsKeyword, text: customBinding(custom.id, \.keyword))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 76)
                Button(FeatureStrings.commandBar(l10n.language).removeButton) {
                    settings.custom.removeAll { $0.id == custom.id }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            TextField(text.settingsAddress, text: customBinding(custom.id, \.template))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .font(.system(size: 11, design: .monospaced))
            if let warning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }

    private func customBinding(_ id: UUID,
                               _ field: WritableKeyPath<LauncherSiteSearchSettings.Custom, String>) -> Binding<String> {
        Binding(
            get: { settings.custom.first { $0.id == id }?[keyPath: field] ?? "" },
            set: { value in
                guard let index = settings.custom.firstIndex(where: { $0.id == id }) else { return }
                settings.custom[index][keyPath: field] = String(value.prefix(500))
            })
    }
}
