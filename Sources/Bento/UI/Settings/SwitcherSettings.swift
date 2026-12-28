// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The Switcher page: the app switcher chosen from three drawn layouts, its
/// shortcuts and options as rows and chips, then its window previews.
struct SwitcherSettings: View {
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var secureInput = SecureInputMonitor.shared
    @State private var coversSecureInput = AppSwitcher.shared.coversSecureInput
    @AppStorage(DefaultsKey.switcherEnabled) private var enabled = true
    @AppStorage(DefaultsKey.switcherShortcut) private var shortcutStorage = GlobalShortcut.switcherDefault.storageValue
    @AppStorage(DefaultsKey.switcherTakeOverSystemShortcuts) private var takesOverSystemShortcuts = false
    @AppStorage(DefaultsKey.switcherIconRowMode) private var iconRowMode = false
    @AppStorage(DefaultsKey.switcherSimpleMode) private var simpleMode = false
    @AppStorage(DefaultsKey.switcherWindowlessApps) private var windowlessApps = SwitcherWindowlessApps.fallback
    @AppStorage(DefaultsKey.switcherMinimizedPlacement)
    private var minimizedPlacement = WindowSwitchMinimizedPlacement.normal
    @AppStorage(DefaultsKey.switcherScreenPlacement) private var screenPlacement = SwitcherScreenPlacement.fallback
    @AppStorage(DefaultsKey.switcherAppearanceDelay)
    private var appearanceDelay = SwitcherSupport.defaultAppearanceDelayMilliseconds
    @AppStorage(DefaultsKey.switcherMaxColumns) private var maxColumns = 0
    private let s = L10n.shared.s
    private let pages = FeatureStrings.settingsPages(L10n.shared.language)

    private var engaged: Bool { enabled && AppFeature.switcher.isAvailable }

    /// Only then does the macOS switcher on ⌘Tab need explaining: without the
    /// take-over, or without the Accessibility grant the tap needs, it answers
    /// anyway and keeps answering after secure input ends.
    private var replacesSystemShortcuts: Bool {
        engaged && takesOverSystemShortcuts && permissions.accessibility
    }

    static func explainsSecureInput(replacing: Bool, holder: SecureInputSupport.Holder, covered: Bool) -> Bool {
        replacing && holder != .off && !covered
    }

    var body: some View {
        SettingsPageScroll {
            PageHeader(s.tabSwitcher, pages.switcherDescription)
            if AppFeature.switcher.isAvailable {
                switcherCard.settingsSectionAnchor(.switcher, cornerRadius: 16)
                optionsCard.disabled(!enabled)
                WindowPreviewsCard(sizeKey: DefaultsKey.switcherPreviewSize,
                                   excludedAppsKey: DefaultsKey.switcherPreviewExcludedApps)
            }
            NeededPermission(.accessibility, when: engaged, in: .titledCard)
            NeededPermission(.screenRecording,
                             when: engaged && SwitcherSupport.capturesPreviews(simpleMode: simpleMode), in: .card)
        }
        .toggleStyle(.switch)
        .observesSecureInput(isActive: replacesSystemShortcuts)
        .onReceive(AppSwitcher.shared.$coversSecureInput) { coversSecureInput = $0 }
    }

    private func sync() { AppSwitcher.shared.syncWithPreferences() }

    // MARK: - App switcher

    private var switcherCard: some View {
        let shortcutText = FeatureStrings.switcherShortcuts(L10n.shared.language)
        return SettingsCard(title: s.switcherSection) {
            SettingsSwitch(symbol: "rectangle.on.rectangle", title: s.switcherEnable, caption: s.switcherEnableCaption,
                           key: DefaultsKey.switcherEnabled, changed: sync)
            Group {
                VStack(alignment: .leading, spacing: 8) {
                    MinorHeading(FeatureStrings.notchEditor(L10n.shared.language).layout)
                    HStack(spacing: 10) {
                        layoutChoice(.windows, pages.switcherLayoutWindows, pages.switcherLayoutWindowsCaption)
                        layoutChoice(.icons, pages.switcherLayoutIcons, s.switcherIconRowModeCaption)
                        layoutChoice(.simple, pages.switcherLayoutSimple, s.switcherSimpleModeCaption)
                    }
                }
                Divider()
                ShortcutPreferenceRow(role: .switcher, isEnabled: enabled, label: s.switcherShortcutHintApps,
                                      symbolName: "app.dashed", onChange: sync)
                ShortcutPreferenceRow(role: .switcherWindow, isEnabled: enabled, label: s.switcherShortcutHintWindows,
                                      symbolName: "macwindow.on.rectangle", onChange: sync)
                Caption(s.switcherWindowShortcutCaption)
                SettingsSwitch(symbol: "macwindow.on.rectangle", title: shortcutText.allWindows,
                               caption: shortcutText.allWindowsCaption,
                               key: DefaultsKey.switcherAllWindowsShortcutEnabled, changed: sync) {
                    ShortcutPreferenceRow(role: .switcherAllWindows, isEnabled: enabled, onChange: sync)
                }
                SettingsSwitch(symbol: "command", title: s.switcherTakeOverSystemShortcuts,
                               caption: s.switcherTakeOverSystemShortcutsCaption,
                               key: DefaultsKey.switcherTakeOverSystemShortcuts, changed: sync)
                // Secure input hides every key from the switcher's tap. When
                // its Carbon stand-ins cannot register, ⌘Tab goes back to macOS
                // until it ends, and without a word here the macOS switcher
                // looks like the replacement stopped working.
                if Self.explainsSecureInput(replacing: replacesSystemShortcuts, holder: secureInput.holder,
                                            covered: coversSecureInput) {
                    SecureInputRow(blocking: .switcher).underRowText()
                }
                Caption(String(format: s.switcherUsageHintFormat,
                               (GlobalShortcut(storageValue: shortcutStorage) ?? .switcherDefault).displayString))
            }
            .disabled(!enabled)
        }
    }

    private var optionsCard: some View {
        SettingsCard(title: s.keepAwakeOptions) {
            sliderRow("timer", s.switcherAppearanceDelay, s.switcherAppearanceDelayCaption,
                      value: $appearanceDelay.sanitized(SwitcherSupport.sanitizedAppearanceDelay(milliseconds:)),
                      in: SwitcherSupport.appearanceDelayMillisecondsRange, step: 25) { "\($0) ms" }
            // The slider's leftmost step, one below the range, stands for Auto.
            let columns = SwitcherSupport.maxColumnsRange
            sliderRow("square.grid.3x2", s.switcherMaxColumns, s.switcherMaxColumnsCaption,
                      value: Binding(get: { SwitcherSupport.sanitizedMaxColumns(maxColumns) ?? columns.lowerBound - 1 },
                                     set: { maxColumns = SwitcherSupport.sanitizedMaxColumns($0) ?? 0 }),
                      in: columns.lowerBound - 1...columns.upperBound, step: 1) {
                $0 < columns.lowerBound ? s.switcherMaxColumnsAuto : "\($0)"
            }
            SettingsSwitch(symbol: "cursorarrow.rays", title: s.switcherInstantSelection,
                           caption: s.switcherInstantSelectionCaption, key: DefaultsKey.switcherInstantSelection)
            SettingsSwitch(symbol: "cursorarrow.slash", title: s.switcherIgnoreHoverSelection,
                           caption: s.switcherIgnoreHoverSelectionCaption,
                           key: DefaultsKey.switcherIgnoreHoverSelection)
            SettingsSwitch(symbol: "magnifyingglass", title: s.switcherSearchPin, caption: s.switcherSearchPinCaption,
                           key: DefaultsKey.switcherSearchPinEnabled)
            if simpleMode || iconRowMode {
                SettingsSwitch(symbol: "keyboard", title: s.switcherShowShortcutHints,
                               caption: s.switcherShowShortcutHintsCaption, key: DefaultsKey.switcherShowShortcutHints)
            }
            SettingsSwitch(symbol: "square.stack", title: s.switcherMergeTabs, caption: s.switcherMergeTabsCaption,
                           key: DefaultsKey.switcherMergeTabs)
            SettingsSwitch(symbol: "arrow.down.right.and.arrow.up.left", title: s.switcherShowFullscreenWindows,
                           key: DefaultsKey.switcherShowFullscreenWindows, changed: sync)
            Divider()
            chipRow(symbol: "arrow.down.to.line", title: s.switcherMinimizedPlacementLabel,
                    selection: $minimizedPlacement, choices: [
                        (s.switcherMinimizedPlacementNormal, .normal), (s.switcherMinimizedPlacementEnd, .end),
                        (s.switcherMinimizedPlacementHidden, .hidden),
                    ])
                .onChange(of: minimizedPlacement) { _, _ in sync() }
            if minimizedPlacement != .normal {
                SettingsSwitch(symbol: "eye.slash", title: s.switcherTreatHiddenAppsLikeMinimized,
                               key: DefaultsKey.switcherTreatHiddenAppsLikeMinimized, changed: sync)
            }
            chipRow(symbol: "display.2", title: s.switcherScreenPlacementLabel,
                    caption: s.switcherScreenPlacementCaption, selection: $screenPlacement, choices: [
                        (s.switcherScreenPlacementPointer, .pointer), (s.switcherScreenPlacementMenuBar, .menuBar),
                        (s.switcherScreenPlacementActiveWindow, .activeWindow),
                    ])
            SettingsSwitch(symbol: "display", title: s.switcherCurrentDisplayOnly,
                           caption: s.switcherCurrentDisplayOnlyCaption, key: DefaultsKey.switcherCurrentDisplayOnly)
            SettingsSwitch(symbol: "rectangle.3.group", title: s.switcherCurrentSpaceOnly,
                           caption: s.switcherCurrentSpaceOnlyCaption, key: DefaultsKey.switcherCurrentSpaceOnly)
            Divider()
            chipRow(symbol: "app.dashed", title: s.switcherWindowlessApps, caption: s.switcherWindowlessAppsCaption,
                    selection: takesOverSystemShortcuts ? .constant(.all) : $windowlessApps, choices: [
                        (s.switcherWindowlessAppsOff, .off), (s.switcherWindowlessAppsFinder, .finder),
                        (s.switcherWindowlessAppsAll, .all),
                    ])
                .disabled(takesOverSystemShortcuts)
            // Replacing ⌘Tab keeps every running app in the switcher, as the
            // system one does, so the choices above hold on All apps. Say why
            // rather than leave them looking broken.
            if takesOverSystemShortcuts {
                Caption(String(format: s.switcherWindowlessAppsLockedFormat, s.switcherTakeOverSystemShortcuts))
                    .underRowText()
            }
            // Per-app rules can be prepared while the switcher is off, as
            // before the redesign; the card's disabled state stops here.
            SwitcherAppRulesList().environment(\.isEnabled, true)
        }
    }

    private func sliderRow(_ symbol: String, _ title: String, _ caption: String, value: Binding<Int>,
                           in range: ClosedRange<Int>, step: Double, readout: (Int) -> String) -> some View {
        let label = readout(value.wrappedValue)
        return SettingsRow(symbol: symbol, title: title, caption: caption) {
            HStack(spacing: 8) {
                Slider(value: value.double, in: Double(range.lowerBound)...Double(range.upperBound), step: step)
                    .frame(width: 140)
                    .accessibilityValue(label)
                Text(label)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }

    /// An icon, a title and one chip per choice, so the options read at a
    /// glance instead of hiding in a menu.
    private func chipRow<Value: Hashable>(symbol: String, title: String, caption: String? = nil,
                                          selection: Binding<Value>, choices: [(String, Value)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsRow(symbol: symbol, title: title, caption: caption) { EmptyView() }
            // The three screen choices outgrow the card at the default window
            // width in most languages; wrapping keeps every label whole.
            FlowLayoutLite(spacing: 8) {
                ForEach(choices, id: \.1) { label, value in
                    ChoiceButton(isSelected: selection.wrappedValue == value) {
                        selection.wrappedValue = value
                    } label: {
                        Text(label)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                    }
                }
            }
            .underRowText()
        }
    }

    // MARK: - Layouts

    /// The three ways the switcher can look; `simple` wins over `icons` when
    /// both keys are set, as the switcher itself decides.
    private enum Layout { case windows, icons, simple }

    private var layout: Layout { simpleMode ? .simple : iconRowMode ? .icons : .windows }

    /// One of the three layouts, drawn as the switcher would look.
    private func layoutChoice(_ choice: Layout, _ title: String, _ caption: String) -> some View {
        ChoiceButton(isSelected: layout == choice, look: .card) {
            simpleMode = choice == .simple
            if choice != .simple { iconRowMode = choice == .icons }
            sync()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                sketch(choice)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(title).font(.system(size: 12, weight: .semibold))
                Caption(caption).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(10)
        }
        .accessibilityLabel("\(title). \(caption)")
    }

    /// Window previews, one large icon per app under its previews, or a plain
    /// list of icons and titles.
    @ViewBuilder
    private func sketch(_ layout: Layout) -> some View {
        switch layout {
        case .windows:
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { sketchWindow(selected: $0 == 0).frame(width: 34, height: 26) }
            }
        case .icons:
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { index in
                    VStack(spacing: 4) {
                        sketchWindow(selected: index == 0).frame(width: 26, height: 18).opacity(index == 0 ? 1 : 0)
                        sketchIcon(selected: index == 0)
                    }
                }
            }
        case .simple:
            // The real one: the selected app's title in a strip, then one
            // icon per app in a row underneath.
            VStack(spacing: 7) {
                Capsule().fill(Color.white.opacity(0.9)).frame(width: 44, height: 4)
                HStack(spacing: 8) { ForEach(0..<4, id: \.self) { sketchIcon(selected: $0 == 0) } }
            }
        }
    }

    private func sketchIcon(selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(selected ? Color.accentColor : .white.opacity(0.35))
            .frame(width: 16, height: 16)
    }

    private func sketchWindow(selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        return shape
            .fill(Color.white.opacity(selected ? 0.9 : 0.4))
            .overlay(alignment: .top) {
                Color.black.opacity(0.35).frame(height: 4).padding(.horizontal, 1).padding(.top, 1)
            }
            .overlay { shape.strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5) }
    }
}

/// The window previews card on the Switcher and Dock pages: each page has its
/// own preview size and paused apps, while the minimal look is shared.
struct WindowPreviewsCard: View {
    @AppStorage private var previewSize: String
    private let excludedAppsKey: String
    private let s = L10n.shared.s
    private let exclusionText = FeatureStrings.windowPreviewExclusions(L10n.shared.language)

    init(sizeKey: String, excludedAppsKey: String) {
        _previewSize = AppStorage(wrappedValue: "normal", sizeKey)
        self.excludedAppsKey = excludedAppsKey
    }

    var body: some View {
        SettingsCard(title: exclusionText.sectionTitle) {
            VStack(alignment: .leading, spacing: 8) {
                MinorHeading(s.previewSizeLabel)
                HStack(spacing: 10) {
                    sizeChoice("small", title: s.previewSizeSmall, scale: 0.5)
                    sizeChoice("normal", title: s.previewSizeNormal, scale: 0.66)
                    sizeChoice("large", title: s.previewSizeLarge, scale: 0.83)
                    sizeChoice("xlarge", title: s.previewSizeXLarge, scale: 1)
                }
            }
            SettingsSwitch(symbol: "rectangle.dashed", title: s.minimalWindowPreviews,
                           caption: s.minimalWindowPreviewsCaption, key: DefaultsKey.minimalWindowPreviews)
            StoredAppList(exclusionText, key: excludedAppsKey, acceptsExecutables: true)
        }
    }

    /// A preview thumbnail drawn at the size it stands for.
    private func sizeChoice(_ value: String, title: String, scale: CGFloat) -> some View {
        let selected = previewSize == value
        return ChoiceButton(isSelected: selected, look: .card) {
            previewSize = value
            AppSwitcher.shared.syncWithPreferences()
        } label: {
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.35) : .secondary.opacity(0.3))
                    .overlay(alignment: .top) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(selected ? Color.accentColor : .secondary.opacity(0.6))
                            .frame(height: 4)
                            .padding(3)
                    }
                    .frame(width: 60 * scale, height: 42 * scale)
                    .frame(height: 42)
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(8)
        }
        .accessibilityLabel(title)
    }
}
