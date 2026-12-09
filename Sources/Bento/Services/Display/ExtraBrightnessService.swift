// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Metal
import QuartzCore

/// Pushes the built-in XDR display past its regular maximum brightness by
/// using the panel's HDR headroom for everything on screen.
///
/// Mechanism: click-through overlay windows covering the screen (its two
/// halves, see `ExtraBrightnessSupport.overlayFrames`) each hold a Metal layer
/// whose compositing filter is "multiply". The layer renders a solid gray
/// above 1.0 in extended linear sRGB, so the window server multiplies every
/// pixel beneath it into the extended range the panel reserves for HDR:
/// whites get brighter, blacks stay black, contrast is preserved. Showing
/// extended range content is also exactly what makes macOS engage the
/// panel's headroom, so the overlay bootstraps itself: it starts with a
/// small boost and ramps up as the reported headroom rises.
///
/// Rendering uses public APIs; window placement uses the island's runtime-
/// resolved private Space helper, with the previous placement as a fallback.
/// macOS controls the panel: thermal or power pressure can shrink the
/// headroom at any time and the poll adapts.
/// The overlay dies with the app, so no display state can outlive a crash.
/// No windows, timers or observers exist while the feature is off.
final class ExtraBrightnessService: ObservableObject {
    static let shared = ExtraBrightnessService()

    /// A built-in display with EDR headroom exists (feature can work here).
    @Published private(set) var supported = false
    /// The boost is currently visible on the panel.
    @Published private(set) var boosting = false

    /// The multiply windows, one per `ExtraBrightnessSupport.overlayFrames`
    /// piece, and their layers in the same order.
    private var overlayWindows: [NSWindow] = []
    private var overlayLayers: [CAMetalLayer] = []
    /// A one-pixel corner window without the multiply filter.
    private var triggerWindow: NSWindow?
    private var triggerLayer: CAMetalLayer?
    /// A Space of the overlay's own (the island's helper), holding every window above.
    private var overlaySpace: NotchOverlaySpace?
    private var metalDevice: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    private var pollTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    /// While the screens sleep the compositor stops recycling drawables and nextDrawable would
    /// stall the main thread, so presents pause and a fresh render happens on wake.
    private var screensAsleep = false
    /// The factor currently on screen, moved one smoothing step per tick toward the instantaneous
    /// target (see the ramp constants in ExtraBrightnessSupport): the grant wobbles while HDR video
    /// plays and rendering it raw flashed the whole screen in visible steps.
    private var renderedFactor = 1.0
    /// Consecutive poll ticks that read no engaged headroom.
    private var disengagedTicks = 0
    /// The display the overlay was built for.
    private var overlayDisplayID: UInt32?

    private init() {}

    func syncWithPreferences() {
        refreshSupported()
        let enabled = AppFeature.extraBrightness.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.extraBrightnessEnabled)
        if enabled, supported {
            start()
        } else if enabled {
            installObserver()
            stop(preservingObservers: true)
        } else {
            stop()
        }
    }

    /// Re-applies a level change immediately instead of waiting for the poll.
    /// The slider is user feedback, so it bypasses the smoothing ramp.
    func levelDidChange() {
        guard pollTimer != nil else { return }
        renderIfNeeded(immediate: true)
    }

    // MARK: - Detection

    /// The Mac's model identifier (for example Mac16,1), the primary signal
    /// for a real XDR panel: names and headroom values from NSScreen proved
    /// unreliable across machines and macOS versions.
    private static let modelIdentifier: String? = {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }()

    /// Which sustainable boost curve this panel generation takes.
    private static let panelReference = ExtraBrightnessSupport.panelReference(model: modelIdentifier)

    private static func builtInXDRScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
                && ExtraBrightnessSupport.isSupportedPanel(
                    model: modelIdentifier,
                    localizedName: screen.localizedName,
                    potentialEDR: Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue))
        }
    }

    /// The screen the overlay was built for.
    private var overlayScreen: NSScreen? {
        guard let overlayDisplayID else { return nil }
        return NSScreen.screens.first { Self.displayID(of: $0) == overlayDisplayID }
    }

    private func refreshSupported() {
        let now = Self.builtInXDRScreen() != nil
        if supported != now { supported = now }
    }

    // MARK: - Lifecycle

    private func start() {
        guard pollTimer == nil else { return }
        guard let screen = Self.builtInXDRScreen() else { return }
        showOverlay(on: screen)
        installObserver()
        // Four presents a second: the headroom grant follows recent extended range presents and
        // macOS revokes it about a second after they stop, so this heartbeat keeps a comfortable
        // margin while costing nothing.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.renderIfNeeded()
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        renderIfNeeded()
    }

    func stop() {
        stop(preservingObservers: false)
    }

    private func stop(preservingObservers: Bool) {
        guard pollTimer != nil || !overlayWindows.isEmpty || screenObserver != nil else { return }
        pollTimer?.invalidate()
        pollTimer = nil
        if !preservingObservers { removeObserver() }
        overlayWindows.forEach { $0.orderOut(nil) }
        overlayWindows = []
        overlayLayers = []
        overlayDisplayID = nil
        triggerWindow?.orderOut(nil)
        triggerWindow = nil
        triggerLayer = nil
        overlaySpace?.close()
        overlaySpace = nil
        commandQueue = nil
        metalDevice = nil
        renderedFactor = 1.0
        disengagedTicks = 0
        if boosting { boosting = false }
    }

    private func installObserver() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
            self?.handleScreenChange()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification,
                                  object: nil, queue: .main) { [weak self] _ in
                self?.screensAsleep = true
            },
            workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                                  object: nil, queue: .main) { [weak self] _ in
                self?.screensAsleep = false
                self?.renderIfNeeded()
            },
            workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                  object: nil, queue: .main) { [weak self] _ in
                self?.handleActiveSpaceChange()
            },
        ]
    }

    private func removeObserver() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        let workspace = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers { workspace.removeObserver(observer) }
        workspaceObservers = []
        screensAsleep = false
    }

    /// The windows sit in their own Space (or, without it, on every Space), so a desktop or
    /// fullscreen change normally needs nothing beyond a fresh present.
    private func handleActiveSpaceChange() {
        guard pollTimer != nil else { return }
        guard let screen = Self.builtInXDRScreen() else {
            handleScreenChange()
            return
        }
        if !overlayWindows.isEmpty, let triggerWindow,
           ExtraBrightnessSupport.canReuseSpaceWindows(
               sameDisplay: overlayDisplayID == Self.displayID(of: screen),
               inOwnSpace: overlaySpace != nil,
               overlayOnActiveSpace: overlayWindows.allSatisfy(\.isOnActiveSpace),
               triggerOnActiveSpace: triggerWindow.isOnActiveSpace) {
            renderIfNeeded()
            return
        }
        showOverlay(on: screen)
        renderIfNeeded()
    }

    private func handleScreenChange() {
        refreshSupported()
        let enabled = AppFeature.extraBrightness.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.extraBrightnessEnabled)
        guard enabled else {
            stop()
            return
        }
        guard let screen = Self.builtInXDRScreen() else {
            // Built-in display gone (clamshell): release everything; the
            // preference stays on and a later screen change brings it back.
            stop(preservingObservers: true)
            return
        }
        guard pollTimer != nil else {
            start()
            return
        }
        // The same panel re-announces itself in storms: an EDR headroom ramp alone fires this
        // notification over a hundred times in two seconds (measured), and HDR video starting or
        // going fullscreen ramps the headroom every time.
        if !overlayWindows.isEmpty, overlayDisplayID == Self.displayID(of: screen) {
            let frames = ExtraBrightnessSupport.overlayFrames(for: screen.frame)
            if overlayWindows.map(\.frame) != frames {
                for (window, frame) in zip(overlayWindows, frames) {
                    window.setFrame(frame, display: false)
                }
                triggerWindow?.setFrame(Self.triggerFrame(on: screen), display: false)
                renderIfNeeded()
            }
        } else {
            showOverlay(on: screen)
            renderIfNeeded()
        }
    }

    private static func displayID(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private static func triggerFrame(on screen: NSScreen) -> NSRect {
        NSRect(x: screen.frame.maxX - 1, y: screen.frame.minY, width: 1, height: 1)
    }

    /// Neither window list option works for finding the blocked sheet
    /// directly: `.optionOnScreenOnly` never lists it, because failing to
    /// reach the screen while this overlay is up is the bug itself, and
    /// `.optionAll` carries dozens of stale windows AMSUIPaymentViewService
    /// leaves registered from earlier purchase attempts long after they are
    /// dismissed (confirmed live: over 60 on a machine used for nothing but
    /// this repro), so owner name alone over-matches indefinitely.
    ///
    /// SecurityAgent owns the Touch ID / password panel for admin prompts
    /// and is a real running application for as long as its panel is up, so
    /// it can be checked directly. The Mac App Store's purchase sheet has no
    /// equally clean signal, so this falls back to the one thing already
    /// confirmed to fix that case: the Store itself being frontmost.
    private static func systemAuthorizationUIIsActive() -> Bool {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.SecurityAgent").isEmpty {
            return true
        }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.AppStore"
    }

    /// The windows belong to every Space and sit out Exposé.
    private static let overlayCollectionBehavior: NSWindow.CollectionBehavior = [
        .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications,
        .canJoinAllSpaces, .stationary,
    ]

    /// Desktop and window-overview transitions composite above ordinary
    /// screen-saver windows, so the multiplier and its headroom trigger stay
    /// at the display-shield level to remain in the final picture.
    private static let overlayWindowLevel = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))

    // MARK: - Overlay

    private func showOverlay(on screen: NSScreen) {
        overlayWindows.forEach { $0.orderOut(nil) }
        overlayWindows = []
        overlayLayers = []
        triggerWindow?.orderOut(nil)
        overlaySpace?.close()
        overlaySpace = NotchOverlaySpace()

        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return }
        for frame in ExtraBrightnessSupport.overlayFrames(for: screen.frame) {
            let window = NSWindow(contentRect: frame, styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            // Above regular windows and the menu bar so the whole picture is
            // boosted evenly; it ignores clicks, so it is never in the way.
            window.level = Self.overlayWindowLevel
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            // Screenshots and recordings must show the real content, not the
            // boosted composite (the overlay would wash captures out).
            window.sharingType = .none
            window.collectionBehavior = Self.overlayCollectionBehavior

            let layer = CAMetalLayer()
            layer.device = device
            layer.pixelFormat = .rgba16Float
            layer.wantsExtendedDynamicRangeContent = true
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
            layer.isOpaque = false
            // The window server multiplies everything beneath by this layer's
            // pixels. A uniform color needs no resolution: two by two is plenty.
            layer.compositingFilter = "multiply"
            layer.drawableSize = CGSize(width: 2, height: 2)
            layer.frame = CGRect(origin: .zero, size: frame.size)

            let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
            view.wantsLayer = true
            view.layer = layer
            window.contentView = view
            overlayWindows.append(window)
            overlayLayers.append(layer)
        }

        overlayDisplayID = Self.displayID(of: screen)
        metalDevice = device
        commandQueue = queue
        // First frame before the windows show: a rebuild mid-boost must come
        // up already multiplying, never with an empty (neutral) layer.
        render(factor: renderedFactor, waitUntilScheduled: true)
        overlayWindows.forEach { overlaySpace?.add($0) }
        overlayWindows.forEach { $0.orderFrontRegardless() }
        showTrigger(on: screen, device: device, queue: queue)
    }

    /// The one-pixel plain extended range window that makes macOS engage the panel's headroom (the
    /// multiply layer alone does not).
    private func showTrigger(on screen: NSScreen, device: MTLDevice, queue: MTLCommandQueue) {
        triggerWindow?.orderOut(nil)
        triggerWindow = nil
        triggerLayer = nil

        let window = NSWindow(contentRect: Self.triggerFrame(on: screen), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.level = Self.overlayWindowLevel
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.sharingType = .none
        window.collectionBehavior = Self.overlayCollectionBehavior

        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .rgba16Float
        layer.wantsExtendedDynamicRangeContent = true
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        layer.drawableSize = CGSize(width: 1, height: 1)
        layer.frame = CGRect(x: 0, y: 0, width: 1, height: 1)

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.wantsLayer = true
        view.layer = layer
        window.contentView = view
        triggerWindow = window
        triggerLayer = layer
        presentTrigger(waitUntilScheduled: true)
        overlaySpace?.add(window)
        window.orderFrontRegardless()
    }

    /// One clear pass of the extended range pixel.
    private func presentTrigger(waitUntilScheduled: Bool = false) {
        guard let layer = triggerLayer,
              let queue = commandQueue,
              let drawable = layer.nextDrawable(),
              let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        // Comfortably in extended range so the headroom engages, but dim
        // enough that the single pixel stays unobtrusive.
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 1.8, green: 1.8, blue: 1.8, alpha: 1.0)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        if waitUntilScheduled { commands.waitUntilScheduled() }
    }

    /// Renders the multiply color for the current level and headroom, every poll tick.
    private func renderIfNeeded(immediate: Bool = false) {
        guard !screensAsleep else { return }
        guard let screen = overlayScreen, !overlayLayers.isEmpty else { return }
        // SecurityAgent's Touch ID / password panel and the Mac App Store's PassKit
        // purchase-authorization sheet (used even for free "Get" installs) both stayed permanently
        // hidden behind this overlay while it was up, regardless of window level or collection
        // behavior.
        guard !Self.systemAuthorizationUIIsActive() else {
            overlayWindows.forEach { $0.orderOut(nil) }
            triggerWindow?.orderOut(nil)
            return
        }
        for window in overlayWindows where !window.isVisible { window.orderFrontRegardless() }
        if let triggerWindow, !triggerWindow.isVisible { triggerWindow.orderFrontRegardless() }
        presentTrigger()
        let level = Double(UserDefaults.standard.integer(forKey: DefaultsKey.extraBrightnessLevel)) / 100.0
        let headroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
        let potential = Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
        let engaged = headroom > ExtraBrightnessSupport.headroomThreshold
        disengagedTicks = engaged ? 0 : disengagedTicks + 1
        let instantaneous = ExtraBrightnessSupport.renderFactor(level: level, currentEDR: headroom,
                                                                potentialEDR: potential,
                                                                reference: Self.panelReference)
        if immediate {
            renderedFactor = instantaneous
        } else {
            let target = ExtraBrightnessSupport.gracedTarget(instantaneous: instantaneous,
                                                             previous: renderedFactor,
                                                             engaged: engaged,
                                                             disengagedTicks: disengagedTicks)
            renderedFactor = ExtraBrightnessSupport.rampedFactor(previous: renderedFactor,
                                                                 target: target)
        }
        render(factor: renderedFactor)
    }

    /// One clear-only render pass per window, no shaders: each drawable is a uniform gray at
    /// `factor`, which the compositing filter multiplies with the screen.
    private func render(factor: Double, waitUntilScheduled: Bool = false) {
        let drawables = overlayLayers.compactMap { $0.nextDrawable() }
        guard !drawables.isEmpty, drawables.count == overlayLayers.count,
              let queue = commandQueue,
              let commands = queue.makeCommandBuffer() else { return }
        for drawable in drawables {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: factor, green: factor,
                                                                blue: factor, alpha: 1.0)
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.endEncoding()
            commands.present(drawable)
        }
        commands.commit()
        if waitUntilScheduled { commands.waitUntilScheduled() }
        let visible = factor > 1.001
        if boosting != visible { boosting = visible }
    }
}
