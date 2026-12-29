// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct QuickToolsSettings: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var micMute = MicMuteService.shared
    @ObservedObject private var quickToggles = QuickTogglesService.shared
    @ObservedObject private var launcher = QuickLauncherService.shared
    @ObservedObject private var cameraPreview = CameraPreviewService.shared
    @ObservedObject private var scratchpad = ScratchpadService.shared
    @ObservedObject private var brightness = BrightnessService.shared
    @AppStorage(DefaultsKey.scratchpadRetention) private var scratchpadRetention = ScratchpadRetention.never
    @AppStorage(DefaultsKey.scratchpadBackgroundOpacity) private var scratchpadBackgroundOpacity = 0.0
    @AppStorage(DefaultsKey.scratchpadTextSize) private var scratchpadTextSize = ScratchpadSupport.defaultTextSize
    private let s = L10n.shared.s
    private let toggleText = FeatureStrings.quickToggles(L10n.shared.language)
    private let cameraText = FeatureStrings.cameraPreview(L10n.shared.language)
    private let padText = FeatureStrings.scratchpad(L10n.shared.language)

    var body: some View {
        Form {
            if AppFeature.quickLauncher.isAvailable { quickPanel.settingsFormSectionAnchor(.quickLauncher) }
            if AppFeature.quickToggles.isAvailable {
                toggles
                    .settingsFormSectionAnchor(.quickToggles)
                    .onAppear { brightness.refreshKeyboardLight() }
            }
            if AppFeature.quitApps.isAvailable { quitApps.settingsFormSectionAnchor(.quitApps) }
            if AppFeature.micMute.isAvailable {
                microphone.settingsFormSectionAnchor(.micMute)
            } else if micMute.warning != nil {
                Section(s.micMuteName) { microphoneStatus }.settingsFormSectionAnchor(.micMute)
            }
            if AppFeature.cameraPreview.isAvailable { camera.settingsFormSectionAnchor(.cameraPreview) }
            if AppFeature.wallpaper.isAvailable { wallpaper.settingsFormSectionAnchor(.wallpaper) }
            if AppFeature.scratchpad.isAvailable { scratchpadSection.settingsFormSectionAnchor(.scratchpad) }
            if AppFeature.cleaningMode.isAvailable { cleaningMode.settingsFormSectionAnchor(.cleaningMode) }
            if AppFeature.dictation.isAvailable { DictationSettings().settingsFormSectionAnchor(.dictation) } // Bento: dictation
        }
        .formStyle(.grouped)
    }

    private var quickPanel: some View {
        Section(s.launcherName) {
            action(s.launcherOpenNow, "square.grid.2x2") { launcher.show() }
            Caption(s.launcherCaption)
            Text(s.launcherEditHint).captionStyle(.tertiary)
            ShortcutToggle(s.quickToolShortcutToggle, DefaultsKey.quickLauncherShortcutEnabled, role: .quickLauncher,
                           failed: launcher.shortcutRegistrationFailed, sync: launcher.syncWithPreferences)
        }
    }

    private var toggles: some View {
        Section(toggleText.pageTitle) {
            action(colorScheme == .dark ? toggleText.darkModeToLight : toggleText.darkModeToDark,
                   colorScheme == .dark ? "sun.max.fill" : "moon.fill") { quickToggles.toggleDarkMode() }
            if let lightOn = brightness.keyboardLightEnabled {
                let title = FeatureStrings.brightness(L10n.shared.language).keyboardLight
                let level = Double(brightness.keyboardLightLevel ?? 0)
                Toggle(isOn: Binding(get: { lightOn }, set: brightness.setKeyboardLightEnabled)) {
                    Label(title, systemImage: "keyboard")
                }
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { level }, set: { brightness.setKeyboardLightLevel(Float($0)) }),
                           in: 0...1, onEditingChanged: brightness.keyboardLightDragChanged)
                        .accessibilityLabel(title)
                    Text("\(Int((level * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
            DiskExclusionsList()
            Caption(toggleText.panelCaption)
        }
    }

    private var quitApps: some View {
        Section(s.quitAppsName) {
            action(toggleText.quitAllTitle, "xmark.app") { quickToggles.showQuitApps() }
            // The locked rows (Finder, Bento, Phone when installed) always
            // stay; the rest is picked like the other lists (issue #855).
            AppBundleList(title: toggleText.exceptionsTitle, caption: toggleText.exceptionsCaption,
                          addTitle: s.autoQuitAddApp, removeLabel: s.actionRemove,
                          bundleIDs: AutoQuitSupport.visibleExceptions(quickToggles.quitAllExceptions) {
                              InstalledApps.url(for: $0) != nil
                          },
                          isLocked: quickToggles.isMandatoryQuitAllException,
                          onAdd: quickToggles.addQuitAllException, onRemove: quickToggles.removeQuitAllException)
            ShortcutToggle("\(s.quickToolShortcutToggle): \(toggleText.quitAllTitle)",
                           DefaultsKey.quitAppsShortcutEnabled, role: .quitAll,
                           failed: quickToggles.shortcutRegistrationFailed, sync: quickToggles.syncWithPreferences)
            ShortcutToggle("\(s.quickToolShortcutToggle): \(toggleText.quitOthersTitle)",
                           DefaultsKey.quitAppsExceptFrontShortcutEnabled, role: .quitAllExceptFront,
                           failed: quickToggles.othersShortcutRegistrationFailed,
                           sync: quickToggles.syncWithPreferences)
            Caption(s.quitAppsCaption)
        }
    }

    private var microphone: some View {
        Section(s.micMuteName) {
            action(micMute.isMuted ? s.micUnmuteName : s.micMuteName, micMute.controlSymbol) { micMute.toggle() }
            microphoneStatus
            Caption(s.micMuteCaption)
            SettingsToggle(s.micMuteFollowCallAppsToggle, DefaultsKey.micMuteFollowCallApps,
                           caption: s.micMuteFollowCallAppsCaption, changed: micMute.syncWithPreferences)
            SettingsToggle(s.micMuteMenuBarToggle, DefaultsKey.micMuteMenuBarIndicator,
                           caption: s.micMuteMenuBarCaption)
            ShortcutToggle(s.quickToolShortcutToggle, DefaultsKey.micMuteShortcutEnabled, role: .micMute,
                           failed: micMute.shortcutRegistrationFailed, sync: micMute.syncWithPreferences)
        }
    }

    @ViewBuilder private var microphoneStatus: some View {
        if micMute.isMuted || micMute.warning != nil {
            Label(micMute.warning?.message ?? s.micMutedHUD, systemImage: micMute.controlSymbol)
                .captionStyle(.orange)
        }
    }

    private var camera: some View {
        Section(cameraText.pageTitle) {
            action(cameraText.openButton, "web.camera") { cameraPreview.show() }
            Caption(cameraText.panelCaption)
            ShortcutToggle(s.quickToolShortcutToggle, DefaultsKey.cameraPreviewShortcutEnabled, role: .cameraPreview,
                           failed: cameraPreview.shortcutRegistrationFailed, sync: cameraPreview.syncWithPreferences)
            if permissions.camera == .denied {
                // The camera state has no re-prompt once denied, so the row
                // goes straight to System Settings instead of offering a dead
                // request button.
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        Text(cameraText.permName)
                        Spacer()
                        Text(s.permissionMissing).captionStyle(.orange)
                    }
                    Button(s.permissionOpenSettings) { permissions.openCameraSettings() }.controlSize(.small)
                }
            }
        }
    }

    private var wallpaper: some View {
        let text = FeatureStrings.wallpaper(L10n.shared.language)
        let service = WallpaperService.shared
        return Section(text.pageTitle) {
            Toggle(text.applyAllDisplays, isOn: Binding(get: { service.applyAllDisplays },
                                                        set: { service.applyAllDisplays = $0 }))
            action(text.openSystemSettings, "gearshape") { service.openSystemWallpaperSettings() }
        }
    }

    private var scratchpadSection: some View {
        Section(padText.pageTitle) {
            action(padText.openButton, "note.text") { scratchpad.show() }
            Caption(padText.panelCaption)
            // Bento: notes
            SettingsToggle("Show in the menu bar", DefaultsKey.scratchpadMenuBarIcon,
                           caption: "Click the icon to drop the pad down under it, and click again to put it away.")
            ChoicePicker(padText.retentionTitle, $scratchpadRetention, [
                (padText.retentionNever, .never), (padText.retentionDay, .day),
                (padText.retentionWeek, .week), (padText.retentionMonth, .month),
            ])
            Caption(padText.retentionCaption)
            SettingsToggle(padText.closeOnClickOutside, DefaultsKey.scratchpadCloseOnClickOutside,
                           changed: scratchpad.outsideClickPreferenceDidChange)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(padText.textSize)
                    Spacer()
                    Text("\(Int(ScratchpadSupport.sanitizedTextSize(scratchpadTextSize)))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $scratchpadTextSize.sanitized(ScratchpadSupport.sanitizedTextSize),
                       in: ScratchpadSupport.textSizeRange, step: 1)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(padText.backgroundOpacity)
                Slider(value: $scratchpadBackgroundOpacity.sanitized(ScratchpadSupport.sanitizedBackgroundOpacity),
                       in: ScratchpadSupport.backgroundOpacityRange, step: 0.05)
                HStack {
                    Text(padText.backgroundTranslucent)
                    Spacer()
                    Text(padText.backgroundOpaque)
                }
                .captionStyle()
            }
            ShortcutToggle(s.quickToolShortcutToggle, DefaultsKey.scratchpadShortcutEnabled, role: .scratchpad,
                           failed: scratchpad.shortcutRegistrationFailed, sync: scratchpad.syncWithPreferences)
        }
    }

    private var cleaningMode: some View {
        Section(s.cleaningMenuItem) {
            action(s.cleaningStartNow, "bubbles.and.sparkles") { CleaningModeManager.shared.activate() }
            Caption(s.cleaningPanelCaption)
            SettingsToggle(s.cleaningKeepScreenVisibleToggle, DefaultsKey.cleaningModeKeepScreenVisible,
                           caption: s.cleaningKeepScreenVisibleCaption)
        }
    }

    private func action(_ title: String, _ symbol: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Label(title, systemImage: symbol) }
    }
}
