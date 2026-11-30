// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics

@MainActor
final class DisplayModeService: ObservableObject {
    static let shared = DisplayModeService()

    struct Preview: Identifiable {
        let id = UUID()
        let display: CGDirectDisplayID
        let identity: String
        let original: CGDisplayMode
        let selected: DisplayModeChoice
    }

    @Published private(set) var preview: Preview?
    @Published private(set) var status: String?
    private var rollback: Task<Void, Never>?
    private var onKeep: (() -> Void)?
    private var observer: NSObjectProtocol?

    private init() {}

    func apply(_ choice: DisplayModeChoice, to display: CGDirectDisplayID,
               onKeep: (() -> Void)? = nil) {
        guard preview == nil, CGDisplayIsActive(display) != 0,
              AppFeature.brightness.isAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.brightnessControlEnabled),
              let identity = DisplayModeSupport.identity(display),
              let current = CGDisplayCopyDisplayMode(display),
              let mode = DisplayModeSupport.mode(choice, on: display) else {
            status = "This display mode is unavailable."
            return
        }
        status = nil
        guard DisplayModeSupport.choice(current) != choice else {
            onKeep?()
            return
        }
        let preview = Preview(display: display, identity: identity, original: current, selected: choice)
        // Apply to the session so the change is visible to all apps. Keep the
        // exact original mode for rollback if the new image is unreadable.
        guard Self.configure(mode, display: display) else {
            status = "macOS rejected this display mode."
            return
        }
        self.preview = preview
        self.onKeep = onKeep
        let center = NSWorkspace.shared.notificationCenter
        observer = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in DisplayModeService.shared.revert() }
        }
        rollback = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard self?.preview?.id == preview.id else { return }
            self?.revert()
        }
    }

    func keep() {
        guard let preview, DisplayModeSupport.identity(preview.display) == preview.identity,
              let actual = CGDisplayCopyDisplayMode(preview.display),
              DisplayModeSupport.choice(actual) == preview.selected else {
            revert()
            return
        }
        let completion = onKeep
        clearPreview()
        completion?()
    }

    func revert() {
        guard let preview else { return }
        clearPreview()
        guard DisplayModeSupport.identity(preview.display) == preview.identity,
              CGDisplayIsActive(preview.display) != 0 else { return }
        if !Self.configure(preview.original, display: preview.display) {
            status = "macOS couldn't restore the previous display mode."
        }
    }

    private func clearPreview() {
        preview = nil
        onKeep = nil
        rollback?.cancel()
        rollback = nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }

    private static func configure(_ mode: CGDisplayMode, display: CGDirectDisplayID) -> Bool {
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success, let configuration else { return false }
        guard CGConfigureDisplayWithDisplayMode(configuration, display, mode, nil) == .success else {
            CGCancelDisplayConfiguration(configuration)
            return false
        }
        return CGCompleteDisplayConfiguration(configuration, .forSession) == .success
    }
}

/// A click-through software shade for display connections that don't change
/// their hardware backlight or expose a usable gamma table.
final class DisplayShade {
    private var windows: [CGDirectDisplayID: NSWindow] = [:]

    func setBrightness(_ brightness: Double, display id: CGDirectDisplayID) {
        let opacity = DisplayModeSupport.overlayOpacity(brightness)
        guard opacity > 0, let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }) else {
            remove(id)
            return
        }
        let window = windows[id] ?? makeWindow()
        windows[id] = window
        window.setFrame(screen.frame, display: false)
        window.alphaValue = opacity
        if !window.isVisible { window.orderFrontRegardless() }
    }

    func retain(_ ids: Set<CGDirectDisplayID>) {
        for id in Array(windows.keys) where !ids.contains(id) { remove(id) }
    }

    private func remove(_ id: CGDirectDisplayID) {
        windows.removeValue(forKey: id)?.orderOut(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.backgroundColor = .black
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return window
    }
}
