// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The Mouse & Trackpad page: a legend of every mouse feature and whether it
/// is on, each one a click away from its card, then one card per feature.
struct MouseSettings: View {
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var inverter = ScrollInverter.shared
    @ObservedObject private var mouseNavigation = MouseNavigationService.shared
    @ObservedObject private var middleClick = MiddleClickService.shared
    @Environment(\.colorScheme) private var colorScheme
    /// What the legend lights up. Any switch, here or in the panel, changes it.
    @State private var switchedOn = Self.featuresSwitchedOn
    @AppStorage(DefaultsKey.scrollHorizontalModifier) private var horizontalModifier = ScrollHorizontalModifier.shift
    @AppStorage(DefaultsKey.pinchZoomEnabled) private var pinchZoomEnabled = false
    @AppStorage(DefaultsKey.pinchZoomModifier) private var pinchZoomModifier = ScrollZoomModifier.control.rawValue
    @AppStorage(DefaultsKey.focusFollowsMouseRaise) private var focusRaises = true
    @AppStorage(DefaultsKey.focusFollowsMouseDelay)
    private var focusDelay = FocusFollowsMouseSupport.defaultDelayMilliseconds
    @AppStorage(DefaultsKey.smoothScrollStep) private var smoothStep = SmoothScrollSupport.defaultStep
    @AppStorage(DefaultsKey.smoothScrollResponse) private var smoothResponse = SmoothScrollSupport.defaultResponse
    @AppStorage(DefaultsKey.smoothScrollCoast) private var smoothCoast = SmoothScrollSupport.defaultCoast
    @AppStorage(DefaultsKey.linearScrollLines) private var linearLines = ScrollWheelSupport.defaultLinesPerNotch
    @AppStorage(DefaultsKey.scrollSpeedModifier) private var speedModifier = ScrollHorizontalModifier.option
    @AppStorage(DefaultsKey.scrollSpeedMultiplier) private var speedMultiplier = ScrollWheelSupport.defaultSpeedMultiplier
    @AppStorage(DefaultsKey.middleClickTapFingers) private var tapFingers = 0
    @AppStorage(DefaultsKey.mouseClickDebounceWindowMs)
    private var debounceWindow = Defaults.defaultMouseClickDebounceWindowMs
    @State private var showsSmoothScrollOptions = snapshotOpen
    private let s = L10n.shared.s
    private let debounceText = FeatureStrings.mouseClickDebounce(L10n.shared.language)

    var body: some View {
        SettingsPageScroll {
            PageHeader(s.tabMouse, FeatureStrings.settingsPages(L10n.shared.language).mouseDescription)
            if !Self.legendFeatures.isEmpty { legendCard }
            if AppFeature.scrollInverter.isAvailable || AppFeature.scrollHorizontal.isAvailable {
                scrollCard.settingsSectionAnchor(.scrollDirection, cornerRadius: 16)
            }
            FeatureSection(.scrollZoom) { zoomCard }
            FeatureSection(.focusFollowsMouse) { focusFollowsMouseCard }
            FeatureSection(.smoothScroll) { smoothScrollCard }
            FeatureSection(.linearScroll) { linearScrollCard }
            FeatureSection(.scrollSpeed) { scrollSpeedCard }
            FeatureSection(.mouseAcceleration) {
                SettingsCard {
                    SettingsSwitch(symbol: "cursorarrow.motionlines", title: s.mouseAccelerationName,
                                   caption: s.mouseAccelerationCaption, key: DefaultsKey.mouseAccelerationDisabled,
                                   changed: MouseAccelerationService.shared.syncWithPreferences)
                }
            }
            FeatureSection(.mouseNavigation) { navigationCard }
            if AppFeature.mouseButtonShortcuts.isAvailable { MouseButtonShortcutsSection() }
            FeatureSection(.autoClicker) { AutoClickerSettings() }
            FeatureSection(.mouseClickDebounce) { clickDebounceCard }
            FeatureSection(.middleClick) { middleClickCard }
            NeededPermission(.accessibility, when: switchedOn.contains { $0 != .mouseAcceleration }, in: .titledCard)
        }
        .toggleStyle(.switch)
        .onAppear { middleClick.refreshDragGestureConflict() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            switchedOn = Self.featuresSwitchedOn
        }
    }

    // MARK: - Overview

    /// The mouse features on this page, in page order, for the legend.
    private static var legendFeatures: [AppFeature] {
        FeatureVisibilitySupport.features(for: .mouse).filter { $0 != .autoClicker && $0.isAvailable }
    }

    /// Only features that are on AND still available count; a hub-disabled
    /// one no longer needs anything.
    private static var featuresSwitchedOn: Set<AppFeature> {
        let defaults = UserDefaults.standard
        return Set(legendFeatures.filter { feature in
            guard feature.enabledKeys.contains(where: defaults.bool) else { return false }
            return feature != .scrollZoom || ScrollZoomModifier(
                storageValue: defaults.string(forKey: DefaultsKey.pinchZoomModifier) ?? "") != .none
        })
    }

    /// Every feature with a light for on or off; clicking one lands on its
    /// card, centered and lit, the same way a search result does.
    private var legendCard: some View {
        SettingsCard {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 4)], alignment: .leading, spacing: 2) {
                ForEach(Self.legendFeatures, id: \.self) { feature in
                    let on = switchedOn.contains(feature)
                    Button {
                        SettingsRouter.shared.request(feature.settingsDestination, sidebarFeature: feature)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(on ? Color.accentColor : .secondary.opacity(0.35))
                                .frame(width: 8, height: 8)
                            Text(feature.hubTitle(s, hub: FeatureStrings.hub(L10n.shared.language)))
                                .font(.callout)
                                .foregroundStyle(on ? .primary : .secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Scrolling

    private var scrollDirectionEnabled: Bool {
        !switchedOn.isDisjoint(with: [.scrollInverter, .scrollHorizontal, .scrollZoom])
    }

    private var scrollCard: some View {
        SettingsCard(title: s.scrollSection) {
            if AppFeature.scrollInverter.isAvailable {
                SettingsSwitch(symbol: "arrow.up.arrow.down", title: s.invertVerticalScroll,
                               key: DefaultsKey.scrollInverterEnabled, needsAccessibility: true,
                               changed: inverter.syncWithPreferences)
                SettingsSwitch(symbol: "arrow.left.arrow.right", title: s.invertHorizontalScroll,
                               key: DefaultsKey.scrollInverterHorizontalEnabled, needsAccessibility: true,
                               changed: inverter.syncWithPreferences)
            }
            if AppFeature.scrollHorizontal.isAvailable {
                SettingsSwitch(symbol: "arrow.left.and.right", title: s.scrollHorizontalName,
                               caption: s.scrollHorizontalCaption, key: DefaultsKey.scrollHorizontalEnabled,
                               needsAccessibility: true, changed: inverter.syncWithPreferences) {
                    modifierKeys($horizontalModifier).underRowText()
                }
            }
            if switchedOn.contains(.scrollInverter), inverter.isRunning { activeBadge(s.scrollActiveNow) }
            Caption(s.scrollTrackpadNote)
            if scrollDirectionEnabled { MouseExceptionsList(scope: .scrollDirection) }
        }
    }

    private var zoomCard: some View {
        let keys = FeatureStrings.quitProtection(L10n.shared.language)
        return SettingsCard(title: s.zoomSection) {
            HStack(spacing: 16) {
                Text(s.pinchZoom).frame(width: 180, alignment: .leading)
                ChoicePicker("", Binding(get: { ScrollZoomModifier(storageValue: pinchZoomModifier) },
                                         set: { pinchZoomModifier = $0.rawValue }), [
                    (s.shortcutNone, .none), ("⌥ \(keys.optionKey)", .option),
                    ("⌃ \(keys.controlKey)", .control), ("⌘ \(s.scrollHorizontalCommandKey)", .command),
                ])
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity)
                .disabled(!pinchZoomEnabled)
                .accessibilityLabel(s.pinchZoom)
                .onChange(of: pinchZoomModifier) { _, _ in inverter.syncWithPreferences() }
                SettingsToggle(s.pinchZoom, DefaultsKey.pinchZoomEnabled, needsAccessibility: true,
                               changed: inverter.syncWithPreferences)
                    .labelsHidden()
                    .frame(width: 52, alignment: .trailing)
            }
            Caption(s.zoomControlNote)
            if !AppFeature.scrollInverter.isAvailable, !AppFeature.scrollHorizontal.isAvailable,
               scrollDirectionEnabled {
                MouseExceptionsList(scope: .scrollDirection)
            }
        }
    }

    /// The key to hold, as keycaps: one glance says which key, no menu.
    private func modifierKeys(_ selection: Binding<ScrollHorizontalModifier>) -> some View {
        let keys = FeatureStrings.quitProtection(L10n.shared.language)
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let choices: [(ScrollHorizontalModifier, String, String)] = [
            (.shift, "⇧", keys.shiftKey), (.option, "⌥", keys.optionKey),
            (.control, "⌃", keys.controlKey), (.command, "⌘", s.scrollHorizontalCommandKey),
        ]
        return VStack(alignment: .leading, spacing: 8) {
            MinorHeading(s.scrollHorizontalModifierLabel)
            HStack(spacing: 8) {
                ForEach(choices, id: \.0) { modifier, glyph, name in
                    let selected = selection.wrappedValue == modifier
                    Button { selection.wrappedValue = modifier } label: {
                        HStack(spacing: 6) {
                            Text(glyph).font(.system(size: 13, weight: .semibold, design: .rounded))
                            Text(name).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(selected ? Color.accentColor : .primary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(selected ? Color.accentColor.opacity(0.12) : .primary.opacity(0.06), in: shape)
                        .overlay {
                            shape.strokeBorder(selected ? Color.accentColor.opacity(0.7) : .primary.opacity(0.14))
                        }
                        .contentShape(shape)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    // MARK: - Focus follows mouse

    private var focusFollowsMouseCard: some View {
        let service = FocusFollowsMouseService.shared
        return SettingsCard {
            SettingsSwitch(symbol: "macwindow.and.cursorarrow", title: s.focusFollowsMouseName,
                           caption: s.focusFollowsMouseCaption, key: DefaultsKey.focusFollowsMouseEnabled,
                           needsAccessibility: true, changed: service.syncWithPreferences) {
                options {
                    SliderRow(s.focusFollowsMouseDelay,
                              $focusDelay.sanitized(FocusFollowsMouseSupport.sanitizedDelay),
                              in: FocusFollowsMouseSupport.delayRange, step: 50, unit: " ms")
                        .onChange(of: focusDelay) { _, _ in service.preferencesDidChange() }
                    SettingsToggle(s.focusFollowsMouseRaise, DefaultsKey.focusFollowsMouseRaise)
                    if !focusRaises {
                        SettingsToggle(s.focusFollowsMouseWaitForStop, DefaultsKey.focusFollowsMouseWaitForStop)
                    }
                    MouseExceptionsList(scope: .focusFollowsMouse)
                }
            }
        }
    }

    // MARK: - Smooth, linear and faster scrolling

    private var smoothScrollCard: some View {
        SettingsCard {
            SettingsSwitch(symbol: "scroll", title: s.smoothScrollName, caption: s.smoothScrollCaption,
                           key: DefaultsKey.smoothScrollEnabled, needsAccessibility: true,
                           changed: SmoothScrollService.shared.syncWithPreferences) {
                options {
                    SliderRow(s.smoothScrollStepLabel, $smoothStep.sanitized(SmoothScrollSupport.sanitizedStep),
                              in: SmoothScrollSupport.stepRange, step: 10)
                    DisclosureGroup(isExpanded: $showsSmoothScrollOptions) {
                        SliderRow(s.smoothScrollResponseLabel,
                                  $smoothResponse.sanitized(SmoothScrollSupport.sanitizedResponse),
                                  in: SmoothScrollSupport.responseRange, step: 5, unit: "%")
                            .padding(.top, 6)
                        SliderRow(s.smoothScrollCoastLabel, $smoothCoast.sanitized(SmoothScrollSupport.sanitizedCoast),
                                  in: SmoothScrollSupport.coastRange, step: 5, unit: "%")
                            .padding(.top, 6)
                    } label: {
                        MinorHeading(debounceText.moreOptions)
                    }
                    MouseExceptionsList(scope: .smoothScroll)
                }
            }
        }
    }

    private var linearScrollCard: some View {
        SettingsCard {
            SettingsSwitch(symbol: AppFeature.linearScroll.symbolName, title: s.linearScrollName,
                           caption: s.linearScrollCaption, key: DefaultsKey.linearScrollEnabled,
                           needsAccessibility: true, changed: inverter.syncWithPreferences) {
                options {
                    SliderRow(s.linearScrollLinesLabel,
                              $linearLines.sanitized(ScrollWheelSupport.sanitizedLinesPerNotch),
                              in: ScrollWheelSupport.linesPerNotchRange)
                    MouseExceptionsList(scope: .linearScroll)
                }
            }
        }
    }

    private var scrollSpeedCard: some View {
        SettingsCard {
            SettingsSwitch(symbol: AppFeature.scrollSpeed.symbolName, title: s.scrollSpeedName,
                           caption: s.scrollSpeedCaption, key: DefaultsKey.scrollSpeedEnabled,
                           needsAccessibility: true, changed: inverter.syncWithPreferences) {
                options {
                    modifierKeys($speedModifier)
                        .onChange(of: speedModifier) { _, _ in inverter.syncWithPreferences() }
                    SliderRow(s.scrollSpeedMultiplierLabel,
                              $speedMultiplier.sanitized(ScrollWheelSupport.sanitizedSpeedMultiplier),
                              in: ScrollWheelSupport.speedMultiplierRange, unit: "×")
                    MouseExceptionsList(scope: .scrollSpeed)
                }
            }
        }
    }

    private func options(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10, content: rows).underRowText()
    }

    // MARK: - Side buttons, click filter, middle click

    private var navigationCard: some View {
        SettingsCard(title: s.mouseNavigationSection) {
            SettingsSwitch(symbol: "arrowshape.turn.up.left", title: s.mouseNavigationEnable,
                           caption: s.mouseNavigationCaption, key: DefaultsKey.mouseNavigationEnabled,
                           needsAccessibility: true, changed: mouseNavigation.syncWithPreferences) {
                if mouseNavigation.isRunning { activeBadge(s.mouseNavigationActiveNow) }
                MouseExceptionsList(scope: .navigation)
            }
        }
    }

    private var clickDebounceCard: some View {
        let service = MouseClickDebounceService.shared
        return SettingsCard {
            SettingsSwitch(symbol: "cursorarrow.click.badge.clock", title: debounceText.title,
                           caption: debounceText.caption, key: DefaultsKey.mouseClickDebounceEnabled,
                           needsAccessibility: true, changed: service.syncWithPreferences) {
                let window = $debounceWindow.sanitized(Defaults.sanitizedMouseClickDebounceWindow)
                VStack(alignment: .leading, spacing: 6) {
                    Stepper(value: window, in: Defaults.allowedMouseClickDebounceWindowRange, step: 1) {
                        HStack {
                            Text(debounceText.windowLabel)
                            Spacer()
                            Text("\(window.wrappedValue) ms").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .onChange(of: debounceWindow) { _, _ in service.syncWithPreferences() }
                    Caption(debounceText.windowCaption)
                }
                .underRowText()
            }
        }
    }

    private var middleClickCard: some View {
        SettingsCard(title: s.middleClickSection) {
            SettingsSwitch(symbol: "hand.tap", title: s.middleClickEnable, caption: s.middleClickEnableCaption,
                           key: DefaultsKey.middleClickEnabled, needsAccessibility: true,
                           changed: middleClick.syncWithPreferences) {
                VStack(alignment: .leading, spacing: 8) {
                    MinorHeading(s.middleClickTapPicker)
                    HStack(spacing: 8) {
                        tapChip(0, title: s.middleClickTapOff, symbol: "hand.raised.slash")
                        tapChip(3, title: s.middleClickTapThreeFingers, symbol: "hand.tap")
                        tapChip(4, title: s.middleClickTapFourFingers, symbol: "hand.tap")
                    }
                    Caption(s.middleClickTapCaption)
                    if middleClick.systemDragGestureConflict { Caption(s.middleClickDragConflict) }
                    if middleClick.touchDeviceMissing { Caption(s.middleClickNoTrackpad, .orange) }
                }
                .underRowText()
                MouseExceptionsList(scope: .middleClick)
            }
        }
    }

    private func tapChip(_ fingers: Int, title: String, symbol: String) -> some View {
        ChoiceButton(isSelected: tapFingers == fingers) {
            tapFingers = fingers
            middleClick.syncWithPreferences()
        } label: {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 28)
        }
    }

    private func activeBadge(_ text: String) -> some View {
        let green = PanelMetricColor.green(for: colorScheme)
        return Label(text, systemImage: "checkmark.circle.fill")
            .font(.caption.weight(.medium))
            .foregroundStyle(green)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(green.opacity(0.12), in: Capsule())
    }
}
