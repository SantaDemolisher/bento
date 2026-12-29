// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// AppKit describes a non-activating panel as a system dialog, which tiling
/// window managers track and list on whichever space is current. The shared
/// panel class is compiled here and created deferred, so no window is shown;
/// each floating surface's own file is read for the class it builds.
enum OverlayPanelTests {
    static func run(_ suite: TestSuite) {
        // The Clipboard History window keeps a title bar strip to drag it by.
        for style: NSWindow.StyleMask in [[.borderless, .nonactivatingPanel],
                                          [.titled, .closable, .fullSizeContentView, .nonactivatingPanel]] {
            let overlay = OverlayPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 40),
                                       styleMask: style, backing: .buffered, defer: true)
            suite.expect(overlay.accessibilitySubrole() == .unknown,
                         "a floating overlay describes itself as an undescribed window, so window managers skip it")
            suite.expect(overlay.accessibilityRole() == .window && overlay.isAccessibilityElement(),
                         "a floating overlay stays an accessible window for assistive technology")
        }

        // HUDs, previews, pickers and the menu's positioning helper: none is a
        // document window, and each floats over other apps' windows.
        let surfaces = [
            "Sources/Bento/App/AppDelegate.swift",
            "Sources/Bento/UI/PermissionGuideOverlay.swift",
            "Sources/Bento/UI/QuitProtection/QuitProtectionHUD.swift",
            "Sources/Bento/Services/QuickTools/QuickToolHUD.swift",
            "Sources/Bento/Services/QuickTools/CaptureRegionGuide.swift",
            "Sources/Bento/Services/QuickTools/QuickLauncherService.swift",
            "Sources/Bento/Services/QuickTools/CameraPreviewService.swift",
            "Sources/Bento/Services/QuickTools/RecentCaptureService.swift",
            "Sources/Bento/Services/QuickTools/ScreenshotSelectionController.swift",
            "Sources/Bento/Services/QuickTools/ScreenshotQuickPreviewController.swift",
            "Sources/Bento/Services/QuickTools/ScreenshotPinController.swift",
            "Sources/Bento/Services/QuickTools/QRResultController.swift",
            "Sources/Bento/Services/QuickTools/ScratchpadService.swift",
            "Sources/Bento/Services/Snippets/SnippetLibraryService.swift",
            "Sources/Bento/Services/Clipboard/ClipboardHistoryService.swift",
            "Sources/Bento/Services/CommandBar/CommandBarService.swift",
            "Sources/Bento/Services/Switcher/SwitcherPanel.swift",
            "Sources/Bento/Services/RadialMenu/RadialMenuService.swift",
            "Sources/Bento/Services/RadialMenu/RadialNowPlayingService.swift",
            "Sources/Bento/Services/DockPreview/DockPreviewService.swift",
            "Sources/Bento/Services/WindowLayout/WindowLayoutService.swift",
            "Sources/Bento/Services/DiskImageInstaller/DiskImageInstallerService.swift",
            "Sources/Bento/Services/Finder/FinderCutPaste.swift",
            "Sources/Bento/Services/Display/BrightnessOSD.swift",
            "Sources/Bento/Services/CleaningMode/CleaningModeManager.swift",
            "Sources/Bento/Services/Recorder/RecorderIndicator.swift",
        ]
        for path in surfaces {
            let source = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            suite.expect(source.range(of: #"\bOverlayPanel\(contentRect|:\s*OverlayPanel\b|\bFloatingPanel\(width"#,
                                      options: .regularExpression) != nil
                         && !source.contains("NSPanel(contentRect")
                         && source.range(of: #"class \w+:\s*NSPanel\b"#, options: .regularExpression) == nil,
                         "\(path) builds its floating panels as overlays, which window managers do not list")
        }
    }
}
