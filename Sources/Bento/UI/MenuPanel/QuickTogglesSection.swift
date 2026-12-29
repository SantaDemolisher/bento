// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The quick toggles tab of the menu panel: one-click system actions, each an
/// action row that can be hidden and reordered in the section's edit mode.
struct QuickTogglesSection: View {
    var collapsible = true

    var body: some View {
        PanelSection(.toggles,
                     title: FeatureStrings.quickToggles.pageTitle,
                     collapsible: collapsible,
                     supportsEditing: true,
                     resetAction: QuickToggleAction.resetPanelDefaults) { editing in
            QuickTogglesList(editing: editing) {
                appDelegate()?.closePopover()
            }
            // Actions here activate other apps (the Finder restarting, System
            // Events, the Trash confirmation), which would dismiss the panel
            // mid-flow; holding it open keeps a toggle-back one click away.
            // The status icon and switching tabs still close as always.
            .onAppear { PanelInteractionState.shared.viewKeepsPopoverOpen = true }
            .onDisappear { PanelInteractionState.shared.viewKeepsPopoverOpen = false }
        }
    }
}

/// The toggles hosted inside the quick panel (⌃⌘V), replacing the grid like
/// the other utilities do.
struct PanelQuickTogglesView: View {
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            QuickTogglesList(editing: false) {
                QuickLauncherService.shared.hide()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label(FeatureStrings.quickToggles.pageTitle, systemImage: "togglepower")
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            PanelCloseButton(help: L10n.s.uninstallerCancel, action: onClose)
        }
    }
}

extension QuickToggleAction: PanelRowItem {
    static let orderKey = DefaultsKey.panelToggleOrder

    var visibleKey: String {
        switch self {
        case .darkMode: DefaultsKey.panelToggleDarkMode
        case .keyboardLight: DefaultsKey.panelToggleKeyboardLight
        case .micMute: DefaultsKey.panelToggleMicMute
        case .emptyTrash: DefaultsKey.panelToggleEmptyTrash
        case .quitAllApps: DefaultsKey.panelToggleQuitAllApps
        case .ejectDisks: DefaultsKey.panelToggleEjectDisks
        case .hiddenFiles: DefaultsKey.panelToggleHiddenFiles
        case .desktopIcons: DefaultsKey.panelToggleDesktopIcons
        case .lockScreen: DefaultsKey.panelToggleLockScreen
        case .displayOff: DefaultsKey.panelToggleDisplayOff
        case .screenSaver: DefaultsKey.panelToggleScreenSaver
        }
    }
}

/// The shared row list: the menu panel tab and the quick panel host render
/// the same actions, honoring the same order and per-item visibility.
struct QuickTogglesList: View {
    @ObservedObject private var toggles = QuickTogglesService.shared
    @ObservedObject private var micMute = MicMuteService.shared
    @ObservedObject private var brightness = BrightnessService.shared
    @Environment(\.colorScheme) private var colorScheme

    let editing: Bool
    /// Closes whatever surface hosts the list, so actions that take over the
    /// screen (lock, Trash confirmation) never fight the open panel.
    let dismissSurface: () -> Void
    @State private var dragging: QuickToggleAction?

    var body: some View {
        PanelRowList(editing: editing,
                     includes: { $0 != .keyboardLight || brightness.keyboardLightEnabled != nil },
                     dragging: $dragging) { item in
            row(item).disabled(toggles.state(for: item) == .running)
        }
        .onAppear {
            toggles.refreshPermissionStates()
            brightness.refreshKeyboardLight()
        }
    }

    @ViewBuilder
    private func row(_ item: QuickToggleAction) -> some View {
        let strings = FeatureStrings.quickToggles
        switch item {
        case .darkMode:
            actionRow(item, colorScheme == .dark ? strings.darkModeToLight : strings.darkModeToDark,
                      strings.darkModeCaption, symbol: colorScheme == .dark ? "sun.max.fill" : "moon.fill",
                      action: toggles.toggleDarkMode)
        case .keyboardLight:
            let text = FeatureStrings.brightness
            PanelToggleRow(title: text.keyboardLight, caption: text.keyboardLightCaption, systemImage: "keyboard",
                           isOn: Binding(get: { brightness.keyboardLightEnabled ?? false },
                                         set: { brightness.setKeyboardLightEnabled($0) }),
                           visibility: editing ? item.visibility : nil)
        case .micMute:
            UtilityActionButton(title: micMute.isMuted ? L10n.s.micUnmuteName : L10n.s.micMuteName,
                                caption: micMute.warning?.message ?? L10n.s.micMuteCaption,
                                systemImage: micMute.controlSymbol, visibility: editing ? item.visibility : nil,
                                needsAttention: micMute.warning != nil, shortcut: .micMute, action: micMute.toggle)
        case .emptyTrash:
            // The confirmation alert opens centered and key; the panel stays
            // put behind it.
            actionRow(item, strings.emptyTrashTitle, "Removes everything from the Trash.", symbol: "trash",
                      action: toggles.emptyTrash)
        case .quitAllApps:
            actionRow(item, strings.quitAllTitle, L10n.s.quitAppsCaption, symbol: "xmark.app", shortcut: .quitAll,
                      action: { toggles.showQuitApps() })
        case .ejectDisks:
            // Anything but the plain description is news: nothing to eject,
            // ejecting now, or a failure.
            let caption = ejectCaption(strings)
            UtilityActionButton(title: strings.ejectTitle, caption: caption, systemImage: "eject.fill",
                                visibility: editing ? item.visibility : nil,
                                captionStaysVisible: caption != strings.ejectCaption, action: toggles.ejectAllDisks)
        case .hiddenFiles:
            let shown = toggles.hiddenFilesShown
            actionRow(item, shown ? strings.hiddenFilesHide : strings.hiddenFilesShow, strings.finderRestartCaption,
                      symbol: shown ? "eye.slash" : "eye", warns: true, action: toggles.toggleHiddenFiles)
        case .desktopIcons:
            actionRow(item, toggles.desktopIconsShown ? strings.desktopIconsHide : strings.desktopIconsShow,
                      strings.finderRestartCaption, symbol: "desktopcomputer", warns: true,
                      action: toggles.toggleDesktopIcons)
        case .lockScreen:
            actionRow(item, strings.lockScreenTitle, "Asks for the password to come back.", symbol: "lock.fill",
                      action: afterDismissing(toggles.lockScreen))
        case .displayOff:
            actionRow(item, strings.displayOffTitle, "The Mac keeps running with the display off.", symbol: "display",
                      action: afterDismissing(toggles.turnDisplayOff))
        case .screenSaver:
            actionRow(item, strings.screenSaverTitle, "Starts right away, on every display.", symbol: "sparkles.tv",
                      action: afterDismissing(toggles.startScreenSaver))
        }
    }

    /// A row whose caption makes way for a short-lived failure note, or for the permission its action
    /// turned out to need. Success needs no caption, the row itself already reflects the new state.
    private func actionRow(_ item: QuickToggleAction, _ title: String, _ caption: String, symbol: String,
                           warns: Bool = false, shortcut: GlobalShortcutRole? = nil,
                           action: @escaping () -> Void) -> some View {
        let state = toggles.state(for: item)
        // Only the Trash talks to another app, the Finder. A declined
        // Automation consent never asks again by itself, so the row opens the
        // Automation pane instead.
        let need = state != .needsPermission ? nil
            : PanelNeed(name: FeatureStrings.hub.permAutomationFinder,
                        button: L10n.s.permissionOpenSettings, fix: Permissions.shared.openAutomationSettings)
        return UtilityActionButton(
            title: title,
            caption: state == .failed ? FeatureStrings.quickToggles.actionFailed : caption,
            systemImage: symbol, visibility: editing ? item.visibility : nil, need: need,
            captionStaysVisible: warns || state == .failed, shortcut: shortcut, action: action)
    }

    private func afterDismissing(_ action: @escaping () -> Void) -> () -> Void {
        {
            dismissSurface()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: action)
        }
    }

    private func ejectCaption(_ strings: QuickToggleFeatureStrings) -> String {
        switch toggles.state(for: .ejectDisks) {
        case .running: L10n.s.diskEjecting
        case .failed: L10n.s.diskEjectFailed
        case .needsPermission, .none:
            toggles.ejectableVolumeCount() > 0 ? strings.ejectCaption : L10n.s.diskNoExternal
        }
    }
}
