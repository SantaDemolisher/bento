// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The Energy page: Keep Awake with its live status and options, the
/// displays' brightness and power, extra brightness on XDR panels, and
/// Bluetooth on sleep. One card per feature, opened by a row that names it,
/// says what it is doing right now and switches it.
struct EnergySettings: View {
    var focus: SettingsSectionAnchor?
    @ObservedObject private var awake = KeepAwakeManager.shared
    @ObservedObject private var extraBrightness = ExtraBrightnessService.shared
    @ObservedObject private var brightness = BrightnessService.shared
    @AppStorage(DefaultsKey.brightnessKeysEnabled) private var brightnessKeysEnabled = false
    @AppStorage(DefaultsKey.brightnessOSDEnabled) private var brightnessOSDEnabled = false
    @AppStorage(DefaultsKey.displayVolumeEnabled) private var displayVolume = false
    @AppStorage(DefaultsKey.displayVolumeKeysEnabled) private var displayVolumeKeys = false
    @AppStorage(DefaultsKey.brightnessKeyStep) private var brightnessKeyStep = BrightnessSupport.KeyStep.standard
    @AppStorage(DefaultsKey.extraBrightnessLevel) private var extraBrightnessLevel = 100
    @AppStorage(DefaultsKey.defaultDuration) private var defaultDuration = 0
    @AppStorage(DefaultsKey.batteryLimit) private var batteryLimit = 10
    @AppStorage(DefaultsKey.keepAwakeAutomationRequireAll) private var automationRequiresAll = false
    @AppStorage(DefaultsKey.keepAwakeIconTint) private var iconTint = KeepAwakeIconTint.orange.rawValue
    @AppStorage(DefaultsKey.keepAwakeActiveIcon) private var activeIcon = KeepAwakeActiveIcon.bento.rawValue
    @AppStorage(DefaultsKey.keepAwakeMouseJiggleInterval) private var jiggleInterval = 5
    @State private var showsMoreOptions = snapshotOpen
    private let s = L10n.shared.s
    private let displayText = FeatureStrings.brightness(L10n.shared.language)
    private let bluetoothText = FeatureStrings.bluetoothSleep(L10n.shared.language)
    private let automationText = FeatureStrings.keepAwakeAutomation(L10n.shared.language)

    var body: some View {
        SettingsPageScroll {
            if focus != .homeRoutines { header }
            if shows(.homeRoutines) { FeatureSection(.homeRoutines) { HomeRoutineSettings() } }
            if shows(.keepAwake) {
                FeatureSection(.keepAwake) { keepAwakeCard }
                if AppFeature.keepAwake.isAvailable { keepAwakeOptionsCard }
            }
            if shows(.brightness) { FeatureSection(.brightness) { displaysCard } }
            if shows(.extraBrightness) { FeatureSection(.extraBrightness) { extraBrightnessCard } }
            if shows(.bluetoothSleep) { FeatureSection(.bluetoothSleep) { bluetoothCard } }
        }
        // Shared subviews draw plain toggles; outside a Form those would be
        // checkboxes, so the whole page asks for switches.
        .toggleStyle(.switch)
        .onAppear {
            defaultDuration = Defaults.sanitizedDefaultDuration(defaultDuration)
            batteryLimit = Defaults.sanitizedBatteryLimit(batteryLimit)
            iconTint = Defaults.sanitizedKeepAwakeIconTint(iconTint).rawValue
            activeIcon = Defaults.sanitizedKeepAwakeActiveIcon(activeIcon).rawValue
            jiggleInterval = Defaults.sanitizedKeepAwakeMouseJiggleInterval(jiggleInterval)
            refreshVisibleServices()
        }
        .onChange(of: focus) { _, _ in refreshVisibleServices() }
    }

    private func shows(_ section: SettingsSectionAnchor) -> Bool { focus == nil || focus == section }

    private func refreshVisibleServices() {
        if shows(.keepAwake) { awake.refreshPasswordlessStatus() }
        if shows(.extraBrightness) { extraBrightness.syncWithPreferences() }
        // Displays may have changed since launch (docked, clamshell).
        if shows(.brightness) { brightness.refresh() }
    }

    private var header: PageHeader {
        let hub = FeatureStrings.hub(L10n.shared.language)
        switch focus {
        case .keepAwake: return PageHeader(s.keepAwakeTitle, hub.descKeepAwake)
        case .brightness: return PageHeader(displayText.pageTitle, displayText.hubDescription)
        case .extraBrightness: return PageHeader(s.extraBrightnessName, hub.descExtraBrightness)
        case .bluetoothSleep: return PageHeader(bluetoothText.pageTitle, bluetoothText.hubDescription)
        default: return PageHeader(s.tabEnergy, FeatureStrings.settingsPages(L10n.shared.language).energyDescription)
        }
    }

    // MARK: - Keep awake

    /// The feature itself: what it is doing now, the switch, the default
    /// duration and the conditions that start it by themselves.
    private var keepAwakeCard: some View {
        SettingsCard {
            // A running countdown only while there is one to run down; an
            // automatic session names its condition instead, as in the panel.
            if awake.isActive, awake.sessionTrigger != .automation, let end = awake.endDate {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    sessionRow(status: "\(s.keepAwakeEndsIn) \(KeepAwakeCard.remainingText(until: end))")
                }
            } else {
                sessionRow(status: sessionStatus)
            }
            VStack(alignment: .leading, spacing: 8) {
                MinorHeading(s.defaultDurationLabel)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                    ForEach(DurationPicker.choices, id: \.self) { minutes in
                        ChoiceButton(isSelected: defaultDuration == minutes) {
                            defaultDuration = minutes
                            // A chosen default is the newest pick, so the switch starts it.
                            UserDefaults.standard.set(false, forKey: DefaultsKey.keepAwakeSwitchUsesUntil)
                        } label: {
                            Text(DurationPicker.title(for: minutes, s))
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                        }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                MinorHeading(automationText.automationSection)
                Caption(automationText.caption(requireAll: automationRequiresAll))
                KeepAwakeAutomationEditor()
            }
            SettingsSwitch(symbol: "lock.fill", title: automationText.pauseWhenLockedToggle,
                           caption: automationText.pauseWhenLockedCaption, key: DefaultsKey.keepAwakePauseWhenLocked)
        }
    }

    /// The feature's name, what it is doing right now and its switch.
    private func sessionRow(status: String) -> some View {
        SettingsRow(symbol: "moon.zzz.fill", title: s.keepAwakeTitle, caption: status) {
            Toggle(s.keepAwakeTitle, isOn: Binding(get: { awake.isActive }, set: { on in
                if on {
                    awake.startLastPick()
                } else if awake.isActive {
                    awake.toggle()
                }
            }))
            .labelsHidden()
        }
    }

    private var sessionStatus: String {
        guard awake.isActive else { return s.keepAwakeNormalRules }
        guard awake.sessionTrigger == .automation else { return s.keepAwakeUntilDisabled }
        return automationText.activeStatus(for: awake.activeAutomationConditions,
                                           waitingForPower: awake.waitingForPower)
    }

    /// Everything else Keep Awake can do, one row each.
    private var keepAwakeOptionsCard: some View {
        let displaySleep = FeatureStrings.keepAwakeDisplaySleep(L10n.shared.language)
        return SettingsCard(title: s.keepAwakeOptions) {
            SettingsSwitch(symbol: "play.circle", title: s.keepAwakeAutoStart, caption: s.keepAwakeAutoStartCaption,
                           key: DefaultsKey.keepAwakeAutoStart)
            SettingsSwitch(symbol: "cursorarrow.click.2", title: s.keepAwakeRightClickToggle,
                           caption: s.keepAwakeRightClickToggleCaption, key: DefaultsKey.keepAwakeRightClickToggle)
            SettingsSwitch(symbol: "timer", title: s.showCountdown, key: DefaultsKey.showCountdown)
            SettingsSwitch(symbol: "display", title: displaySleep.allowDisplaySleep,
                           caption: displaySleep.allowDisplaySleepCaption, key: DefaultsKey.keepAwakeAllowDisplaySleep)
            SettingsSwitch(symbol: "cursorarrow.motionlines", title: s.keepAwakeMouseJiggle,
                           caption: s.keepAwakeMouseJiggleCaption, key: DefaultsKey.keepAwakeMouseJiggleEnabled) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(s.keepAwakeMouseJiggleInterval)
                        Spacer()
                        KeepAwakeMouseJiggleIntervalPicker(selection: $jiggleInterval)
                    }
                    NeededPermission(.accessibility, in: .row)
                }
                .underRowText()
            }
            Divider()
            KeepAwakeIconPicker(iconValue: $activeIcon, tintValue: $iconTint)
            if PowerSampler.hasInternalBattery {
                Divider()
                SettingsRow(symbol: "battery.25percent", title: s.batteryDisableBelow,
                            caption: s.batteryProtectionCaption) {
                    ChoicePicker(s.batteryDisableBelow, $batteryLimit,
                                 [(s.batteryNever, 0)] + [5, 10, 15, 20].map { ("\($0)%", $0) })
                        .pickerStyle(.menu)
                        .labelsHidden()
                }
            }
            Divider()
            SettingsRow(symbol: "laptopcomputer", title: s.clamshellTitle,
                        caption: awake.clamshellSetupInProgress ? s.configuring : s.clamshellExplanation) {
                Toggle(s.clamshellTitle, isOn: $awake.clamshellPreferred)
                    .labelsHidden()
                    .disabled(awake.clamshellSetupInProgress)
            }
            if awake.clamshellSetupFailed { Caption(s.sudoersFailed, .red).underRowText() }
            if awake.clamshellPreferred {
                SettingsRow(symbol: "sun.min", title: s.dimScreenOnLidCloseTitle,
                            caption: s.dimScreenOnLidCloseCaption) {
                    Toggle(s.dimScreenOnLidCloseTitle, isOn: $awake.dimScreenOnLidClose).labelsHidden()
                }
                .underRowText()
            }
        }
    }

    // MARK: - Displays

    private var displaysCard: some View {
        SettingsCard {
            SettingsSwitch(symbol: "display.2", title: displayText.enable, caption: displayText.enableCaption,
                           key: DefaultsKey.brightnessControlEnabled, changed: brightness.syncWithPreferences) {
                Divider()
                if brightness.displays.isEmpty { Caption(displayText.noDisplays) }
                ForEach(brightness.displays) { display in
                    VStack(alignment: .leading, spacing: 6) {
                        displayRow(display)
                        if display.isActive { DisplayExtrasControls(display: display).underRowText() }
                        if display.isActive, let audio = display.audio {
                            MonitorSpeakerVolumeRow(displayName: display.name, audio: audio,
                                                    strings: displayText, compact: false)
                                .underRowText()
                        }
                    }
                }
                if let failure = brightness.displayControlFailure {
                    Caption(displayControlFailureText(failure, strings: displayText), .red)
                }
                DisclosureGroup(isExpanded: $showsMoreOptions) {
                    VStack(alignment: .leading, spacing: 13) { displayOptions }.padding(.top, 10)
                } label: {
                    MinorHeading(FeatureStrings.recorder(L10n.shared.language).moreOptions)
                }
            }
        }
    }

    @ViewBuilder
    private var displayOptions: some View {
        DisplayBrightnessLinkToggle()
        SettingsSwitch(symbol: "cursorarrow.rays", title: displayText.keysToggle, caption: displayText.keysCaption,
                       key: DefaultsKey.brightnessKeysEnabled, needsAccessibility: true,
                       changed: brightness.syncWithPreferences)
        SettingsRow(symbol: "sun.min", title: displayText.keyStep, caption: displayText.keyStepCaption) {
            ChoicePicker(displayText.keyStep, $brightnessKeyStep, [
                (displayText.keyStepStandard, .standard), (displayText.keyStepHalf, .half),
                (displayText.keyStepQuarter, .quarter),
            ])
            .pickerStyle(.menu)
            .labelsHidden()
            // A finer step answers the keys in place of the system, which
            // takes the same permission as the other key options.
            .onChange(of: brightnessKeyStep) { _, step in
                if step != .standard { Permissions.shared.requestAccessibility() }
                brightness.syncWithPreferences()
            }
        }
        DisplayBrightnessShortcutControls(showsSettingsRow: true)
        if brightness.brightnessOSDSupported {
            SettingsSwitch(symbol: "sun.max", title: displayText.osdToggle, caption: displayText.osdCaption,
                           key: DefaultsKey.brightnessOSDEnabled, needsAccessibility: true,
                           changed: brightness.syncWithPreferences)
        }
        SettingsSwitch(symbol: "speaker.wave.2", title: displayText.volumeToggle, caption: displayText.volumeCaption,
                       key: DefaultsKey.displayVolumeEnabled, changed: brightness.syncWithPreferences) {
            SettingsSwitch(symbol: "keyboard", title: displayText.volumeKeysToggle,
                           caption: displayText.volumeKeysCaption, key: DefaultsKey.displayVolumeKeysEnabled,
                           needsAccessibility: true, changed: brightness.syncWithPreferences) {
                MonitorVolumeKeyControls(strings: displayText)
            }
        }
        NeededPermission(.accessibility, when: brightnessKeysEnabled || brightnessOSDEnabled
            || (displayVolume && displayVolumeKeys) || brightnessKeyStep != .standard, in: .row)
        Caption(displayText.externalCaption)
    }

    private func displayRow(_ display: BrightnessDisplay) -> some View {
        let tint = display.isActive ? Color.accentColor : .secondary
        return HStack(spacing: 12) {
            Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(display.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(minWidth: 80, alignment: .leading)
            if display.isActive, display.method != nil {
                Slider(value: Binding(get: { display.brightness }, set: {
                    brightness.setBrightness($0, for: display.id, showOSD: brightnessOSDEnabled)
                }), in: 0...1)
                .disabled(brightness.isDisplayPending(display.id))
                .accessibilityLabel(display.name)
                percent(Int((display.brightness * 100).rounded()))
            } else {
                Spacer()
                if !display.isActive {
                    Text(displayText.displayOff).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                }
            }
            SoftwareDimmingButton(display: display)
            DisplayPowerButton(display: display)
        }
    }

    private func percent(_ value: Int) -> some View {
        Text("\(value)%")
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(.secondary)
            .frame(width: 52, alignment: .trailing)
    }

    // MARK: - Extra brightness and Bluetooth on sleep

    private var extraBrightnessCard: some View {
        SettingsCard {
            if extraBrightness.supported {
                SettingsSwitch(symbol: "sun.max.fill", title: s.extraBrightnessName, caption: s.extraBrightnessCaption,
                               key: DefaultsKey.extraBrightnessEnabled, changed: extraBrightness.syncWithPreferences) {
                    HStack(spacing: 12) {
                        Text(s.extraBrightnessLevelLabel)
                        Slider(value: $extraBrightnessLevel.double, in: 10...100, step: 5)
                            .onChange(of: extraBrightnessLevel) { _, _ in extraBrightness.levelDidChange() }
                        percent(extraBrightnessLevel)
                    }
                    .underRowText()
                }
            } else {
                SettingsRow(symbol: "sun.max.fill", title: s.extraBrightnessName,
                            caption: s.extraBrightnessUnsupported) { EmptyView() }
            }
        }
    }

    private var bluetoothCard: some View {
        SettingsCard {
            if BluetoothSleepService.isSupported {
                SettingsSwitch(symbol: "dot.radiowaves.left.and.right", title: bluetoothText.enable,
                               caption: bluetoothText.enableCaption, key: DefaultsKey.bluetoothSleepEnabled,
                               changed: BluetoothSleepService.shared.syncWithPreferences) {
                    SettingsSwitch(symbol: "arrow.counterclockwise", title: bluetoothText.restoreToggle,
                                   caption: bluetoothText.restoreCaption, key: DefaultsKey.bluetoothSleepRestoreOnWake)
                }
            } else {
                SettingsRow(symbol: "dot.radiowaves.left.and.right", title: bluetoothText.pageTitle,
                            caption: bluetoothText.unsupported) { EmptyView() }
            }
        }
    }
}
