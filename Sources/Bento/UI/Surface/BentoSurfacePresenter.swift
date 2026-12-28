// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// How a Bento surface opens: as a menu bar dropdown or as a window.
enum BentoSurfaceStyle: String, CaseIterable, Identifiable {
    case dropdown, window
    var id: String { rawValue }
    var title: String { self == .dropdown ? "Dropdown" : "Window" }

    static func preferred(key: String, defaults: UserDefaults = .standard) -> BentoSurfaceStyle {
        BentoSurfaceStyle(rawValue: defaults.string(forKey: key) ?? "") ?? .dropdown
    }

    /// Without a visible menu bar item to anchor to, a dropdown opens as a window.
    static func resolved(_ style: BentoSurfaceStyle, anchorVisible: Bool) -> BentoSurfaceStyle {
        style == .dropdown && !anchorVisible ? .window : style
    }
}

/// What a surface's own views can do with how they are shown.
struct BentoSurfaceContext {
    var style: BentoSurfaceStyle = .window
    var visibleScreenHeight: CGFloat?
    var popOut: (() -> Void)?
    var dockBack: (() -> Void)?
    var close: (() -> Void)?
    /// Bento: settingslinks — opens this surface's own Settings page.
    var openSettings: (() -> Void)?
}

private struct BentoSurfaceContextKey: EnvironmentKey {
    static let defaultValue = BentoSurfaceContext()
}

extension EnvironmentValues {
    var bentoSurface: BentoSurfaceContext {
        get { self[BentoSurfaceContextKey.self] }
        set { self[BentoSurfaceContextKey.self] = newValue }
    }
}

/// Shows one surface as a dropdown that can pop out into a window and dock
/// back. The content is rebuilt on each move, so state belongs in its model.
final class BentoSurfacePresenter: NSObject, NSPopoverDelegate, NSWindowDelegate {
    private static weak var activeDropdown: BentoSurfacePresenter?

    enum AppPanelOpening {
        case requested
        case hover
        case recovery
    }

    let id: String
    let title: String
    /// The "Open as" preference this surface follows, or nil for one that is
    /// always a dropdown.
    let styleKey: String?
    var dropdownSize: CGSize
    var windowSize: CGSize
    var minimumSize: CGSize
    /// Close on an outside click's mouse-up, so a Finder drag into it survives.
    var acceptsFileDrops = false
    /// Surfaces with a header of their own place the pop-out button there.
    var providesOwnHeader = false
    /// Bento: settingslinks — the Settings page the surface's gear opens.
    var settingsDestination: FeatureSettingsDestination?
    /// What a surface with keys of its own makes of one before the dropdown does.
    enum KeyHandling { case handled, leftToView, unhandled }
    var onKeyDown: ((NSEvent) -> KeyHandling)?

    private var content: (() -> AnyView)?
    private var onClose: (() -> Void)?
    private var popover: NSPopover?
    private var window: NSWindow?
    private weak var anchor: NSStatusBarButton?
    private var monitors: [Any] = []
    private var moving = false

    init(id: String, title: String, styleKey: String? = nil, dropdownSize: CGSize, windowSize: CGSize,
         minimumSize: CGSize? = nil) {
        self.id = id
        self.title = title
        self.styleKey = styleKey
        self.dropdownSize = dropdownSize
        self.windowSize = windowSize
        self.minimumSize = minimumSize ?? CGSize(width: min(540, windowSize.width), height: min(360, windowSize.height))
    }

    var isVisible: Bool { popover?.isShown == true || window != nil }
    var style: BentoSurfaceStyle? { popover?.isShown == true ? .dropdown : window != nil ? .window : nil }

    /// Opens the surface in its preferred style, or brings it forward.
    /// Without an `anchor` it hangs from Bento's own item.
    func show<Content: View>(anchor: NSStatusBarButton? = nil, style: BentoSurfaceStyle? = nil,
                             onClose: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.content = { AnyView(content()) }
        if let onClose { self.onClose = onClose }
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        if let popover, popover.isShown {
            popover.contentViewController?.view.window?.makeKey()
            return
        }
        let button = anchor ?? appDelegate()?.mainStatusButton
        self.anchor = button
        self.onClose = onClose
        let wanted = style ?? styleKey.map { BentoSurfaceStyle.preferred(key: $0) } ?? .dropdown
        switch BentoSurfaceStyle.resolved(wanted, anchorVisible: Self.isOnScreen(button)) {
        case .dropdown: presentDropdown(from: button!)
        case .window: presentWindow()
        }
    }

    func toggle<Content: View>(anchor: NSStatusBarButton, onClose: (() -> Void)? = nil,
                               @ViewBuilder content: @escaping () -> Content) {
        if popover?.isShown == true, self.anchor === anchor {
            close()
        } else {
            show(anchor: anchor, onClose: onClose, content: content)
        }
    }

    func close() {
        if let popover, popover.isShown { popover.close() }
        window?.close()
    }

    func popOut() {
        guard popover?.isShown == true else { return }
        moving = true
        popover?.animates = false
        popover?.close()
        teardownDropdown()
        moving = false
        presentWindow()
    }

    func dockBack() {
        guard let window else { return }
        guard let button = dockingButton else { return }
        moving = true
        window.close()
        moving = false
        presentDropdown(from: button)
    }

    private var dockingButton: NSStatusBarButton? {
        if Self.isOnScreen(anchor) { return anchor }
        let main = appDelegate()?.mainStatusButton
        return Self.isOnScreen(main) ? main : nil
    }

    // MARK: Dropdown

    private func presentDropdown(from button: NSStatusBarButton) {
        guard let content else { return }
        replaceActiveDropdown()
        anchor = button
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.hasFullSizeContent = PanelSurface.popoverHostsFullSizeContent
        popover.delegate = self
        let screen = Self.presentationScreen(for: button)
        let context = BentoSurfaceContext(style: .dropdown, visibleScreenHeight: screen?.visibleFrame.height,
                                          popOut: { [weak self] in self?.popOut() },
                                          dockBack: nil, close: { [weak self] in self?.close() },
                                          openSettings: settingsAction(closing: true))
        let host = NSHostingController(rootView: BentoDropdownChrome(title: title, showsHeader: !providesOwnHeader,
                                                                     size: dropdownSize, content: content())
            .environment(\.bentoSurface, context))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if let window = popover.contentViewController?.view.window {
            window.collectionBehavior.insert([.fullScreenAuxiliary, .canJoinAllSpaces])
            (window as? NSPanel)?.hidesOnDeactivate = false
            NSApp.activate(ignoringOtherApps: true)
            window.makeKey()
        }
        installMonitors()
    }

    private func replaceActiveDropdown() {
        if Self.activeDropdown !== self { Self.closeActiveDropdown() }
        Self.activeDropdown = self
    }

    /// Call once the host has resolved that it will show the App Panel. A
    /// dropdown ignores clicks on its anchor, so an explicit panel opening
    /// takes its place even when both hang from the same status item.
    static func willOpenAppPanel(_ opening: AppPanelOpening) {
        switch opening {
        case .requested: closeActiveDropdown()
        case .hover, .recovery: break
        }
    }

    private static func closeActiveDropdown() {
        guard let active = activeDropdown else { return }
        active.popover?.animates = false
        active.popover?.close()
    }

    private func installMonitors() {
        removeMonitors()
        let outside: NSEvent.EventTypeMask = acceptsFileDrops ? [.leftMouseUp, .rightMouseDown] : [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: outside, handler: { [weak self] _ in
            guard let self, !self.dropdownContains(NSEvent.mouseLocation) else { return }
            self.close()
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            // A modal panel the dropdown opened, like a file picker, is part of it.
            guard let self, let popover = self.popover, popover.isShown, NSApp.modalWindow == nil else { return event }
            let surface = popover.contentViewController?.view.window
            if event.type == .keyDown {
                if event.window === surface, let onKeyDown = self.onKeyDown {
                    switch onKeyDown(event) {
                    case .handled: return nil
                    case .leftToView: return event
                    case .unhandled: break
                    }
                }
                // Escape closes the dropdown, but not a sheet or menu it opened.
                if event.keyCode == 53, event.window === surface { self.close(); return nil }
                return event
            }
            // A click in another of Bento's windows, like the main panel,
            // closes the dropdown; its own item toggles it instead.
            guard let window = event.window, window !== surface, window !== self.anchor?.window,
                  window.level < .popUpMenu else { return event }
            if window.sheetParent === surface || surface?.childWindows?.contains(window) == true { return event }
            self.close()
            return event
        }) { monitors.append(local) }
    }

    private func dropdownContains(_ point: NSPoint) -> Bool {
        if let frame = popover?.contentViewController?.view.window?.frame, frame.contains(point) { return true }
        if let frame = anchor?.window?.frame, frame.insetBy(dx: -2, dy: -4).contains(point) { return true }
        return false
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func teardownDropdown() {
        if Self.activeDropdown === self { Self.activeDropdown = nil }
        removeMonitors()
        popover?.delegate = nil
        popover?.contentViewController = nil
        popover = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard !moving, let closed = notification.object as? NSPopover, closed === popover else { return }
        teardownDropdown()
        onClose?()
    }

    // MARK: Window

    private func presentWindow() {
        guard let content else { return }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: windowSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentMinSize = minimumSize
        let context = BentoSurfaceContext(style: .window, popOut: nil,
                                          dockBack: { [weak self] in self?.dockBack() },
                                          close: { [weak self] in self?.close() },
                                          openSettings: settingsAction(closing: false))
        window.contentViewController = NSHostingController(rootView: content().environment(\.bentoSurface, context))
        window.delegate = self
        window.setContentSize(windowSize)
        window.center()
        // Remembers where the person left it.
        window.setFrameAutosaveName("BentoSurface.\(id)")
        let dock = NSTitlebarAccessoryViewController()
        dock.layoutAttribute = .trailing
        // Without its own header, the gear sits in the title bar.
        let settings = providesOwnHeader ? nil : context.openSettings
        let button = NSHostingView(rootView: HStack(spacing: 0) {
            if let settings { BentoSurfaceSettingsButton(action: settings) }
            BentoDockBackButton { [weak self] in self?.dockBack() }
        })
        button.frame = NSRect(x: 0, y: 0, width: settings == nil ? 34 : 60, height: 28)
        dock.view = button
        window.addTitlebarAccessoryViewController(dock)
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// A dropdown steps aside for the Settings window; a window stays open.
    private func settingsAction(closing: Bool) -> (() -> Void)? {
        guard let destination = settingsDestination else { return nil }
        return { [weak self] in
            if closing { self?.close() }
            SettingsRouter.shared.request(destination)
            appDelegate()?.openSettingsWindow()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        window = nil
        closing.delegate = nil
        closing.contentViewController = nil
        if !moving { onClose?() }
    }

    static func presentationScreen(for button: NSStatusBarButton) -> NSScreen? {
        if let event = NSApp.currentEvent, event.window === button.window,
           [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type),
           let clicked = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
            return clicked
        }
        return button.window?.screen ?? NSScreen.withMenuBar
    }

    private static func isOnScreen(_ button: NSStatusBarButton?) -> Bool {
        guard let window = button?.window, window.isVisible, window.screen != nil else { return false }
        return StatusItemAnchorSupport.isTrustworthyStatusFrame(window.frame)
    }
}

/// The dropdown's frame: glass surface and, if needed, a slim title row.
private struct BentoDropdownChrome: View {
    let title: String
    let showsHeader: Bool
    let size: CGSize
    let content: AnyView

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                HStack(spacing: 8) {
                    Text(title).font(.headline)
                    Spacer()
                    BentoSurfaceSettingsButton()
                    BentoPopOutButton()
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 6)
            }
            content
        }
        // A zero height lets the content size the dropdown.
        .frame(width: size.width, height: size.height > 0 ? size.height : nil)
        .panelGlassSurface()
    }
}

/// Moves a dropdown into its own window.
struct BentoPopOutButton: View {
    @Environment(\.bentoSurface) private var surface

    var body: some View {
        if let popOut = surface.popOut {
            Button(action: popOut) {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Open in a Window")
            .accessibilityLabel("Open in a Window")
        }
    }
}

/// Opens the surface's own Settings page; draws nothing without one.
struct BentoSurfaceSettingsButton: View {
    var action: (() -> Void)?
    @Environment(\.bentoSurface) private var surface

    var body: some View {
        if let open = action ?? surface.openSettings {
            Button(action: open) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 26, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .accessibilityLabel("Settings")
        }
    }
}

private struct BentoDockBackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "menubar.arrow.up.rectangle")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Dock to the Menu Bar")
        .accessibilityLabel("Dock to the Menu Bar")
        .padding(.trailing, 6)
    }
}

/// The "Open as" picker each surface's settings show.
struct BentoSurfaceStylePicker: View {
    let key: String
    @AppStorage private var style: String

    init(key: String) {
        self.key = key
        _style = AppStorage(wrappedValue: BentoSurfaceStyle.dropdown.rawValue, key)
    }

    var body: some View {
        Picker("Open As", selection: $style) {
            ForEach(BentoSurfaceStyle.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .help("A dropdown hangs from the menu bar and closes when you click elsewhere; its pop-out button moves it into a window.")
    }
}
