// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The Dock page: Dock Preview, Dock clicks and the window previews Dock
/// Preview shares with the switcher.
struct DockSettings: View {
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var dockPreview = DockPreviewService.shared
    @AppStorage(DefaultsKey.dockPreviewEnabled) private var previewEnabled = false
    @AppStorage(DefaultsKey.dockPreviewBackgroundOpacity) private var backgroundOpacity = 1.0
    @AppStorage(DefaultsKey.liquidGlassEnabled) private var liquidGlassEnabled = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(DefaultsKey.dockPreviewOpenDelay) private var openDelay = DockPreviewSupport.defaultOpenDelayMilliseconds
    @AppStorage(DefaultsKey.dockPreviewKeepDockVisible) private var keepDockVisible = false
    @State private var showsMoreOptions = snapshotOpen
    // Observed so an accessibility need appears as soon as either is on.
    @AppStorage(DefaultsKey.dockClickMinimize) private var clickMinimize = false
    @AppStorage(DefaultsKey.dockClickHide) private var clickHide = false
    @AppStorage(DefaultsKey.dockClickCycleWindows) private var clickCycleWindows = false
    @AppStorage(DefaultsKey.spacesOrderEnabled) private var spacesOrderEnabled = false
    private let s = L10n.shared.s

    var body: some View {
        let pages = FeatureStrings.settingsPages(L10n.shared.language)
        SettingsPageScroll {
            PageHeader(pages.dockTitle, pages.dockDescription)
            if AppFeature.dockPreview.isAvailable {
                previewCard.settingsSectionAnchor(.dock, cornerRadius: 16)
            }
            // Clicking a Dock icon is its own installable feature in the
            // hub, so it gets its own card here.
            if AppFeature.dockClick.isAvailable {
                clickCard.settingsSectionAnchor(.dockClick, cornerRadius: 16)
            }
            if AppFeature.spacesOrder.isAvailable {
                SettingsCard {
                    SettingsSwitch(symbol: AppFeature.spacesOrder.symbolName, title: s.spacesOrderName,
                                   caption: s.spacesOrderCaption, key: DefaultsKey.spacesOrderEnabled,
                                   changed: SpacesOrderHold.shared.syncWithPreferences)
                }
                .settingsSectionAnchor(.spacesOrder, cornerRadius: 16)
            }
            if AppFeature.dockPreview.isAvailable {
                WindowPreviewsCard(sizeKey: DefaultsKey.previewSize,
                                   excludedAppsKey: DefaultsKey.windowPreviewExcludedApps)
            }
            // Dock Preview and every Dock click action work through
            // Accessibility; the catalog knows which of them are on right now.
            NeededPermission(.accessibility, when: FeatureVisibilitySupport.isPermissionNeeded(
                on: .dock, activeFeatures: AppFeature.activeFeatures(using: .accessibility)), in: .titledCard)
            NeededPermission(.screenRecording, when: previewEnabled && AppFeature.dockPreview.isAvailable, in: .card)
        }
        .toggleStyle(.switch)
    }

    private var previewCard: some View {
        SettingsCard(title: s.dockPreviewName) {
            SettingsSwitch(symbol: "dock.rectangle", title: s.dockPreviewEnable, caption: previewCaption,
                           key: DefaultsKey.dockPreviewEnabled, changed: dockPreview.syncWithPreferences)
            if previewEnabled {
                SettingsSwitch(symbol: "rectangle.3.group", title: s.switcherCurrentSpaceOnly,
                               caption: s.dockPreviewCurrentSpaceOnlyCaption,
                               key: DefaultsKey.dockPreviewCurrentSpaceOnly, changed: dockPreview.syncWithPreferences)
                SettingsRow(symbol: "timer", title: s.dockPreviewOpenDelay, caption: s.dockPreviewOpenDelayCaption) {
                    let delay = $openDelay.sanitized(DockPreviewSupport.sanitizedOpenDelay(milliseconds:))
                    let range = DockPreviewSupport.openDelayMillisecondsRange
                    HStack(spacing: 6) {
                        // Bounded here as well as in the binding: the field
                        // rejects an out-of-range number as it is typed rather
                        // than silently snapping it afterwards.
                        NumberField(delay, in: range, width: 64)
                        Stepper("", value: delay, in: range, step: 50).labelsHidden()
                        Text(verbatim: "ms").foregroundStyle(.secondary)
                    }
                }
                backgroundRow
                SettingsSwitch(symbol: "xmark.circle", title: s.dockPreviewQuitAppOnClose,
                               caption: s.dockPreviewQuitAppOnCloseCaption, key: DefaultsKey.dockPreviewQuitAppOnClose)
                DisclosureGroup(isExpanded: $showsMoreOptions) {
                    SettingsRow(symbol: "dock.rectangle", title: s.dockPreviewKeepDockVisible,
                                caption: s.dockPreviewKeepDockVisibleCaption) {
                        Toggle(s.dockPreviewKeepDockVisible, isOn: $keepDockVisible)
                            .labelsHidden()
                            .disabled(!DockAutohideHold.isSupported && !keepDockVisible)
                            .onChange(of: keepDockVisible) { _, _ in dockPreview.syncWithPreferences() }
                    }
                    .padding(.top, 6)
                    SettingsSwitch(symbol: "clock.arrow.circlepath", title: s.dockPreviewOrderByCreation,
                                   caption: s.dockPreviewOrderByCreationCaption,
                                   key: DefaultsKey.dockPreviewOrderByCreation)
                } label: {
                    Text(FeatureStrings.recorder(L10n.shared.language).moreOptions)
                        .font(.subheadline.weight(.medium))
                }
            }
        }
    }

    /// The slider only fades the classic material. Liquid Glass takes its
    /// transparency from System Settings, so the slider has nothing to change.
    private var backgroundRow: some View {
        let isGlass = HUDBackdrop.drawsLiquidGlass(enabled: liquidGlassEnabled, reduceTransparency: reduceTransparency)
        let opacity = $backgroundOpacity.sanitized(DockPreviewSupport.sanitizedBackgroundOpacity)
        return SettingsRow(symbol: "circle.lefthalf.filled", title: s.dockPreviewBackgroundOpacity,
                           caption: isGlass ? s.dockPreviewBackgroundOpacityGlassCaption
                               : s.dockPreviewBackgroundOpacityCaption) {
            HStack(spacing: 8) {
                Slider(value: opacity, in: DockPreviewSupport.backgroundOpacityRange, step: 0.05).frame(width: 140)
                Text("\(Int((opacity.wrappedValue * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
            .disabled(isGlass)
        }
    }

    private var clickCard: some View {
        let sync = DockClickService.shared.syncWithPreferences
        return SettingsCard(title: FeatureStrings.hub(L10n.shared.language).titleDockClick) {
            SettingsSwitch(symbol: "dock.arrow.down.rectangle", title: s.dockClickMinimize,
                           caption: s.dockClickMinimizeCaption, key: DefaultsKey.dockClickMinimize) {
                if clickMinimize { clickHide = false }
                sync()
            }
            SettingsSwitch(symbol: "eye.slash", title: s.dockClickHide, caption: s.dockClickHideCaption,
                           key: DefaultsKey.dockClickHide) {
                if clickHide { clickMinimize = false }
                sync()
            }
            SettingsSwitch(symbol: "arrow.triangle.2.circlepath", title: s.dockClickCycleWindows,
                           caption: s.dockClickCycleWindowsCaption, key: DefaultsKey.dockClickCycleWindows, changed: sync)
        }
    }

    private var previewCaption: String {
        guard previewEnabled else { return s.dockPreviewEnableCaption }
        if !permissions.accessibility { return "\(s.permissionRequired): \(s.permissionAccessibility)" }
        if !permissions.screenRecording { return "\(s.permissionRequired): \(s.permissionScreenRecording)" }
        return dockPreview.blockedReason == .dockUnavailable ? s.dockPreviewDockUnavailable : s.dockPreviewEnableCaption
    }
}
