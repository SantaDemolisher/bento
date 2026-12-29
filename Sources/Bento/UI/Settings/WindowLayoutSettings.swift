// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct WindowLayoutSettings: View {
    @ObservedObject private var ignored = WindowLayoutIgnoredApps.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var service = WindowLayoutService.shared
    @ObservedObject private var maximizer = WindowMaximizer.shared
    @ObservedObject private var pointerDisplay = PointerDisplayService.shared
    @AppStorage(DefaultsKey.windowMaximizeEnabled) private var maximizeEnabled = false
    @AppStorage(DefaultsKey.pointerDisplayEnabled) private var pointerDisplayEnabled = false
    @AppStorage(DefaultsKey.windowLayoutShortcutsEnabled) private var shortcutsEnabled = true
    @AppStorage(DefaultsKey.windowDirectionalEnabled) private var directionalEnabled = false
    @AppStorage(DefaultsKey.windowDirectionalShortcut)
    private var directionalShortcut = GlobalShortcut.windowDirectionalDefault.storageValue
    @AppStorage(DefaultsKey.windowEdgeSnapEnabled) private var edgeSnapEnabled = false
    @AppStorage(DefaultsKey.windowEdgeSnapDisabledZones) private var edgeSnapDisabledZones = ""
    @AppStorage(DefaultsKey.windowEdgeSnapZoneActions) private var edgeSnapZoneActions = ""
    @AppStorage(DefaultsKey.windowGestureEnabled) private var gestureEnabled = false
    @AppStorage(DefaultsKey.windowGestureModifiers)
    private var gestureModifiers = WindowGestureSupport.defaultModifierStorageValue
    @AppStorage(DefaultsKey.windowLayoutWindowGap) private var windowGap = 0
    @AppStorage(DefaultsKey.windowLayoutScreenGap) private var screenGap = 0
    @AppStorage(DefaultsKey.windowLayoutMarginPercent) private var marginPercent = WindowLayoutMargin.defaultPercent
    @State private var directionalError: String?
    @State private var systemTilingEnabled = WindowEdgeSnapSupport.isSystemTilingEnabled
    private let s = L10n.s
    private let text = FeatureStrings.windowLayout

    var body: some View {
        let hasLayout = AppFeature.windowLayout.isAvailable
        let hasMaximizer = AppFeature.windowMaximizer.isAvailable
        Form {
            if hasLayout {
                Section {
                    SettingsToggle(text.showInPanel, DefaultsKey.panelUtilityWindowLayout, caption: text.caption)
                    Label(text.permissionCaption, systemImage: "hand.raised").captionStyle()
                }
            }
            NeededPermission(.accessibility)
            // The green button override has no page of its own; it lives here
            // with the other window behaviors and keeps this page reachable
            // when it is the only one of the two still switched on in the hub.
            if hasMaximizer { maximizerSection }
            if hasLayout || hasMaximizer {
                Section {
                    SettingsToggle(text.reserveStageManager, DefaultsKey.windowReserveStageManagerSpace,
                                   caption: "Keep recent apps visible when maximizing or arranging windows, while Stage Manager and "
                                    + "Show recent apps are on.")
                }
            }
            if hasLayout {
                DeskSettings() // Bento: desks
                gestureSection
                Section(FeatureStrings.windowLayoutIgnoredApps.sectionTitle) {
                    AppBundleList(FeatureStrings.windowLayoutIgnoredApps,
                                  bundleIDs: ignored.apps, reachesEveryApp: true, acceptsExecutables: true,
                                  onAdd: { ignored.add($0); service.syncWithPreferences() },
                                  onRemove: { ignored.remove($0); service.syncWithPreferences() })
                }
                // The gaps take effect on the next placement, since the engine
                // reads them per apply, so the pickers need no service sync.
                Section("Gaps") {
                    ChoicePicker(text.windowGap, $windowGap, gapChoices).pickerStyle(.menu)
                    ChoicePicker(text.screenGap, $screenGap, gapChoices).pickerStyle(.menu)
                    Caption("Space between snapped windows, and between windows and the screen edge.")
                }
                shortcutsSection
                pointerSection
                // Same preference the Switcher page exposes next to Dock
                // Preview; it is mirrored here because it is a window-juggling
                // behavior people look for on this page too.
                Section {
                    SettingsToggle(s.dockClickCycleWindows, DefaultsKey.dockClickCycleWindows,
                                   caption: s.dockClickCycleWindowsCaption,
                                   changed: { DockClickService.shared.syncWithPreferences() })
                }
                placementSections
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshSystemTilingState)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemTilingState()
        }
    }

    private var maximizerSection: some View {
        Section {
            SettingsToggle(s.windowMaximizeName, DefaultsKey.windowMaximizeEnabled, caption: s.windowMaximizeCaption,
                           changed: maximizer.syncWithPreferences)
            if maximizeEnabled, maximizer.isRunning { ActiveNowLabel("Green button override active") }
            StoredAppList(FeatureStrings.windowMaximizerExclusions,
                          key: DefaultsKey.windowMaximizeExcludedApps)
        }
        .settingsFormSectionAnchor(.windowMaximizer)
    }

    private var gestureSection: some View {
        Section(text.gestureSection) {
            SettingsToggle(text.edgeSnapEnable, DefaultsKey.windowEdgeSnapEnabled, caption: text.edgeSnapCaption,
                           changed: service.syncWithPreferences)
            WindowEdgeSnapZonePicker(disabledZonesStorage: $edgeSnapDisabledZones,
                                     zoneActionsStorage: $edgeSnapZoneActions,
                                     text: text, resetTitle: s.shortcutReset)
                .disabled(!edgeSnapEnabled)
                .opacity(edgeSnapEnabled ? 1 : 0.45)
                .onChange(of: edgeSnapDisabledZones) { _, _ in service.syncWithPreferences() }
            SettingsToggle(text.restoreOnDrag, DefaultsKey.windowEdgeSnapRestoreOnDrag).disabled(!edgeSnapEnabled)
            Caption("Drag a snapped window out of its place and it returns to the size it had before snapping, with the "
                + "pointer kept at the same spot on its title bar. Apps listed under Ignore apps are skipped.")
            if systemTilingEnabled {
                Label(text.edgeSnapSystemConflict, systemImage: "exclamationmark.triangle.fill").captionStyle(.orange)
                if edgeSnapEnabled { Caption(text.edgeSnapWaitingForSystem) }
                Button(text.edgeSnapOpenSystemSettings) {
                    NSWorkspace.shared.open(WindowEdgeSnapSupport.desktopAndDockSettingsURL)
                }
                .controlSize(.small)
            }
            SettingsToggle(text.gestureEnable, DefaultsKey.windowGestureEnabled, caption: text.gestureCaption,
                           changed: service.syncWithPreferences)
            if gestureEnabled {
                WindowGestureModifierPicker(storageValue: $gestureModifiers, title: text.gestureModifiers)
                    .onChange(of: gestureModifiers) { _, _ in service.syncWithPreferences() }
                WindowGestureHints(modifierStorage: gestureModifiers, moveText: text.gestureMove,
                                   resizeText: text.gestureResize)
                Caption(text.gestureResizeHint)
                SettingsToggle("Bring the dragged window to front", DefaultsKey.windowGestureRaiseWindow)
            }
        }
    }

    private var gapChoices: [(label: String, value: Int)] {
        let names = [8: "Tiny", 16: "Small", 32: "Medium", 64: "Large",
                     128: "Extra large"]
        return WindowLayoutGaps.presets.map { gap in
            (gap == 0 ? "None" : names[gap].map { "\($0) (\(gap) px)" } ?? "\(gap) px", gap)
        }
    }

    // MARK: - Shortcuts

    private var shortcutsSection: some View {
        let trigger = WindowDirectionalTrigger(storageValue: directionalShortcut) ?? .key(.windowDirectionalDefault)
        return Section(text.shortcuts) {
            SettingsToggle(text.shortcuts, DefaultsKey.windowLayoutShortcutsEnabled, caption: text.shortcutsCaption,
                           changed: service.syncWithPreferences)
            if !service.failedShortcutActions.isEmpty { ShortcutUnavailable() }
            SettingsToggle(text.directional, DefaultsKey.windowDirectionalEnabled,
                           caption: "Hold the shortcut, move the pointer toward an edge or corner, then release to "
                               + "place the active window.",
                           changed: service.syncWithPreferences)
            if directionalEnabled {
                ShortcutRecorderButton(shortcut: trigger.key ?? .windowDirectionalDefault,
                                       isEnabled: permissions.accessibility,
                                       waitingTitle: s.shortcutPressKeys,
                                       emptyTitle: trigger.displayString,
                                       notCapturedAction: { directionalError = s.shortcutNotCaptured },
                                       recordingChanged: { if $0 { directionalError = nil } },
                                       captureModifiersAction: { saveDirectional(.modifiers($0)) },
                                       invalidAction: { directionalError = s.shortcutInvalid },
                                       captureAction: { saveDirectional(.key($0)) })
                    .frame(width: 108)
                // Without an error of its own: another live shortcut on the
                // directional key, typically after its toggle switched it on.
                if let problem = directionalError ?? trigger.key.flatMap({
                    GlobalShortcutRole.claimConflictMessage(for: $0, excluding: .windowLayout(.directional),
                                                            includeInactive: false)
                }) {
                    Caption(problem, .orange)
                }
                if service.directionalShortcutRegistrationFailed { ShortcutUnavailable() }
            }
        }
    }

    private func saveDirectional(_ trigger: WindowDirectionalTrigger) {
        directionalError = trigger.key.flatMap {
            GlobalShortcutRole.claimConflictMessage(for: $0, excluding: .windowLayout(.directional))
        }
        guard directionalError == nil else { return }
        directionalShortcut = trigger.storageValue
        service.syncWithPreferences()
    }

    /// The pointer moves without Accessibility, so this sits outside the
    /// window shortcuts toggle and works before that grant.
    private var pointerSection: some View {
        Section {
            // Also syncs the pointer key, and starts or stops watching app
            // switches for Ignore apps.
            SettingsToggle(text.pointerToNextDisplay, DefaultsKey.pointerDisplayEnabled,
                           caption: "Puts the pointer in the center of the next display.",
                           changed: service.syncWithPreferences)
            ShortcutPreferenceRow(role: .pointerNextDisplay, isEnabled: pointerDisplayEnabled,
                                  additionalConflict: service.shortcutConflictTitle,
                                  onChange: pointerDisplay.syncWithPreferences)
            if pointerDisplayEnabled, pointerDisplay.shortcutRegistrationFailed { ShortcutUnavailable() }
        }
    }

    // MARK: - Placements

    @ViewBuilder
    private var placementSections: some View {
        ForEach(WindowEdgeSnapPlacementGroup.allCases, id: \.self) { group in
            Section(group.title) {
                if group == .other {
                    actionRow(.maximize)
                    actionRow(.marginMaximize)
                    marginSlider
                    ForEach([WindowLayoutAction.fullScreen, .center, .previousDisplay, .nextDisplay, .restore],
                            content: actionRow)
                    result
                } else {
                    ForEach(group.actions, content: actionRow)
                }
                if group == .halves {
                    SettingsToggle(text.sideRepeatCycle, DefaultsKey.windowLayoutSideRepeatCyclesThirds,
                                   caption: text.sideRepeatCycleCaption)
                }
            }
        }
    }

    /// One row per action: try-it button on the left, the action's global
    /// shortcut recorder inline on the right, so every action is adjustable
    /// right where it lives, with no separate shortcut list to hunt for.
    private func actionRow(_ action: WindowLayoutAction) -> some View {
        ShortcutRecorderRow(.windowLayout(action), isEnabled: shortcutsEnabled && permissions.accessibility,
                            alignment: .center) {
            Button { service.apply(action) } label: { Label(action.title, systemImage: action.symbolName) }
                .disabled(!permissions.accessibility)
        }
    }

    private var marginSlider: some View {
        let percent = $marginPercent.sanitized(WindowLayoutMargin.sanitizedPercent)
        return HStack(spacing: 12) {
            Slider(value: percent, in: WindowLayoutMargin.percentRange, step: 1) { Text("Margin per edge") }
            Text(percent.wrappedValue / 100, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var result: some View {
        switch service.lastResult {
        case .success(let restored): Caption(restored ? text.restored : text.done, .green)
        case .failure(.missingAccessibility): Caption(text.missingPermission, .orange)
        case .failure(.noWindow): Caption(text.noWindow, .orange)
        case .failure(.noRestore): Caption(text.noRestore, .orange)
        case .failure(.failed): Caption(text.failed, .orange)
        case nil: EmptyView()
        }
    }

    private func refreshSystemTilingState() {
        systemTilingEnabled = WindowEdgeSnapSupport.isSystemTilingEnabled
        service.syncWithPreferences()
    }
}

private extension WindowDirectionalTrigger {
    var key: GlobalShortcut? {
        guard case .key(let shortcut) = self else { return nil }
        return shortcut
    }
}
