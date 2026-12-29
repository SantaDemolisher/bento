// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// One Settings destination for every tool that starts from the screen. The
/// tool picker at the top changes the feature-specific options shown
/// below it, and the top section also carries the selected tool's own
/// shortcut where the old shared shortcut lived.
struct ScreenCaptureSettings: View {
    @ObservedObject private var router = SettingsRouter.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @State private var selectedTool = ScreenCaptureTool.screenshot
    private let text = FeatureStrings.screenshot

    var body: some View {
        let tools = ScreenCaptureTool.available()
        let current = tools.contains(selectedTool) ? selectedTool : tools.first
        Form {
            if let current {
                Section(text.screenCaptureTitle) {
                    if tools.count > 1 {
                        ScreenCaptureToolPicker(
                            tools: tools, strings: L10n.s,
                            selection: Binding(get: { current }, set: { tool in
                                guard tools.contains(tool), tool != current else { return }
                                selectedTool = tool
                                router.request(tool.settingsDestination, sidebarFeature: tool.feature)
                            }))
                    }
                    ToolShortcutRows(tool: current).id(current)
                    if AppFeature.screenshot.isAvailable || AppFeature.screenRecorder.isAvailable {
                        RecentCapturesShortcut()
                    }
                }
                switch current {
                case .screenshot, .scrolling: ScreenshotCaptureSettings(tool: current)
                case .recording: ScreenRecordingCaptureSettings()
                case .text: ScreenTextCaptureSettings()
                case .color: ColorCaptureSettings()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: showRequestedTool)
        .onChange(of: router.requestID) { _, _ in showRequestedTool() }
        // A tool that was removed gives way for good, so it does not take the
        // page back when it is installed again.
        .onChange(of: features.revision) { _, _ in
            let tools = ScreenCaptureTool.available()
            if let first = tools.first, !tools.contains(selectedTool) { selectedTool = first }
        }
    }

    private func showRequestedTool() {
        let tools = ScreenCaptureTool.available()
        let anchor = router.destination.sectionAnchor
        let requested = anchor == nil ? tools.first
            : ScreenCaptureTool.allCases.first { $0.settingsDestination.sectionAnchor == anchor }
        if let requested, tools.contains(requested) { selectedTool = requested }
    }
}

/// Capture history belongs to screenshots and recordings together, so its
/// shortcut stays visible whichever of those tools is selected.
private struct RecentCapturesShortcut: View {
    @ObservedObject private var service = RecentCaptureService.shared

    var body: some View {
        ShortcutToggle(GlobalShortcutRole.recentCaptures.title,
                       DefaultsKey.recentCapturesShortcutEnabled, role: .recentCaptures,
                       failed: service.shortcutRegistrationFailed, sync: service.syncWithPreferences)
    }
}

/// The shortcut that opens the chooser straight on one tool, shown in the
/// page's top section under the tool's own name while that tool is selected.
private struct ToolShortcutRows: View {
    let tool: ScreenCaptureTool
    @ObservedObject private var service = ScreenCaptureService.shared
    @AppStorage private var enabled: Bool

    init(tool: ScreenCaptureTool) {
        self.tool = tool
        _enabled = AppStorage(wrappedValue: false, tool.dedicatedShortcut.enabledKey)
    }

    var body: some View {
        let shortcut = tool.dedicatedShortcut
        SettingsToggle(shortcut.role.title, shortcut.enabledKey, changed: service.syncWithPreferences)
        ShortcutPreferenceRow(role: shortcut.role, isEnabled: enabled, onChange: service.syncWithPreferences)
        SettingsToggle("Show capture menu when using keyboard shortcut",
                       tool.showCaptureMenuOnShortcutKey)
            .disabled(!enabled)
        if enabled, service.toolShortcutRegistrationFailures.contains(tool) { ShortcutUnavailable() }
    }
}

struct ScreenTextCaptureSettings: View {
    @AppStorage(DefaultsKey.screenOCRTableMode) private var tableMode = false
    private let s = L10n.s

    var body: some View {
        Section(s.ocrName) {
            Button { ScreenTextService.shared.capture() } label: {
                Label(s.ocrName, systemImage: "text.viewfinder")
            }
            Caption(s.ocrCaption)
            SettingsToggle(s.ocrRemoveLineBreaksToggle, DefaultsKey.screenOCRRemoveLineBreaks).disabled(tableMode)
            Caption("Removes line breaks so copied text pastes as one paragraph.")
            SettingsToggle(s.ocrQRToggle, DefaultsKey.screenOCRDetectQRCodes, caption: s.ocrQRCaption)
            SettingsToggle("Copy Tables as Tab-Separated Text", DefaultsKey.screenOCRTableMode,
                           caption: "Select just the table. Paste the result into a spreadsheet or text editor.")
            NeededPermission(.screenRecording, in: .row)
        }
        .settingsFormSectionAnchor(.screenOCR)
    }
}

private struct ColorCaptureSettings: View {
    @AppStorage(DefaultsKey.colorPickerFormat) private var format = "hex"
    private let s = L10n.s

    var body: some View {
        Section(s.colorPickerName) {
            Button { ColorSamplerService.shared.pick() } label: {
                Label("Pick color", systemImage: "eyedropper")
            }
            Caption(s.colorPickerCaption)
            ChoicePicker(s.colorPickerFormatLabel, $format, ColorCopyFormat.allCases.map { ($0.label, $0.rawValue) })
                .pickerStyle(.segmented)
            if format == ColorCopyFormat.hex.rawValue {
                SettingsToggle(s.colorPickerBareHexToggle, DefaultsKey.colorPickerBareHex)
            }
        }
        .settingsFormSectionAnchor(.colorPicker)
    }
}
