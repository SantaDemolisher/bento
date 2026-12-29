// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Screenshot-specific sections inside the shared screen-capture page.
struct ScreenshotCaptureSettings: View {
    let tool: ScreenCaptureTool
    @ObservedObject private var service = ScreenshotService.shared
    @AppStorage(DefaultsKey.screenshotScrollingAutoScroll) private var autoScroll = false
    @AppStorage(DefaultsKey.screenshotSaveSubfolder) private var subfolder = ""
    @AppStorage(DefaultsKey.screenshotFileNamePattern) private var namePattern = ""
    @AppStorage(DefaultsKey.screenshotFileNumberStart) private var numberStart = 1
    @AppStorage(DefaultsKey.screenshotFileNumberNext) private var nextNumber = 1
    @AppStorage(DefaultsKey.screenshotLoupeRememberZoom) private var rememberZoom = false
    @AppStorage(DefaultsKey.screenshotLoupeDefaultZoom) private var defaultZoom = 1.0
    @AppStorage(DefaultsKey.screenshotLoupeSteppedZoomByDefault) private var steppedZoom = false
    @AppStorage(DefaultsKey.screenshotDelay) private var delay = 0
    @AppStorage(DefaultsKey.screenshotDefaultAction) private var actionRaw = ""
    @AppStorage(DefaultsKey.screenshotToolOrder) private var toolOrder = ScreenshotSupport.Tool.defaultOrderStorage
    @AppStorage(DefaultsKey.screenshotToolShortcutsEnabled) private var toolShortcutsEnabled = true
    @AppStorage(DefaultsKey.screenshotCopyToClipboard) private var copies = false
    @AppStorage(DefaultsKey.screenshotAddToShelf) private var addsToShelf = false
    @AppStorage(DefaultsKey.shelfEnabled) private var shelfEnabled = false
    @AppStorage(AppFeature.shelf.availabilityKey) private var shelfAvailable = false
    @AppStorage(DefaultsKey.screenshotPreviewPosition) private var previewPosition = ""
    @AppStorage(DefaultsKey.screenshotPreviewEnabled) private var previewEnabled = true
    @AppStorage(DefaultsKey.screenshotPreviewDuration)
    private var previewDuration = ScreenshotSupport.defaultConfirmationPreviewDuration
    private let s = L10n.shared.s
    private let text = FeatureStrings.screenshot(L10n.shared.language)

    private var isScrolling: Bool { tool == .scrolling }
    private var action: ScreenshotDefaultAction { ScreenshotDefaultAction(rawValue: actionRaw) ?? .none }

    var body: some View {
        captureSection
        optionsSection
        savingSection
        ScreenshotNamingSettings()
        Section(text.toolShortcutsTitle) {
            ScreenshotToolOrderControls(orderRaw: $toolOrder, shortcutsEnabled: $toolShortcutsEnabled,
                                        showsTitle: false)
        }
    }

    private var captureSection: some View {
        Section(tool.settingsTitle(s, language: L10n.shared.language)) {
            Button { ScreenCaptureService.shared.capture(initial: tool) } label: {
                Label(isScrolling ? text.scrollingCaptureButton : text.captureButton,
                      systemImage: tool.systemImageName)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            Caption(isScrolling ? text.scrollingCaptureCaption : text.panelCaption)
            if isScrolling {
                SettingsToggle(text.scrollingAutoScrollToggle, DefaultsKey.screenshotScrollingAutoScroll,
                               caption: text.scrollingAutoScrollCaption)
                NeededPermission(.accessibility, when: autoScroll, in: .row)
            }
            ShortcutToggle(text.fullScreenShortcutTitle, DefaultsKey.screenshotFullScreenShortcutEnabled,
                           role: .screenshotFullScreen, failed: service.fullScreenShortcutRegistrationFailed,
                           sync: service.syncWithPreferences)
            ShortcutToggle(text.editLastCapture, DefaultsKey.screenshotLastCaptureShortcutEnabled,
                           role: .screenshotLastCapture, failed: service.lastCaptureShortcutRegistrationFailed,
                           sync: service.syncWithPreferences)
            ShortcutToggle(text.editClipboardImage, DefaultsKey.screenshotClipboardShortcutEnabled,
                           role: .screenshotClipboard, failed: service.clipboardShortcutRegistrationFailed,
                           sync: service.syncWithPreferences)
            NeededPermission(.screenRecording, in: .row)
        }
        .settingsFormSectionAnchor(isScrolling ? .screenshotScrolling : .screenshot)
    }

    private var optionsSection: some View {
        Section {
            if !isScrolling {
                SettingsToggle(text.freezeToggle, DefaultsKey.screenshotFreeze, caption: text.freezeCaption)
            }
            SettingsToggle(text.hideBentoWindowsToggle, DefaultsKey.screenshotHideBentoWindows)
            ChoicePicker(text.delayLabel, $delay, seconds(ScreenshotSupport.allowedDelays, zero: text.delayOff))
                .pickerStyle(.segmented)
            if !isScrolling { SettingsToggle(text.pointerToggle, DefaultsKey.screenshotIncludePointer) }
            SettingsToggle(text.lastRegionToggle, DefaultsKey.screenshotShowLastRegion)
            SettingsToggle(text.highlightWindowsToggle, DefaultsKey.screenshotHighlightWindows,
                           caption: text.highlightWindowsCaption)
            DisclosureGroup {
                SettingsToggle(text.loupeStartsOnToggle, DefaultsKey.screenshotLoupeStartsOn)
                SettingsToggle(text.loupeRememberZoomToggle, DefaultsKey.screenshotLoupeRememberZoom)
                if !rememberZoom {
                    ChoicePicker(text.loupeDefaultZoomLabel, $defaultZoom,
                                 ScreenshotSupport.captureLoupeDefaultZooms.map {
                                     ($0.formatted(.number.precision(.fractionLength(0...1))) + "×", $0)
                                 })
                }
                ChoicePicker(text.loupeWheelZoomLabel, $steppedZoom,
                             [(text.loupeZoomFast, false), (text.loupeZoomStepped, true)])
                    .pickerStyle(.segmented)
                Caption(text.loupeZoomOptionCaption)
                ChoicePicker(text.previewPositionLabel, $previewPosition, [
                    (text.previewPositionAutomatic, ScreenshotSupport.QuickPreviewPosition.automatic.rawValue),
                    (text.previewPositionTopLeft, ScreenshotSupport.QuickPreviewPosition.topLeft.rawValue),
                    (text.previewPositionTopRight, ScreenshotSupport.QuickPreviewPosition.topRight.rawValue),
                    (text.previewPositionBottomLeft, ScreenshotSupport.QuickPreviewPosition.bottomLeft.rawValue),
                    (text.previewPositionBottomRight, ScreenshotSupport.QuickPreviewPosition.bottomRight.rawValue),
                ])
                SettingsToggle(text.previewFocusToggle, DefaultsKey.screenshotPreviewTakesFocus,
                               caption: text.previewFocusCaption, together: true)
                defaultActionRow
            } label: {
                Text(FeatureStrings.recorder(L10n.shared.language).moreOptions)
            }
        }
    }

    private var defaultActionRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScreenshotDefaultActionPicker(strings: text, selection: $actionRaw)
            if action != .edit { Caption(text.defaultActionCaption) }
            if [.save, .saveAndCopy, .copy].contains(action) {
                SettingsToggle(text.confirmationPreviewToggle, DefaultsKey.screenshotPreviewEnabled)
                if previewEnabled {
                    ChoicePicker(text.confirmationPreviewDurationLabel, $previewDuration,
                                 seconds(ScreenshotSupport.confirmationPreviewDurations,
                                         zero: text.confirmationPreviewUntilDismissed))
                }
                Caption(text.confirmationPreviewCaption)
            }
        }
    }

    private var savingSection: some View {
        let shelfIsOn = shelfEnabled && shelfAvailable
        return Section {
            // The after-capture action can copy too, so the toggle reads on
            // while either one copies. Turning it off clears both. Otherwise
            // captures keep reaching the clipboard while the switch shows off.
            Toggle(text.autoCopyToggle, isOn: Binding {
                copies || action.copiesToClipboard
            } set: { isOn in
                copies = isOn
                if !isOn { actionRaw = action.withoutCopy.rawValue }
            })
            Caption(text.autoCopyCaption)
            SettingsToggle(text.copyImageOnlyToggle, DefaultsKey.screenshotCopyImageOnly,
                           caption: text.copyImageOnlyCaption)
            // Reads off while the shelf is off, since no capture reaches it
            // then. The choice itself is kept for when the shelf comes back.
            Toggle(text.addToShelfToggle, isOn: Binding { addsToShelf && shelfIsOn } set: { addsToShelf = $0 })
                .disabled(!shelfIsOn)
            Caption(text.addToShelfCaption)
            SaveFolderRow(text.folderLabel, choose: text.folderChoose, key: DefaultsKey.screenshotSaveFolder)
            VStack(alignment: .leading, spacing: 4) {
                nameField(text.subfolderLabel, $subfolder, example: subfolder.isEmpty ? nil
                          : ScreenshotSupport.expandSaveSubfolder(subfolder, date: Date()))
                Caption(text.subfolderCaption)
            }
            VStack(alignment: .leading, spacing: 4) {
                nameField(text.fileNamePatternLabel, $namePattern, example: fileNameExample)
                Caption(text.fileNamePatternCaption)
                if ScreenshotSupport.fileNamePatternUsesNumber(namePattern) { fileNumberRow }
            }
            SettingsToggle(text.downscaleToggle, DefaultsKey.screenshotDownscale, caption: text.downscaleCaption)
        }
    }

    private func nameField(_ label: String, _ value: Binding<String>, example: String?) -> some View {
        HStack {
            Text(label).lineLimit(1)
            Spacer(minLength: 12)
            if let example { Text(example).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            TextField(label, text: value).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 150)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var fileNumberRow: some View {
        HStack {
            Text(text.fileNumberStartLabel).lineLimit(1)
            NumberField($numberStart, in: 0...999_999, width: 70)
                .accessibilityLabel(text.fileNumberStartLabel)
            Stepper(text.fileNumberStartLabel, value: $numberStart, in: 0...999_999).labelsHidden()
            Button(text.fileNumberResetButton) { nextNumber = numberStart }
            Spacer()
            Text(String(format: text.fileNumberNextFormat, nextNumber)).foregroundStyle(.secondary).lineLimit(1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: numberStart) { _, start in nextNumber = start }
    }

    private var fileNameExample: String {
        let pattern = namePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        return pattern.isEmpty ? ScreenshotSupport.fileName(prefix: text.fileNamePrefix, date: Date())
            : ScreenshotSupport.expandFileNamePattern(pattern, date: Date(), number: nextNumber) + ".png"
    }

    private func seconds(_ values: [Int], zero: String) -> [(label: String, value: Int)] {
        values.map { ($0 == 0 ? zero : String(format: text.delaySecondsFormat, $0), $0) }
    }
}

struct ScreenshotDefaultActionPicker: View {
    let strings: ScreenshotFeatureStrings
    @Binding var selection: String

    var body: some View {
        ChoicePicker(strings.defaultActionLabel, $selection, [
            (strings.defaultActionNone, ScreenshotDefaultAction.none.rawValue),
            (strings.saveButton, ScreenshotDefaultAction.save.rawValue),
            (strings.defaultActionSaveAndCopy, ScreenshotDefaultAction.saveAndCopy.rawValue),
            (strings.copyButton, ScreenshotDefaultAction.copy.rawValue),
            (strings.editButton, ScreenshotDefaultAction.edit.rawValue),
        ])
    }
}
