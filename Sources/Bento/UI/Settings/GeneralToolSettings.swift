// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// Tools that share General's destination have their own detail content, so
/// opening General does not also build the audio device and mixer controls.
struct GeneralToolSettings: View {
    let anchor: SettingsSectionAnchor

    var body: some View {
        SettingsPageScroll { tool.settingsSectionAnchor(anchor, cornerRadius: 16) }
    }

    @ViewBuilder
    private var tool: some View {
        let s = L10n.shared.s
        let connections = FeatureStrings.connectionPanels(L10n.shared.language)
        switch anchor {
        case .panelConfiguration:
            let text = FeatureStrings.generalSettings(L10n.shared.language)
            SettingsCard(title: s.menuBarSection) {
                Text(text.panelIntro).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                PanelLayoutEditor()
                Divider()
                MenuBarIconSymbolRow()
                Divider()
                SettingsRow(symbol: nil, title: text.iconMissingTitle, caption: text.iconMissingCaption) {
                    Button(s.showMenuBarIcon) { appDelegate()?.reshowStatusItem() }
                }
            }
        case .wifiPanel: SettingsCard(title: connections.wifi) { WiFiSection(settingsMode: true) }
        case .bluetoothPanel: SettingsCard(title: connections.bluetooth) { BluetoothSection(settingsMode: true) }
        case .mixer: MixerSection(settingsMode: true)
        case .soundOutputSwitcher:
            SettingsCard(title: s.soundOutputSwitcherTitle) { SoundOutputSwitcherControls() }
        case .audioPriority:
            SettingsCard(title: s.audioPrioritySection) {
                AudioPriorityDisclosure(initiallyExpanded: true, showsHeader: false)
            }
        case .musicBlocking: MusicBlockingSettings()
        default: EmptyView()
        }
    }
}

/// Draws a system symbol in the menu bar in place of the Bento glyph,
/// picked with one click from a gallery. The last cell takes any other symbol
/// by name, and shows that symbol while it is the one in use.
private struct MenuBarIconSymbolRow: View {
    @AppStorage(DefaultsKey.menuBarIconSymbol) private var savedName = ""
    @State private var typingName = false
    private let text = FeatureStrings.generalSettings(L10n.shared.language)

    /// Filtered like the radial menu's icons, so a name a future macOS
    /// drops leaves no empty cell.
    private static let symbols = Defaults.menuBarIconGallery.filter(isDrawable)

    private static func isDrawable(_ symbol: String) -> Bool {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil
    }

    var body: some View {
        let name = Defaults.sanitizedMenuBarIconSymbol(savedName)
        let otherName = name.isEmpty || Self.symbols.contains(name) ? "" : name
        VStack(alignment: .leading, spacing: 10) {
            SettingsRow(symbol: nil, title: text.menuBarIconTitle, caption: text.menuBarIconCaption) { EmptyView() }
            // Eager, so the cell the name popover hangs from is never
            // released while the page scrolls.
            FlowLayoutLite(spacing: 6) {
                cell(selected: name.isEmpty, action: { savedName = "" }) {
                    // The bundled mark even while a symbol replaces it in the menu bar.
                    MenuBarGlyph.image(symbolName: "").frame(maxWidth: 21, maxHeight: 16)
                }
                .help(text.menuBarIconReset)
                .accessibilityLabel(text.menuBarIconReset)
                ForEach(Self.symbols, id: \.self) { symbol in
                    cell(selected: name == symbol, action: { savedName = symbol }) { Image(systemName: symbol) }
                        .help(symbol)
                }
                cell(selected: !otherName.isEmpty, action: { typingName = true }) {
                    // A name from a newer macOS has nothing to draw here.
                    Image(systemName: Self.isDrawable(otherName) ? otherName : "ellipsis")
                }
                .help(otherName.isEmpty ? text.menuBarIconOther : otherName)
                .accessibilityLabel(text.menuBarIconOther)
                .popover(isPresented: $typingName, arrowEdge: .bottom) { MenuBarIconNameField() }
            }
            .underRowText()
        }
    }

    private func cell(selected: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button(action: action) {
            label()
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 30)
                .background(shape.fill(selected ? Color.accentColor.opacity(0.14) : .secondary.opacity(0.06)))
                .overlay(shape.strokeBorder(selected ? Color.accentColor.opacity(0.75) : .secondary.opacity(0.13),
                                            lineWidth: selected ? 1.2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Takes any symbol by name. The icon follows the typing: a name this Mac has
/// a symbol for is kept at once, and any other name brings back the icon the
/// field opened with, so a typo never leaves a valid half of the name behind.
private struct MenuBarIconNameField: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DefaultsKey.menuBarIconSymbol) private var savedName = ""
    @State private var draft = ""
    @State private var openingName = ""
    @FocusState private var focused: Bool
    private let text = FeatureStrings.generalSettings(L10n.shared.language)

    var body: some View {
        let name = Defaults.sanitizedMenuBarIconSymbol(draft)
        VStack(alignment: .leading, spacing: 8) {
            Text(text.menuBarIconOther).font(.headline)
            HStack(spacing: 6) {
                TextField(text.menuBarIconOther, text: $draft, prompt: Text(verbatim: "bolt.fill"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .onSubmit { dismiss() }
                // Kept in place while hidden, so the field does not change
                // width as the name is typed or cleared.
                ClearButton(label: text.menuBarIconReset) { draft = "" }
                    .opacity(draft.isEmpty ? 0 : 1)
                    .disabled(draft.isEmpty)
                    .accessibilityHidden(draft.isEmpty)
            }
            Caption(text.menuBarIconOtherCaption)
            if !name.isEmpty, BlackHoleGlyph.customMark(named: name) == nil {
                Caption(text.menuBarIconUnknown, .orange)
            }
        }
        .padding(16)
        .frame(width: 280)
        .onAppear {
            openingName = BlackHoleGlyph.chosenSymbolName
            draft = openingName
            // The popover's window is not key yet while it appears.
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: draft) { _, newValue in
            let kept = Defaults.menuBarIconSymbolToSave(typed: newValue, opening: openingName) {
                BlackHoleGlyph.customMark(named: $0) != nil
            }
            if kept != savedName { savedName = kept }
        }
    }
}

private struct MusicBlockingSettings: View {
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var musicBlocker = MusicLaunchBlocker.shared
    @State private var replacementRejected = false
    @AppStorage(DefaultsKey.musicBlockReplacementPath) private var replacementPath = ""
    private let s = L10n.shared.s

    var body: some View {
        SettingsCard(title: s.musicBlockSection) {
            SettingsSwitch(symbol: "playpause.fill", title: s.musicBlockTitle, caption: s.musicBlockCaption,
                           key: DefaultsKey.musicBlockEnabled, changed: musicBlocker.syncWithPreferences) {
                options.underRowText()
            }
        }
    }

    @ViewBuilder
    private var options: some View {
        NeededPermission(.accessibility, in: .row)
        if permissions.accessibility, !musicBlocker.isMonitoring { Caption(s.musicBlockUnavailable, .orange) }
        HStack(spacing: 8) {
            Text(s.musicBlockReplacementLabel)
            Spacer()
            Text(replacementName).foregroundStyle(.secondary)
            Button(s.musicBlockChooseApp, action: chooseReplacement)
            if !replacementPath.isEmpty {
                ClearButton(label: s.actionRemove) {
                    replacementPath = ""
                    replacementRejected = false
                }
            }
        }
        if !replacementPath.isEmpty {
            SettingsToggle(s.musicBlockPlayReplacement, DefaultsKey.musicBlockPlayReplacement)
        }
        if replacementRejected { Caption(s.musicBlockReplacementBlocked, .orange) }
    }

    private var replacementName: String {
        guard !replacementPath.isEmpty else { return s.musicBlockReplacementNone }
        return (FileManager.default.displayName(atPath: replacementPath) as NSString).deletingPathExtension
    }

    private func chooseReplacement() {
        replacementRejected = false
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Picking the blocked app itself would start a launch-and-kill loop.
        replacementRejected = Bundle(url: url)?.bundleIdentifier.map(MusicLaunchBlocker.blockedBundleIDs.contains) ?? false
        if !replacementRejected { replacementPath = url.path }
    }
}
