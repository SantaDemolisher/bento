// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// AppKit describes a non-activating panel as a system dialog, which tiling
/// window managers track and list on whichever space is current. The shared
/// panel class is compiled here and created deferred, so no window is shown;
/// the app's source is read for panels built any other way.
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

        let hud = OverlayPanel(floating: CGRect(x: 0, y: 0, width: 20, height: 10))
        suite.expect(hud.styleMask == [.borderless, .nonactivatingPanel] && !hud.isOpaque && hud.backgroundColor == .clear
                     && !hud.hidesOnDeactivate && !hud.isReleasedWhenClosed && hud.level == .statusBar && hud.hasShadow
                     && hud.collectionBehavior == [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle],
                     "a HUD draws its own shape and stays on every space, over full-screen apps too, until it is told to go")
        let picture = OverlayPanel(floating: .zero, level: .screenSaver, shadow: false, clickable: false, spaces: .stationary)
        suite.expect(!hud.ignoresMouseEvents && picture.ignoresMouseEvents && !picture.hasShadow
                     && picture.level == .screenSaver && picture.collectionBehavior == .stationary,
                     "one that only shows something lets clicks through to what is under it")

        // HUDs, previews, pickers and the menu's positioning helper: none is a
        // document window, and each floats over other apps' windows. These few
        // have a plain panel for a reason of their own, or are real windows.
        let own: Set = ["BentoBarView", "QuitAppsPanelController", "NotchLockScreenService", "NotchWindowHost",
                        "SelectionActionsService", "LauncherBench", "OverlayPanel", "BentoSurfacePresenter",
                        "BentoUtilityWindow", "SettingsWindow", "SnapshotRenderer", "ExtraBrightnessService",
                        "DisplayModeService", "DockPreviewDragGhost", "AirPlayRouteManager"]
        let plain = #"\bNS(Panel|Window)\(\s*(contentRect|floating)|class \w+:\s*NS(Panel|Window)\b"#
        let files = FileManager.default.enumerator(at: URL(fileURLWithPath: "Sources/Bento"), includingPropertiesForKeys: nil)
        for case let file as URL in files ?? .init() where file.pathExtension == "swift" {
            guard !own.contains(file.deletingPathExtension().lastPathComponent),
                  let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            suite.expect(source.range(of: plain, options: .regularExpression) == nil,
                         "\(file.lastPathComponent) builds its floating panels as overlays, which window managers do not list")
        }
    }
}
