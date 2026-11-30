// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// Runs the production Copy text, editor tracking and latest-capture storage
/// with controlled services. No native preview or editor is created.
enum ScreenshotLatestCaptureTests {
    struct PreviewCapture {
        let image: Int
    }

    final class ScreenTextService {
        static let shared = ScreenTextService()
        var copiedImages: [Int] = []
        func copyText(from image: Int) { copiedImages.append(image) }
    }

    /// Holds Copy text back while an after-capture copy is pending.
    final class ScreenshotService {
        static let shared = ScreenshotService()
        var autoCopyPending = false
        var waiting: [() -> Void] = []
        func afterAutoCopy(_ body: @escaping () -> Void) {
            if autoCopyPending { waiting.append(body) } else { body() }
        }
    }

    class PreviewState {
        var closed = false
        let capture = PreviewCapture(image: 42)
        func close() { closed = true }
    }

    enum AppFeature {
        case screenOCR
        static var ocrAvailable = true
        var isAvailable: Bool { Self.ocrAvailable }
    }

    enum ScreenshotLastCaptureStore {
        static var stored: Int?
        static func save(_ capture: Int, id: UUID) { stored = capture }
        static func clear() { stored = nil }
    }

    enum ScreenshotSelectionController {
        typealias Capture = Int
    }

    final class ScreenshotEditorController {
        let capture: Int
        var shown = false
        init(capture: Int) { self.capture = capture }
        func show() { shown = true }
    }

    enum WindowActivationPolicy {
        static var retained = 0
        static func retain() { retained += 1 }
        static func release() { retained -= 1 }
    }

    @MainActor class ServiceState {
        let defaultsName = "com.sachinmitra.bento.tests.latest-capture.\(UUID().uuidString)"
        let defaults: UserDefaults
        var latestCaptureToken = UUID()
        var editors: [ScreenshotEditorController] = []
        var autoCopyTask: Task<Void, Never>?

        init() { defaults = UserDefaults(suiteName: defaultsName)! }
        deinit {
            UserDefaults(suiteName: defaultsName)?.removePersistentDomain(forName: defaultsName)
        }
    }

    static func run(_ suite: TestSuite) {
        ScreenshotDiscardStorageTests.run(suite)
        var finished = false
        Task { @MainActor in
            await checks(suite)
            finished = true
        }
        let deadline = Date().addingTimeInterval(10)
        while !finished && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        suite.expect(finished, "latest screenshot tests finish")
    }

    @MainActor static func checks(_ suite: TestSuite) async {
        ScreenTextService.shared.copiedImages = []
        ScreenshotService.shared.autoCopyPending = true
        ScreenshotService.shared.waiting = []
        let ocr = Controller()
        ocr.copyText()
        ocr.copyText()
        suite.expect(ocr.closed && ScreenTextService.shared.copiedImages.isEmpty
                     && ScreenshotService.shared.waiting.count == 1,
                     "Copy text closes at once and waits for a pending after-capture copy")
        ScreenshotService.shared.autoCopyPending = false
        ScreenshotService.shared.waiting.forEach { $0() }
        ScreenshotService.shared.waiting = []
        suite.expect(ScreenTextService.shared.copiedImages == [ocr.capture.image],
                     "preview OCR closes once and recognizes the full-resolution capture")
        AppFeature.ocrAvailable = false
        let disabledOCR = Controller()
        disabledOCR.copyText()
        suite.expect(!disabledOCR.closed && ScreenTextService.shared.copiedImages.count == 1,
                     "a stale OCR button cannot close the preview or start work after OCR is disabled")
        AppFeature.ocrAvailable = true

        WindowActivationPolicy.retained = 0
        let editing = Service()
        editing.openEditor(with: 1)
        editing.openEditor(with: 2)
        suite.expect(editing.editors.map(\.capture) == [1, 2] && editing.editors.allSatisfy { $0.shown }
                     && WindowActivationPolicy.retained == 2,
                     "editors are tracked when shown")
        let firstEditor = editing.editors[0]
        editing.editorDidClose(firstEditor)
        editing.editorDidClose(firstEditor)
        suite.expect(editing.editors.map(\.capture) == [2] && WindowActivationPolicy.retained == 1,
                     "duplicate close preserves the remaining editor")

        // The capture is kept for the shortcut that edits it, and only then.
        let retention = Service()
        ScreenshotLastCaptureStore.stored = nil
        let firstToken = retention.latestCaptureToken
        retention.beginLatestCapture(8)
        retention.syncLatestCapture(with: retention.defaults)
        suite.expect(ScreenshotLastCaptureStore.stored == nil
                     && retention.latestCaptureToken != firstToken,
                     "with edit latest screenshot off the capture becomes the latest one but is not kept")
        retention.defaults.set(true, forKey: DefaultsKey.screenshotLastCaptureShortcutEnabled)
        retention.beginLatestCapture(9)
        retention.syncLatestCapture(with: retention.defaults)
        suite.expect(ScreenshotLastCaptureStore.stored == 9,
                     "edit latest screenshot keeps the latest capture")
        retention.defaults.set(false, forKey: DefaultsKey.screenshotLastCaptureShortcutEnabled)
        retention.syncLatestCapture(with: retention.defaults)
        suite.expect(ScreenshotLastCaptureStore.stored == nil,
                     "turning edit latest screenshot off clears the kept capture")
        // Settings saved by a version that still had temporary links.
        retention.defaults.set(true, forKey: "screenshotUploadShortcutEnabled")
        retention.defaults.set(true, forKey: "screenshotSharingEnabled")
        retention.beginLatestCapture(10)
        suite.expect(ScreenshotLastCaptureStore.stored == nil,
                     "the removed upload shortcut no longer keeps a capture")

        // A preview's Copy text waits for the after-capture copy, so the
        // capture lands first and the text, when there is any, replaces it.
        let copying = Service()
        var recognitions = 0
        copying.afterAutoCopy { recognitions += 1 }
        suite.expect(recognitions == 1, "with no after-capture copy pending, Copy text starts at once")
        var finishCopy: CheckedContinuation<Void, Never>?
        copying.autoCopyTask = Task { @MainActor in
            await withCheckedContinuation { finishCopy = $0 }
        }
        copying.afterAutoCopy { recognitions += 1 }
        let copyDeadline = Date().addingTimeInterval(2)
        while finishCopy == nil && Date() < copyDeadline { await Task.yield() }
        for _ in 0..<20 { await Task.yield() }
        suite.expect(finishCopy != nil && recognitions == 1,
                     "Copy text waits while the after-capture copy is still being prepared")
        finishCopy?.resume()
        while recognitions == 1 && Date() < copyDeadline { await Task.yield() }
        suite.expect(recognitions == 2, "Copy text starts once the after-capture copy is in")
    }
}


enum ScreenshotDiscardStorageTests {
    enum ScreenshotSelectionController {
        struct Capture {
            let image: CGImage
            let scale: CGFloat
            let anchorRect: CGRect
        }
    }

    static func run(_ suite: TestSuite) {
        let manager = FileManager.default
        let root = manager.temporaryDirectory
            .appendingPathComponent("bento-discard-\(UUID().uuidString)", isDirectory: true)
        let latestURL = root.appendingPathComponent("LatestScreenshot.png")
        ScreenshotLastCaptureStore.fileURL = latestURL
        defer { try? manager.removeItem(at: root) }

        guard let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                      bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let image = context.makeImage()
        else {
            suite.expect(false, "the fixture produces a pixel image without capturing the screen")
            return
        }
        let capture = ScreenshotSelectionController.Capture(image: image, scale: 2, anchorRect: .zero)
        let first = UUID()
        let newer = UUID()
        testHistoryRemoval(suite, root: root.appendingPathComponent("history"), first: first, newer: newer)
        ScreenshotLastCaptureStore.pauseWrites()
        ScreenshotLastCaptureStore.save(capture, id: first)
        ScreenshotLastCaptureStore.clear(matching: first)
        ScreenshotLastCaptureStore.resumeWrites()
        suite.expect(ScreenshotLastCaptureStore.load() == nil && !manager.fileExists(atPath: latestURL.path),
                     "Discard prevents a pending latest-screenshot save from reappearing")

        ScreenshotLastCaptureStore.pauseWrites()
        ScreenshotLastCaptureStore.save(capture, id: first)
        ScreenshotLastCaptureStore.save(capture, id: newer)
        ScreenshotLastCaptureStore.clear(matching: first)
        ScreenshotLastCaptureStore.resumeWrites()
        suite.expect(ScreenshotLastCaptureStore.load()?.scale == 2,
                     "discarding the old ID preserves a newer screenshot whose write was pending")

        ScreenshotLastCaptureStore.forgetMemory()
        ScreenshotLastCaptureStore.clear(matching: first)
        suite.expect(manager.fileExists(atPath: latestURL.path),
                     "after a restart, an older history ID cannot remove the newer latest file")
        ScreenshotLastCaptureStore.clear(matching: newer)
        suite.expect(!manager.fileExists(atPath: latestURL.path),
                     "after a restart, the matching history ID clears the latest PNG")

        // An older screenshot is on disk while a newer one is still being saved.
        func saveOlderThenHoldNewer() {
            ScreenshotLastCaptureStore.save(capture, id: first)
            ScreenshotLastCaptureStore.pauseWrites()
            ScreenshotLastCaptureStore.resumeWrites()
            ScreenshotLastCaptureStore.pauseWrites()
            ScreenshotLastCaptureStore.save(capture, id: newer)
        }
        saveOlderThenHoldNewer()
        ScreenshotLastCaptureStore.clear(matching: newer)
        ScreenshotLastCaptureStore.resumeWrites()
        suite.expect(manager.fileExists(atPath: latestURL.path) && ScreenshotLastCaptureStore.savedID == first,
                     "discarding a screenshot that's still being saved keeps the older one's copy")

        saveOlderThenHoldNewer()
        ScreenshotLastCaptureStore.clear(matching: first)
        suite.expect(!manager.fileExists(atPath: latestURL.path) && ScreenshotLastCaptureStore.load() != nil,
                     "discarding the older screenshot removes its copy and keeps the newer one")
        ScreenshotLastCaptureStore.resumeWrites()
        suite.expect(ScreenshotLastCaptureStore.savedID == newer, "the newer screenshot is still saved")

        for order in [[first, newer], [newer, first]] {
            saveOlderThenHoldNewer()
            order.forEach { ScreenshotLastCaptureStore.clear(matching: $0) }
            ScreenshotLastCaptureStore.resumeWrites()
            suite.expect(!manager.fileExists(atPath: latestURL.path) && ScreenshotLastCaptureStore.load() == nil,
                         "discarding both screenshots, in either order, leaves no copy behind")
        }
    }

    private static func testHistoryRemoval(_ suite: TestSuite, root: URL, first: UUID, newer: UUID) {
        let store = RecentCaptureStore(directoryURL: root)
        let queue = DispatchQueue(label: "capture-history-test")
        let result = queue.sync { () -> Bool in
            guard store.loadIfNeeded() else { return false }
            do {
                for id in [first, newer] {
                    let full = "\(id.uuidString).png"
                    let thumbnail = "\(id.uuidString)-thumbnail.png"
                    for file in [full, thumbnail] {
                        try RecentCaptureStore.write(Data([1]), to: root.appendingPathComponent(file))
                    }
                    store.entries.append(RecentCaptureEntry(
                        id: id, kind: .screenshot, createdAt: Date(), screenshotName: full,
                        recordingPath: nil, thumbnailName: thumbnail, scale: 2, anchorX: nil,
                        anchorY: nil, anchorWidth: nil, anchorHeight: nil))
                }
                return store.persist()
            } catch {
                return false
            }
        }
        suite.expect(result && queue.sync { store.remove(id: first) }, "Discard removes the entry by ID")
        let reloaded = RecentCaptureStore(directoryURL: root)
        suite.expect(reloaded.loadIfNeeded() && reloaded.entries.map(\.id) == [newer],
                     "the discarded entry stays removed on reload and the newer entry remains")
        let manager = FileManager.default
        for suffix in [".png", "-thumbnail.png"] {
            suite.expect(!manager.fileExists(atPath: root.appendingPathComponent(first.uuidString + suffix).path)
                         && manager.fileExists(atPath: root.appendingPathComponent(newer.uuidString + suffix).path),
                         "Discard removes only the matching screenshots and thumbnails")
        }
    }
}
