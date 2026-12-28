// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Production click-elsewhere routing with controlled state, never posted input.
enum NotchClickElsewhereTests {
    enum NSEvent { static var mouseLocation = CGPoint.zero }
    final class AppDelegate {
        var overStatusItem = false
        func isOverStatusItem(_ point: CGPoint) -> Bool { overStatusItem }
    }
    enum NSApp {
        static var delegate: Any? = AppDelegate()
        static let modalWindow: NSWindow? = nil
    }
    static var statusItem: AppDelegate? { NSApp.delegate as? AppDelegate }
    enum AssistiveKeyboard {
        static var active = false
        static func ownsCocoaPoint(_ point: CGPoint) -> Bool { active }
    }
    enum TextInputWindows {
        static var active = false
        static func ownsCocoaPoint(_ point: CGPoint) -> Bool { active }
    }
    struct Panel { var isKeyWindow = true }
    final class Host {
        var underPointer = false
        func contains(_ point: CGPoint) -> Bool { underPointer }
    }
    final class Mirror {
        final class Model { var shown = true }
        let model = Model(), host = Host()
    }
    class State {
        var mirrors: [Int: Mirror] = [:]
        var keepsSurfaceOnClick = false, showsCapturePreview = false
        var windowHost: Host? = Host()
        var panel: Panel? = Panel()
        var collapses = 0, dismissals = 0
        lazy var captureDismiss: (() -> Void)? = { [unowned self] in self.dismissals += 1 }
        func collapse() { collapses += 1 }
    }
    enum NotchLyricsService { static let shared = (isImporting: false, ()) }
    enum WallpaperService { static let shared = (isChoosingSource: false, ()) }
    enum CameraPreviewService { static let shared = (keepsNotchPermissionPrompt: false, ()) }
    class SurfaceState {
        var pinned = false, trackingMenu = false, fileInteractionActive = false
        var panel: NSWindow?
        var expanded = true, showingAppPanel = true, showingSections = false
        var selected = NotchModule.controls
    }

    static func run(_ suite: TestSuite) {
        let surface = WorkingSurface()
        let interaction = PanelInteractionState.shared
        defer { interaction.joiningWiFi = false }
        suite.expect(!surface.keepsSurfaceOnClick, "the app panel in the island closes on a click elsewhere")
        interaction.joiningWiFi = true
        suite.expect(surface.keepsSurfaceOnClick, "fetching a Wi-Fi password from another app keeps it open")
        surface.showingAppPanel = false
        suite.expect(!surface.keepsSurfaceOnClick, "but not an island page that isn't the panel")

        func clicked(_ change: (Service) -> Void = { _ in }) -> Service {
            let service = Service()
            change(service)
            service.clickedElsewhere()
            return service
        }
        let plain = clicked()
        suite.expect(plain.collapses == 1 && plain.dismissals == 0, "a click elsewhere collapses the island")
        TextInputWindows.active = true
        suite.expect(clicked().collapses == 0, "choosing an emoji or a candidate keeps the island being typed in")
        suite.expect(clicked { $0.panel?.isKeyWindow = false }.collapses == 1, "one chosen for another app is a click elsewhere")
        TextInputWindows.active = false
        let preview = clicked { $0.showsCapturePreview = true }
        suite.expect(preview.dismissals == 1 && preview.collapses == 0,
                     "a click elsewhere hands a screenshot preview to its controller instead of collapsing")
        for keep: (Service) -> Void in [
            { $0.keepsSurfaceOnClick = true },
            { $0.keepsSurfaceOnClick = true; $0.showsCapturePreview = true },
            { $0.showsCapturePreview = true; $0.windowHost?.underPointer = true },
            { _ in statusItem?.overStatusItem = true },
            { $0.showsCapturePreview = true; AssistiveKeyboard.active = true },
        ] {
            let service = clicked(keep)
            statusItem?.overStatusItem = false
            AssistiveKeyboard.active = false
            suite.expect(service.collapses == 0 && service.dismissals == 0,
                         "pinning, menus, sheets, the island's own area, the status item and the assistive keyboard keep the island")
        }

        let mirror = Mirror()
        mirror.host.underPointer = true
        let copiedIsland = clicked { $0.showsCapturePreview = true; $0.mirrors[1] = mirror }
        suite.expect(copiedIsland.dismissals == 0 && copiedIsland.collapses == 0,
                     "clicking a visible island copy preserves the preview while it moves between displays")
        mirror.model.shown = false
        let hiddenCopy = clicked { $0.showsCapturePreview = true; $0.mirrors[1] = mirror }
        suite.expect(hiddenCopy.dismissals == 1,
                     "a hidden island copy does not block an outside click at its old position")
        mirror.model.shown = true
        mirror.host.underPointer = false
        let outsideCopy = clicked { $0.showsCapturePreview = true; $0.mirrors[1] = mirror }
        suite.expect(outsideCopy.dismissals == 1, "a click outside every visible island dismisses the preview")

        let previewController = (try? String(
            contentsOfFile: "Sources/Bento/Services/QuickTools/ScreenshotQuickPreviewController.swift",
            encoding: .utf8)) ?? ""
        let presentation = previewController.components(separatedBy: "NotchService.shared.presentCapture(")
            .dropFirst().first?.components(separatedBy: "shownInNotch = true").first ?? ""
        suite.expect(presentation.contains("dismiss: { [weak self] in self?.close() },"),
                     "a click elsewhere closes the screenshot preview")
    }
}
