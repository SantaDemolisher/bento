// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

enum ControlPanelItem: String, PanelRowItem {
    case mouseScroll, smoothScroll, linearScroll, focusFollowsMouse, mouseAcceleration, mouseNavigation, switcher,
         cutPaste, autoQuit, shelf, windowMaximize, dockPreview, keyDebounce, dockClick, dockClickHide, dockClickCycle,
         middleClick, textSnippets, radialMenu, mouseButtonShortcuts, superKey, mouseClickDebounce, notch, spacesOrder

    static let orderKey = DefaultsKey.panelControlOrder
    var feature: AppFeature { saved.feature }
    var visibleKey: String { saved.visibleKey }
    var category: ControlCategory { saved.category }

    private var saved: (category: ControlCategory, feature: AppFeature, visibleKey: String) {
        switch self {
        case .switcher: (.windows, .switcher, DefaultsKey.panelControlSwitcher)
        case .dockPreview: (.windows, .dockPreview, DefaultsKey.panelControlDockPreview)
        case .dockClick: (.windows, .dockClick, DefaultsKey.panelControlDockClick)
        case .dockClickHide: (.windows, .dockClick, DefaultsKey.panelControlDockClickHide)
        case .dockClickCycle: (.windows, .dockClick, DefaultsKey.panelControlDockClickCycle)
        case .windowMaximize: (.windows, .windowMaximizer, DefaultsKey.panelControlWindowMaximize)
        case .autoQuit: (.windows, .autoQuit, DefaultsKey.panelControlAutoQuit)
        case .notch: (.windows, .notch, DefaultsKey.panelControlNotch)
        case .spacesOrder: (.windows, .spacesOrder, DefaultsKey.panelControlSpacesOrder)
        case .mouseScroll: (.inputDevices, .scrollInverter, DefaultsKey.panelControlMouseScroll)
        case .smoothScroll: (.inputDevices, .smoothScroll, DefaultsKey.panelControlSmoothScroll)
        case .linearScroll: (.inputDevices, .linearScroll, DefaultsKey.panelControlLinearScroll)
        case .focusFollowsMouse: (.inputDevices, .focusFollowsMouse, DefaultsKey.panelControlFocusFollowsMouse)
        case .mouseAcceleration: (.inputDevices, .mouseAcceleration, DefaultsKey.panelControlMouseAcceleration)
        case .mouseNavigation: (.inputDevices, .mouseNavigation, DefaultsKey.panelControlMouseNavigation)
        case .mouseButtonShortcuts:
            (.inputDevices, .mouseButtonShortcuts, DefaultsKey.panelControlMouseButtonShortcuts)
        case .middleClick: (.inputDevices, .middleClick, DefaultsKey.panelControlMiddleClick)
        case .keyDebounce: (.inputDevices, .keyboardDebounce, DefaultsKey.panelControlKeyDebounce)
        case .textSnippets: (.inputDevices, .textSnippets, DefaultsKey.panelControlTextSnippets)
        case .radialMenu: (.inputDevices, .radialMenu, DefaultsKey.panelControlRadialMenu)
        case .superKey: (.inputDevices, .superKey, DefaultsKey.panelControlSuperKey)
        case .mouseClickDebounce: (.inputDevices, .mouseClickDebounce, DefaultsKey.panelControlMouseClickDebounce)
        case .cutPaste: (.files, .finderCutPaste, DefaultsKey.panelControlCutPaste)
        case .shelf: (.files, .shelf, DefaultsKey.panelControlShelf)
        }
    }

    /// What the row's switch turns on. Inverting covers both scroll directions.
    private var switchKeys: [String] {
        switch self {
        case .mouseScroll: feature.enabledKeys
        case .dockClickHide: [DefaultsKey.dockClickHide]
        case .dockClickCycle: [DefaultsKey.dockClickCycleWindows]
        default: [feature.enabledKeys[0]]
        }
    }

    var isOn: Binding<Bool> {
        Binding { switchKeys.contains(where: UserDefaults.standard.bool) }
            set: { on in switchKeys.forEach { UserDefaults.standard.set(on, forKey: $0) } }
    }

    /// Whether the row's feature runs. Button shortcuts and the Spaces gesture drive the same tap and need
    /// the same grant (issue #1012), so everything on that row reads both switches together. Widening one
    /// and not the rest is what leaves the row asking for a permission its own button cannot grant.
    var isEngaged: Bool {
        self == .mouseButtonShortcuts ? feature.enabledKeys.contains(where: UserDefaults.standard.bool)
            : isOn.wrappedValue
    }
}

/// Groups the quick controls so the section stays short: categories start
/// collapsed and remember whether the user opened them.
enum ControlCategory: String, CaseIterable, Identifiable {
    case windows, inputDevices, files

    var id: String { rawValue }

    var expandedKey: String {
        switch self {
        case .windows: DefaultsKey.panelControlWindowsExpanded
        case .inputDevices: DefaultsKey.panelControlInputExpanded
        case .files: DefaultsKey.panelControlFilesExpanded
        }
    }

    func title(_ s: Strings) -> String {
        switch self {
        case .windows: s.panelCategoryWindows
        case .inputDevices: s.panelCategoryInput
        case .files: s.panelCategoryFiles
        }
    }
}

struct QuickControlsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var dockPreview = DockPreviewService.shared
    @ObservedObject private var middleClick = MiddleClickService.shared
    @ObservedObject private var shelf = ShelfService.shared
    @AppStorage(DefaultsKey.switcherShortcut) private var switcherShortcut = GlobalShortcut.switcherDefault.storageValue
    @AppStorage(DefaultsKey.switcherIconRowMode) private var switcherIconRowMode = false
    @AppStorage(DefaultsKey.switcherSimpleMode) private var switcherSimpleMode = false
    @AppStorage(DefaultsKey.keyboardDebounceWindowMs) private var keyDebounceWindow
        = Defaults.defaultKeyboardDebounceWindowMs
    @AppStorage(DefaultsKey.superKeyModifiers) private var superKeyModifiers
        = SuperKeySupport.defaultModifierStorageValue
    @AppStorage(DefaultsKey.superKeySource) private var superKeySource = SuperKeySource.capsLock.rawValue
    @StateObject private var saved = SettingsWatch(ControlPanelItem.settingKeys
        + ControlPanelItem.allCases.flatMap(\.feature.enabledKeys))
    @State private var dragging: ControlPanelItem?
    var collapsible = true

    var body: some View {
        PanelSection(.controls, title: l10n.s.quickControlsSection, collapsible: collapsible,
                     supportsEditing: true, resetAction: resetPanelDefaults) { editing in
            VStack(alignment: .leading, spacing: 10) {
                ForEach(ControlCategory.allCases) { category in
                    let items = ControlPanelItem.rows(editing: editing).filter { $0.category == category }
                    if !items.isEmpty {
                        ControlCategoryView(category: category, items: items, editing: editing, dragging: $dragging) {
                            row($0, editing: editing)
                        }
                    }
                }
            }
            .onAppear {
                MiddleClickService.shared.refreshDragGestureConflict()
            }
        }
    }

    private func resetPanelDefaults() {
        ControlPanelItem.resetPanelDefaults()
        ControlCategory.allCases.forEach { UserDefaults.standard.set(false, forKey: $0.expandedKey) }
    }

    /// What a row says besides its feature's name and symbol, and what the feature needs once it's on.
    private struct Control {
        var title: String?
        let caption: String
        var symbol: String?
        var need: PanelNeed? = .accessibility
        /// Something is wrong that the caption explains.
        var needsAttention = false
        /// The button under the row, and what it does when that isn't opening the feature's settings.
        var link: String?
        var followLink: (() -> Void)?
    }

    private func row(_ item: ControlPanelItem, editing: Bool) -> some View {
        let isEngaged = item.isEngaged, control = control(item, isEngaged: isEngaged), isOn = item.isOn
        return VStack(alignment: .leading, spacing: 0) {
            PanelToggleRow(title: control.title ?? item.feature.name, caption: control.caption,
                           systemImage: control.symbol ?? item.feature.symbolName, isOn: isOn,
                           visibility: editing ? item.visibility : nil, need: isEngaged ? control.need : nil,
                           needsAttention: control.needsAttention,
                           link: control.link.map {
                               PanelRowLink(title: $0, action: control.followLink ?? { openSettings(item.feature) })
                           })
                .onChange(of: isOn.wrappedValue) { _, on in
                    // The Dock icon minimizes an app's windows or hides the app.
                    if on, item == .dockClick { ControlPanelItem.dockClickHide.isOn.wrappedValue = false }
                    if on, item == .dockClickHide { ControlPanelItem.dockClick.isOn.wrappedValue = false }
                    FeatureRuntime.shared.sync([item.feature])
                    if on { control.need?.fix() }
                }
            if isEngaged && !editing {
                if item == .switcher { switcherIconRowOption }
                if item == .keyDebounce { keyDebounceWindowControl }
            }
        }
    }

    private func openSettings(_ feature: AppFeature) {
        SettingsRouter.shared.request(feature.settingsDestination)
        appDelegate()?.openSettingsWindow()
    }

    private func control(_ item: ControlPanelItem, isEngaged: Bool) -> Control {
        let s = l10n.s, language = l10n.language
        switch item {
        case .mouseScroll: return Control(caption: s.invertMouseScrollCaption, symbol: "computermouse")
        case .smoothScroll: return Control(caption: s.smoothScrollCaption)
        case .linearScroll: return Control(caption: s.linearScrollCaption)
        case .focusFollowsMouse: return Control(caption: s.focusFollowsMouseCaption)
        case .mouseNavigation: return Control(title: s.mouseNavigationEnable, caption: s.mouseNavigationCaption)
        case .mouseAcceleration: return Control(caption: s.mouseAccelerationCaption, need: nil)
        case .mouseClickDebounce: return Control(caption: FeatureStrings.mouseClickDebounce(language).caption)
        case .cutPaste: return Control(caption: s.cutPasteEnableCaption)
        case .autoQuit: return Control(caption: s.autoQuitEnableCaption)
        case .windowMaximize: return Control(caption: s.windowMaximizeCaption)
        case .spacesOrder: return Control(caption: s.spacesOrderCaption, need: nil)
        case .dockClick: return Control(title: s.dockClickMinimize, caption: s.dockClickMinimizeCaption)
        case .dockClickHide:
            return Control(title: s.dockClickHide, caption: s.dockClickHideCaption, symbol: "eye.slash")
        case .dockClickCycle:
            return Control(title: s.dockClickCycleWindows, caption: s.dockClickCycleWindowsCaption,
                           symbol: "dock.rectangle")
        case .notch:
            return Control(caption: FeatureStrings.notch(language).description, need: nil, link: s.menuSettings)
        case .shelf:
            return Control(caption: s.shelfEnableCaption, need: nil,
                           link: isEngaged && shelf.itemCount > 0 ? "\(s.shelfMenuItem) (\(shelf.itemCount))" : nil) {
                appDelegate()?.closePopover()
                ShelfService.shared.expandDocked()
            }
        case .switcher:
            // The simple layout never captures the screen, so the panel must not
            // nag for Screen Recording while it is active (the Settings page
            // already follows the same rule).
            return Control(caption: s.switcherEnableCaption, need: .accessibility
                ?? (switcherSimpleMode ? nil : .screenRecording(opensSettings: true)))
        case .dockPreview:
            return Control(caption: isEngaged && dockPreview.blockedReason == .dockUnavailable
                               ? s.dockPreviewDockUnavailable : s.dockPreviewEnableCaption,
                           need: .accessibility ?? .screenRecording(opensSettings: true),
                           needsAttention: isEngaged && dockPreview.blockedReason != nil)
        case .keyDebounce:
            let window = Defaults.sanitizedKeyboardDebounceWindow(keyDebounceWindow)
            return Control(caption: isEngaged ? "\(s.keyDebounceGlobalWindow): \(window) ms" : s.keyDebounceCaption)
        case .middleClick:
            let problem = isEngaged ? middleClick.problem(s) : nil
            return Control(title: s.middleClickEnable, caption: problem ?? s.middleClickEnableCaption,
                           symbol: "cursorarrow.click.2", needsAttention: isEngaged && middleClick.touchDeviceMissing)
        case .textSnippets:
            let text = FeatureStrings.snippets(language)
            return Control(caption: text.enableCaption, link: isEngaged ? text.manageButton : nil)
        case .mouseButtonShortcuts:
            // Bento: settingslinks — the button shortcuts card, not the page top.
            let text = FeatureStrings.mouseButtons(language)
            return Control(caption: text.panelCaption, link: isEngaged ? text.manageButton : nil)
        case .radialMenu:
            // Only wheels that press keys for the user (shortcut or media
            // slices) or watch a side button involve Accessibility.
            let text = FeatureStrings.radialMenu(language)
            let needsAccessibility = RadialMenuSupport.needsAccessibility(
                RadialMenuSupport.decodeProfiles(UserDefaults.standard.data(forKey: DefaultsKey.radialMenuProfiles)))
            return Control(caption: text.panelCaption, need: needsAccessibility ? .accessibility : nil,
                           link: isEngaged ? text.manageButton : nil)
        case .superKey:
            let text = FeatureStrings.superKey(language)
            let key = text.sourceLabel(SuperKeySource.sanitized(superKeySource))
            let keyCaps = SuperKeySupport.modifiers(from: superKeyModifiers).keyCaps.joined()
            // Issue #2896: while the key is on with Accessibility, the
            // Settings link names the mapping. Only the key and its key caps,
            // because the sentence gets cut in a mini button at the panel
            // width in several languages (in Italian the cut hides the key
            // caps). Without Accessibility nothing is mapped yet, so the link
            // keeps Set up… beside the warning, and a switched-off row shows
            // no link, like Text Snippets, Radial Menu and Mouse buttons.
            return Control(caption: String(format: text.panelCaptionFormat, key, keyCaps),
                           link: !isEngaged ? nil : permissions.accessibility ? "\(key) \(keyCaps)" : text.manageButton)
        }
    }

    private var keyDebounceWindowControl: some View {
        Stepper(value: Binding {
            Defaults.sanitizedKeyboardDebounceWindow(keyDebounceWindow)
        } set: {
            keyDebounceWindow = Defaults.sanitizedKeyboardDebounceWindow($0)
            KeyboardDebounceService.shared.syncWithPreferences()
        }, in: Defaults.allowedKeyboardDebounceWindowRange, step: Defaults.keyboardDebounceWindowStep) {
            HStack(spacing: 6) {
                Text(l10n.s.keyDebounceGlobalWindow)
                Spacer(minLength: 0)
                Text("\(Defaults.sanitizedKeyboardDebounceWindow(keyDebounceWindow)) ms")
                    .monospacedDigit()
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .controlSize(.small)
        .panelSubRowInsets()
    }

    private var switcherIconRowOption: some View {
        HStack(spacing: 8) {
            let shortcut = GlobalShortcut(storageValue: switcherShortcut) ?? .switcherDefault
            let title = String(format: l10n.s.switcherIconRowMode, shortcut.displayString)
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle(title, isOn: $switcherIconRowMode)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(switcherSimpleMode)
                .accessibilityHint(l10n.s.switcherIconRowModeCaption)
                .onChange(of: switcherIconRowMode) { _, _ in
                    AppSwitcher.shared.syncWithPreferences()
                }
        }
        .help(l10n.s.switcherIconRowModeCaption)
        .panelSubRowInsets()
    }
}

private struct ControlCategoryView<Row: View>: View {
    let category: ControlCategory
    let items: [ControlPanelItem]
    let editing: Bool
    @Binding var dragging: ControlPanelItem?
    let row: (ControlPanelItem) -> Row
    @AppStorage private var isExpanded: Bool

    init(category: ControlCategory, items: [ControlPanelItem], editing: Bool, dragging: Binding<ControlPanelItem?>,
         @ViewBuilder row: @escaping (ControlPanelItem) -> Row) {
        self.category = category
        self.items = items
        self.editing = editing
        _dragging = dragging
        self.row = row
        _isExpanded = AppStorage(wrappedValue: false, category.expandedKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                header
            }
            .buttonStyle(.plain)
            .disabled(editing)
            if editing || isExpanded {
                PanelRowList(editing: editing, includes: { $0.category == category }, dragging: $dragging, row: row)
            }
        }
    }

    private var header: some View {
        let enabledCount = items.filter(\.isEngaged).count
        return HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(editing || isExpanded ? 90 : 0))
            Text(category.title(L10n.shared.s).uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .tracking(0.5)
            Spacer(minLength: 0)
            Text("\(enabledCount)/\(items.count)")
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundStyle(enabledCount > 0 ? Color.accentColor : Color.secondary)
                .monospacedDigit()
        }
        .contentShape(Rectangle())
    }
}
