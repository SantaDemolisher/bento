// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

enum UtilityPanelItem: String, PanelRowItem {
    // Case order IS the default panel order (PanelLayout.itemOrder falls back
    // to allCases). Screenshot leads in 3.1.13; existing orders that predate it
    // are migrated once without disturbing the rest of the user's layout.
    case screenshot, quickLauncher, appUpdates, cleaner, homebrew, media, clipboard, windowLayout,
         uninstaller, cleanURL, cleaning, screenOCR, colorPicker, cameraPreview, scratchpad,
         commandBar, screenRecorder, portManager, fileTools, recall, agentUsage

    static let orderKey = DefaultsKey.panelUtilityOrder
    var feature: AppFeature { saved.feature }
    var visibleKey: String { saved.visibleKey }

    private var saved: (feature: AppFeature, visibleKey: String) {
        switch self {
        case .screenshot: (.screenshot, DefaultsKey.panelUtilityScreenshot)
        case .quickLauncher: (.quickLauncher, DefaultsKey.panelUtilityQuickLauncher)
        case .appUpdates: (.appUpdates, DefaultsKey.panelUtilityAppUpdates)
        case .cleaner: (.cleaner, DefaultsKey.panelUtilityCleaner)
        case .homebrew: (.homebrew, DefaultsKey.panelUtilityHomebrew)
        case .media: (.mediaTools, DefaultsKey.panelUtilityMedia)
        case .clipboard: (.clipboardHistory, DefaultsKey.panelUtilityClipboard)
        case .windowLayout: (.windowLayout, DefaultsKey.panelUtilityWindowLayout)
        case .uninstaller: (.uninstaller, DefaultsKey.panelUtilityUninstaller)
        case .cleanURL: (.urlCleaner, DefaultsKey.panelUtilityURLCleaner)
        case .cleaning: (.cleaningMode, DefaultsKey.panelUtilityCleaning)
        case .screenOCR: (.screenOCR, DefaultsKey.panelUtilityScreenOCR)
        case .colorPicker: (.colorPicker, DefaultsKey.panelUtilityColorPicker)
        case .cameraPreview: (.cameraPreview, DefaultsKey.panelUtilityCameraPreview)
        case .scratchpad: (.scratchpad, DefaultsKey.panelUtilityScratchpad)
        case .commandBar: (.commandBar, DefaultsKey.panelUtilityCommandBar)
        case .screenRecorder: (.screenRecorder, DefaultsKey.panelUtilityScreenRecorder)
        case .portManager: (.portManager, DefaultsKey.panelUtilityPortManager)
        case .fileTools: (.fileTools, DefaultsKey.panelShowFileTools)
        case .recall: (.recall, DefaultsKey.panelShowRecall)
        case .agentUsage: (.agentUsage, DefaultsKey.panelShowAgentUsage)
        }
    }
}

struct UtilitiesSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var recorder = ScreenRecorderService.shared
    @AppStorage(DefaultsKey.clipboardHistoryEnabled) private var clipboardEnabled = false
    /// The tool shown in place of the list, which turns the panel into a work
    /// surface. Screenshot stands for the recent captures.
    @State private var openTool: UtilityPanelItem?
    @State private var dragging: UtilityPanelItem?
    var collapsible = true
    var startCleaning: () -> Void

    var body: some View {
        PanelSection(.utilities, title: l10n.s.utilitiesSection, collapsible: collapsible,
                     supportsEditing: true,
                     editButtonVisible: openTool == nil,
                     resetAction: UtilityPanelItem.resetPanelDefaults) { editing in
            switch openTool {
            case nil: PanelRowList(editing: editing, dragging: $dragging) { row($0, editing: editing) }
            case .uninstaller: PanelUninstallerView(onClose: closeTool)
            case .cleaner: PanelCleanerView(onClose: closeTool)
            case .cleanURL: PanelURLCleanerView(onClose: closeTool)
            case .homebrew: PanelHomebrewView(onClose: closeTool)
            case .media: PanelMediaView(onClose: closeTool)
            case .clipboard: PanelClipboardView(onClose: closeTool)
            case .screenshot: PanelRecentCapturesView(onClose: closeTool)
            case .windowLayout: PanelWindowLayoutView(onClose: closeTool)
            case .appUpdates: PanelAppUpdatesView(onClose: closeTool)
            case .portManager: PanelPortManagerView(onClose: closeTool)
            default: EmptyView()
            }
        }
        .background(ScrollTopReset(page: openTool?.feature.settingsDestination))
        .onChange(of: openTool) { _, tool in
            // Homebrew browsing behaves like an ordinary popover. The other
            // tools span work in apps and windows outside the panel, so clicks
            // there must not dismiss it.
            PanelInteractionState.shared.viewKeepsPopoverOpen = tool != nil && tool != .homebrew
            // Bento: settingslinks — each tool's own destination, so a page that
            // holds several tools (Clipboard, Screen Capture) opens on this one.
            PanelInteractionState.shared.hostedSettingsPage = tool?.feature.settingsDestination
        }
        .onDisappear {
            // Another section, or a metric, replacing this one takes the
            // tool off screen with it; a closed panel does not, and keeps it.
            PanelInteractionState.shared.viewKeepsPopoverOpen = false
            PanelInteractionState.shared.hostedSettingsPage = nil
        }
    }

    private func closeTool() {
        PanelInteractionState.shared.viewKeepsPopoverOpen = false
        openTool = nil
    }

    /// What a row says and opens, where that isn't its feature's name and symbol.
    private struct Tool {
        var title: String?
        let caption: String
        var symbol: String?
        var need: PanelNeed?
        var captionStaysVisible = false
        var shortcut: GlobalShortcutRole?
        var hasRecentCaptures = false
        /// What dragging the row to the menu bar puts there.
        var pin: MenuBarPin?
        /// Nil for a tool that opens inside the panel.
        var open: (() -> Void)?
    }

    private func row(_ item: UtilityPanelItem, editing: Bool) -> some View {
        let tool = tool(item)
        return UtilityActionButton(
            title: tool.title ?? item.feature.name, caption: tool.caption,
            systemImage: tool.symbol ?? item.feature.symbolName,
            visibility: editing ? item.visibility : nil, need: tool.need,
            captionStaysVisible: tool.captionStaysVisible, shortcut: tool.shortcut,
            link: tool.hasRecentCaptures
                ? PanelRowLink(title: FeatureStrings.recentCaptures(l10n.language).title,
                               systemImage: "clock.arrow.circlepath") { openTool = .screenshot }
                : nil,
            action: tool.open ?? { openTool = item })
            .menuBarPinSource(editing ? nil : tool.pin)
    }

    private func tool(_ item: UtilityPanelItem) -> Tool {
        let s = l10n.s, language = l10n.language
        switch item {
        case .homebrew: return Tool(caption: s.homebrewEnableCaption)
        case .appUpdates: return Tool(caption: FeatureStrings.appUpdates(language).panelCaption)
        case .media: return Tool(caption: s.mediaEnableCaption)
        case .clipboard:
            let text = FeatureStrings.clipboard(language)
            return Tool(caption: clipboardEnabled ? text.caption : text.disabled,
                        captionStaysVisible: !clipboardEnabled, shortcut: .clipboard)
        case .windowLayout: return Tool(caption: FeatureStrings.windowLayout(language).caption)
        case .uninstaller: return Tool(caption: s.uninstallerEnableCaption)
        case .cleaner: return Tool(caption: s.cleanerPanelCaption, symbol: "sparkle")
        case .cleanURL: return Tool(caption: s.urlCleanerEnableCaption)
        case .portManager: return Tool(caption: FeatureStrings.portManager(language).listeningCaption)
        case .cleaning:
            return Tool(caption: s.cleaningPanelCaption, symbol: "keyboard",
                        need: item.visibility.wrappedValue ? .accessibility : nil, open: startCleaning)
        case .screenOCR:
            return Tool(caption: s.ocrCaption, need: .screenRecording(), shortcut: .screenOCR,
                        open: afterPanelCloses(0.2) { ScreenTextService.shared.capture() })
        case .screenshot:
            return Tool(caption: FeatureStrings.screenshot(language).panelCaption, need: .screenRecording(),
                        shortcut: .screenshot, hasRecentCaptures: true,
                        open: afterPanelCloses(0.2) { ScreenshotService.shared.capture() })
        case .screenRecorder:
            // While a recording runs the tile becomes the way to end it, so the
            // panel never shows an action the person cannot take.
            let text = FeatureStrings.recorder(language), isRecording = recorder.isRecording
            return Tool(title: isRecording ? text.stopButton : nil,
                        caption: isRecording ? RecorderSupport.elapsedLabel(seconds: recorder.elapsedSeconds)
                            : text.panelCaption,
                        symbol: isRecording ? "stop.circle" : nil, need: .screenRecording(),
                        captionStaysVisible: isRecording, shortcut: .screenRecorder,
                        hasRecentCaptures: !isRecording,
                        open: afterPanelCloses(0.2) { ScreenRecorderService.shared.toggle() })
        case .colorPicker:
            return Tool(caption: s.colorPickerCaption, shortcut: .colorPicker,
                        open: afterPanelCloses { ColorSamplerService.shared.pick() })
        case .cameraPreview:
            let text = FeatureStrings.cameraPreview(language)
            return Tool(caption: text.panelCaption,
                        need: permissions.camera == .denied
                            ? PanelNeed(name: text.permName, button: s.permissionOpenSettings,
                                        fix: Permissions.shared.openCameraSettings)
                            : nil,
                        shortcut: .cameraPreview,
                        open: afterPanelCloses { CameraPreviewService.shared.show() })
        case .scratchpad:
            return Tool(caption: FeatureStrings.scratchpad(language).panelCaption, shortcut: .scratchpad, pin: .scratchpad,
                        open: afterPanelCloses { ScratchpadService.shared.show() })
        case .quickLauncher:
            return Tool(caption: s.launcherCaption, symbol: "square.grid.2x2", shortcut: .quickLauncher,
                        open: afterPanelCloses { QuickLauncherService.shared.show() })
        case .commandBar:
            return Tool(caption: FeatureStrings.commandBar(language).panelCaption, shortcut: .commandBar,
                        open: afterPanelCloses { CommandBarService.shared.show() })
        // Bento: aiusage — after the panel closes, so their dropdowns can take the item.
        case .agentUsage:
            return Tool(caption: "Account quotas and local usage", pin: .aiUsage(.both),
                        open: afterPanelCloses { AgentUsageDashboard.shared.show() })
        case .fileTools:
            return Tool(caption: "Convert and archive files",
                        open: afterPanelCloses { FileToolsWindow.shared.show() })
        case .recall:
            return Tool(caption: "Search your screen history", open: afterPanelCloses { RecallWindow.shared.show() })
        }
    }

    /// Closes the panel and waits for it to be gone, out of a capture's way.
    private func afterPanelCloses(_ delay: TimeInterval = 0.15,
                                  _ open: @escaping @MainActor () -> Void) -> () -> Void {
        {
            appDelegate()?.closePopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { open() }
        }
    }
}
