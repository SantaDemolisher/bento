// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreImage.CIFilterBuiltins
import ScreenCaptureKit

/// What thumbnails ask of the system beyond `DesktopPort`. Tests swap in
/// images of their own.
struct PreviewCapturePort {
    struct ShareableWindow {
        let id: CGWindowID
        let ownerPID: pid_t?
        let title: String?
        let frame: CGRect
        let capture: (_ width: Int, _ height: Int) async -> CGImage?
    }

    /// Apps still become active with the displays off, as when a script
    /// launches one.
    var mayCapture: () -> Bool = { Permissions.shared.screenRecording && WindowPreviewProvider.screenIsInView() }
    var capture: (CGWindowID, _ waitingForOtherCaptures: Bool) async -> CGImage? = {
        await WindowPreviewProvider.captureViaWindowServer($0, waitingForOtherCaptures: $1)
    }
    var shareableWindows: () async -> [ShareableWindow]? = {
        let content = await WindowPreviewProvider.captureViaScreenCaptureKit {
            try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        }
        return content?.windows.map { window in
            ShareableWindow(id: window.windowID, ownerPID: window.owningApplication?.processID, title: window.title,
                            frame: window.frame) { width, height in
                let configuration = SCStreamConfiguration()
                configuration.width = width
                configuration.height = height
                configuration.showsCursor = false
                let filter = SCContentFilter(desktopIndependentWindow: window)
                return await WindowPreviewProvider.captureViaScreenCaptureKit {
                    try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                }
            }
        }
    }
}

/// Captures and remembers window thumbnails for the switcher and Dock previews.
final class WindowPreviewProvider {
    static let shared = WindowPreviewProvider()

    /// Longest thumbnail edge, in pixels (2x for Retina sharpness).
    private static let defaultMaxPixelSize: CGFloat = 640
    private static let cacheLimit = 48
    /// Eviction target; entries being refreshed may exceed it.
    private static let cacheByteBudget = 64 * 1024 * 1024

    private let port: PreviewCapturePort
    private var cache: [CGWindowID: (image: CGImage, lastUsed: TimeInterval)] = [:]
    private var pressureSource: DispatchSourceMemoryPressure?
    private var stopObserving: (() -> Void)?
    private let warmDelay = SwitcherDelay()
    private var warmTask: Task<Void, Never>?

    init(port: PreviewCapturePort = PreviewCapturePort()) {
        self.port = port
        // Thumbnails are pure convenience; when the system runs out of memory
        // they are the first thing this app sheds.
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .main)
        source.setEventHandler { [weak self] in self?.cache.removeAll() }
        source.resume()
        pressureSource = source
    }

    deinit {
        pressureSource?.cancel()
    }

    func cachedPreview(for windowID: CGWindowID) -> CGImage? {
        cache[windowID]?.lastUsed = ProcessInfo.processInfo.systemUptime
        return cache[windowID]?.image
    }

    /// Refreshes the thumbnails of `items`, invoking `onUpdate` on the main
    /// thread as each capture lands.
    func refreshPreviews(for items: [SwitcherItem], maxPixelSize: CGFloat, excludedAppsKey: String,
                         onUpdate: @escaping (CGWindowID, CGImage) -> Void) -> Task<Void, Never>? {
        guard mayStart(excludedAppsKey: excludedAppsKey) else { return nil }
        let targets = Self.targets(in: items)
        // Never prune to the caller's subset: Dock preview refreshes a single
        // app through this same provider, and under Stage Manager a parked
        // window cannot be recaptured — an evicted preview is gone until that
        // window becomes active again.
        pruneCache(keeping: Set(targets.map(\.id)))

        let batch = Batch(maxPixelSize: maxPixelSize, excludedAppsKey: excludedAppsKey, onUpdate: onUpdate)
        return Task(priority: .userInitiated) { [weak self] in
            // Primary path: window-server captures are full resolution and
            // cover minimized/other-Space windows.
            guard let self, let missing = await capture(targets, waitingForOtherCaptures: true, in: batch),
                  !missing.isEmpty, await mayGoOn(batch), let windows = await port.shareableWindows() else { return }
            for target in missing {
                guard await mayGoOn(batch) else { return }
                guard let window = Self.match(for: target, in: windows) else { continue }
                // Size the buffer from the window that was matched, not from the
                // listed entry: a stale or placeholder size with a different
                // shape would leave the window scaled into a corner of the
                // buffer with padding around it, which reads as a thin card.
                let hasShape = window.frame.width > 1 && window.frame.height > 1
                let size = hasShape ? window.frame.size : target.item.frame.size
                let scale = min(1, maxPixelSize / max(size.width, size.height, 1))
                if let image = await window.capture(max(1, Int((size.width * scale).rounded())),
                                                    max(1, Int((size.height * scale).rounded()))) {
                    _ = await keep(image, of: target, evenClipped: true, in: batch)
                }
            }
        }
    }

    // MARK: - Capturing

    private typealias Target = (id: CGWindowID, item: SwitcherItem)

    private struct Batch {
        let maxPixelSize: CGFloat
        let excludedAppsKey: String
        var onUpdate: (CGWindowID, CGImage) -> Void = { _, _ in }
    }

    /// Each window once, without the apps that have none.
    private static func targets(in items: [SwitcherItem]) -> [Target] {
        var seen = Set<CGWindowID>()
        return items.compactMap { item in
            item.previewWindowID.flatMap { seen.insert($0).inserted ? ($0, item) : nil }
        }
    }

    /// Captures one window after another through the window server and returns
    /// those it did not show whole, or nil when the batch has to stop.
    private func capture(_ targets: [Target], waitingForOtherCaptures: Bool, in batch: Batch) async -> [Target]? {
        var missing: [Target] = []
        for target in targets {
            guard await mayGoOn(batch) else { return nil }
            if let image = await port.capture(target.id, waitingForOtherCaptures),
               await keep(image, of: target, evenClipped: false, in: batch) { continue }
            missing.append(target)
        }
        return missing
    }

    private func mayStart(excludedAppsKey: String) -> Bool {
        port.mayCapture() && !Self.captureIsPaused(excludedAppsKey: excludedAppsKey)
    }

    @MainActor
    private func mayGoOn(_ batch: Batch) -> Bool {
        !Task.isCancelled && !Self.captureIsPaused(excludedAppsKey: batch.excludedAppsKey)
    }

    /// Stores the thumbnail of a capture, or returns false for a mere slice of
    /// the window: the window server clips a capture to the part that is inside
    /// a display, so a window hanging over a screen edge would show as a thin
    /// band.
    private func keep(_ image: CGImage, of target: Target, evenClipped: Bool, in batch: Batch) async -> Bool {
        // The session can end during a capture; the next check stops the batch.
        guard !Task.isCancelled else { return true }
        // Stage Manager renders strip-parked windows as a small sheared snapshot
        // floating on transparency, and both capture paths can return that
        // artwork instead of the window content. It is never shown tilted, and
        // only stands in for a window that has no better thumbnail.
        if let grid = SwitcherSupport.alphaGrid(of: image), SwitcherSupport.captureLooksTransformed(alphaGrid: grid) {
            if await isMissing(target.id), let upright = Self.rectifiedStripCapture(image) {
                await store(Self.bitmapCopy(upright), for: target.id, in: batch, onlyIfMissing: true)
            }
            return true
        }
        guard evenClipped || target.item.isMinimized
                || SwitcherSupport.captureCoversWindow(imageWidth: image.width, imageHeight: image.height,
                                                       windowSize: target.item.frame.size) else { return false }
        await store(Self.bitmapCopy(image, maxPixelSize: batch.maxPixelSize), for: target.id, in: batch)
        return true
    }

    @MainActor
    private func isMissing(_ id: CGWindowID) -> Bool { cache[id] == nil }

    @MainActor
    private func store(_ image: CGImage, for id: CGWindowID, in batch: Batch, onlyIfMissing: Bool = false) {
        guard !Task.isCancelled, !onlyIfMissing || cache[id] == nil else { return }
        cache[id] = (image, ProcessInfo.processInfo.systemUptime)
        batch.onUpdate(id, image)
    }

    /// The shareable window with this id, else the one of the same process
    /// with its title, its place on screen, or no sibling to confuse it with.
    private static func match(for target: Target,
                              in windows: [PreviewCapturePort.ShareableWindow]) -> PreviewCapturePort.ShareableWindow? {
        if let same = windows.first(where: { $0.id == target.id }) { return same }
        let item = target.item
        let siblings = windows.filter { $0.ownerPID == item.windowOwnerPID }
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, let titled = siblings.first(where: {
            $0.title?.trimmingCharacters(in: .whitespacesAndNewlines) == title
        }) { return titled }
        func distance(_ frame: CGRect) -> CGFloat {
            abs(frame.midX - item.frame.midX) + abs(frame.midY - item.frame.midY)
                + abs(frame.width - item.frame.width) + abs(frame.height - item.frame.height)
        }
        if let closest = siblings.min(by: { distance($0.frame) < distance($1.frame) }), distance(closest.frame) < 80 {
            return closest
        }
        return siblings.count == 1 ? siblings[0] : nil
    }

    static func screenIsInView() -> Bool {
        SwitcherSupport.screenIsInView(session: CGSessionCopyCurrentDictionary() as? [String: Any],
                                       displaysAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0)
    }

    static func captureIsPaused(excludedAppsKey: String) -> Bool {
        let excluded = Defaults.sanitizedBundleIdentifierList(
            UserDefaults.standard.stringArray(forKey: excludedAppsKey) ?? [])
        guard !excluded.isEmpty else { return false }
        let desktop = DesktopPort.current
        let front = desktop.frontmostPID().flatMap(desktop.app)
        return SwitcherSupport.shouldPausePreviewCapture(frontmostBundleIdentifier: front?.bundleIdentifier,
                                                         frontmostExecutablePath: front?.executablePath,
                                                         excludedBundleIdentifiers: excluded)
    }

    // MARK: - Window-server capture

    typealias NativeCapture = @convention(c) (DesktopPort.Connection, UnsafeMutablePointer<UInt32>, UInt32, UInt32)
        -> Unmanaged<CFArray>?

    /// Resolved at runtime so a future macOS that drops the symbol degrades to
    /// the ScreenCaptureKit path instead of failing to launch.
    private static let nativeCapture: NativeCapture? = DesktopPort.load("CGSHWCaptureWindowList")

    /// Best resolution + ignore the global clip shape, so parked, minimized and
    /// other-Space windows come back as their real, untransformed content.
    static let nativeCaptureOptions: UInt32 = (1 << 8) | (1 << 11)

    /// Shared by every preview provider, the screenshot tool and Watch.
    static let windowServerCaptures = WindowServerCaptureQueue(
        checkPermission: WindowServerCaptureQueue.screenRecordingCheck ?? {})

    /// ScreenCaptureKit captures that run on their own, like Watch's
    /// readings, take their turn with the window-server ones.
    static func captureViaScreenCaptureKit<Value>(_ operation: @escaping () async -> Value?) async -> Value? {
        await windowServerCaptures.perform(operation)
    }

    /// Paused, or stuck behind a capture that has not come back: a capture
    /// asked for now is refused, which says nothing about the window.
    static var capturesArePaused: Bool { !windowServerCaptures.acceptsCaptures }

    /// One window at the window server's full resolution.
    static func captureViaWindowServer(_ windowID: CGWindowID, waitingForOtherCaptures: Bool = true,
                                       connection: DesktopPort.Connection = DesktopPort.connection,
                                       native: NativeCapture? = nativeCapture,
                                       queue: WindowServerCaptureQueue = windowServerCaptures) async -> CGImage? {
        guard connection != 0, let native else { return nil }
        return await queue.capture(waitingForOtherCaptures: waitingForOtherCaptures) {
            var id = windowID
            guard let array = native(connection, &id, 1, nativeCaptureOptions)?.takeRetainedValue() as? [AnyObject],
                  let first = array.first, CFGetTypeID(first) == CGImage.typeID else { return nil }
            let image = unsafeDowncast(first, to: CGImage.self)
            return image.width > 1 && image.height > 1 ? image : nil
        }
    }

    // MARK: - Images

    private static let rectifyContext = CIContext()

    /// Recovers an upright preview from Stage Manager's tilted strip artwork:
    /// finds the opaque quadrilateral and reverses the perspective transform.
    private static func rectifiedStripCapture(_ image: CGImage) -> CGImage? {
        guard let alpha = SwitcherSupport.alpha(of: image, width: image.width, height: image.height),
              let corners = SwitcherSupport.opaqueQuadCorners(alpha: alpha, width: image.width, height: image.height)
        else { return nil }
        func flipped(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: CGFloat(image.height - 1) - point.y) }
        let correction = CIFilter.perspectiveCorrection()
        correction.inputImage = CIImage(cgImage: image)
        correction.topLeft = flipped(corners.topLeft)
        correction.topRight = flipped(corners.topRight)
        correction.bottomRight = flipped(corners.bottomRight)
        correction.bottomLeft = flipped(corners.bottomLeft)
        guard var output = correction.outputImage, output.extent.width > 16, output.extent.height > 16
        else { return nil }

        // The strip artwork holds ~230-320 px for a whole window; a switcher
        // tile displays around 3x that.
        let upscale = min(3, 900 / max(output.extent.width, output.extent.height))
        if upscale > 1.05 {
            let lanczos = CIFilter.lanczosScaleTransform()
            lanczos.inputImage = output
            lanczos.scale = Float(upscale)
            let sharpen = CIFilter.sharpenLuminance()
            sharpen.inputImage = lanczos.outputImage
            sharpen.sharpness = 0.5
            output = sharpen.outputImage ?? output
        }
        return rectifyContext.createCGImage(output, from: output.extent)
    }

    /// Redraws a capture into a bitmap this process owns, downscaling to
    /// `maxPixelSize` when the source is larger. Core Animation shares pixels laid out as
    /// the display's own; anything else it converts and keeps a second copy of.
    private static func bitmapCopy(_ image: CGImage,
                                   maxPixelSize: CGFloat = .greatestFiniteMagnitude) -> CGImage {
        // Some calibration profiles can only be read from, not drawn into.
        let display = CGDisplayCopyColorSpace(CGMainDisplayID())
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let scale = min(1, maxPixelSize / max(width, height, 1))
        let scaledWidth = max(1, Int(width * scale))
        let scaledHeight = max(1, Int(height * scale))
        guard let context = CGContext(data: nil,
                                      width: scaledWidth,
                                      height: scaledHeight,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: display.supportsOutput ? display : CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return image }
        context.interpolationQuality = scale < 1 ? .high : .default
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(scaledWidth), height: CGFloat(scaledHeight)))
        return context.makeImage() ?? image
    }

    // MARK: - Cache lifetime

    private func pruneCache(keeping active: Set<CGWindowID>) {
        if let windows = DesktopPort.current.windowList([.optionAll, .excludeDesktopElements], kCGNullWindowID) {
            let existing = Set(windows.compactMap { WindowServerWindow($0).id })
            cache = cache.filter { existing.contains($0.key) }
        }
        let entries = cache.mapValues { (bytes: $0.image.bytesPerRow * $0.image.height, lastUsed: $0.lastUsed) }
        for id in SwitcherSupport.previewsToDrop(entries, keeping: active, limit: Self.cacheLimit,
                                                 byteBudget: Self.cacheByteBudget) {
            cache[id] = nil
        }
    }

    // MARK: - Opportunistic warming

    /// Windows parked in the Stage Manager strip cannot be captured (every API
    /// returns the strip's tilted artwork), so the cache is warmed the moment
    /// an app becomes active — its windows are capturable right then.
    func startWarming() {
        guard stopObserving == nil else { return }
        stopObserving = DesktopPort.current.observeActivations { [weak self] in self?.scheduleWarm(pid: $0) }
        if let front = DesktopPort.current.frontmostPID() { scheduleWarm(pid: front) }
    }

    func stopWarming() {
        stopObserving?()
        stopObserving = nil
        warmDelay.cancel()
        warmTask?.cancel()
        warmTask = nil
    }

    /// Waits for the stage/space transition to settle, then captures the
    /// activated app's windows. Never prunes: warming only adds fresh entries.
    private func scheduleWarm(pid: pid_t) {
        // Only the switcher warms, so its own paused apps apply.
        let batch = Batch(maxPixelSize: Self.defaultMaxPixelSize,
                          excludedAppsKey: DefaultsKey.switcherPreviewExcludedApps)
        guard mayStart(excludedAppsKey: batch.excludedAppsKey) else { return }
        warmDelay.run(after: 0.9) { [weak self] in
            guard let self, mayStart(excludedAppsKey: batch.excludedAppsKey) else { return }
            warmTask?.cancel()
            // Both taken here, on the main queue, before the task starts.
            let snapshot = WindowEnumerator.snapshot(), desktop = DesktopPort.current
            // Detached: this closure runs on the main queue, so a plain Task
            // would inherit the main actor, and the alpha check, the Stage
            // Manager strip rectification and the downscaled copy of every
            // window below would run on the main thread after each activation.
            warmTask = Task.detached(priority: .utility) { [weak self] in
                let items = await withCheckedContinuation { continuation in
                    desktop.run(.warming) {
                        continuation.resume(returning: WindowEnumerator.listWindows(for: pid, snapshot: snapshot))
                    }
                }
                // A window the window server clipped is left out: warming only
                // ever adds good thumbnails.
                guard let self, !items.isEmpty,
                      await capture(Self.targets(in: items), waitingForOtherCaptures: false, in: batch) != nil
                else { return }
                await MainActor.run { self.pruneCache(keeping: []) }
            }
        }
    }
}
