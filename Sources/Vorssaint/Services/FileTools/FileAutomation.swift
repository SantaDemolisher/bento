// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ImageIO
import UniformTypeIdentifiers

final class FileAutomation: ObservableObject {
    static let shared = FileAutomation()

    @Published private(set) var airDropStatus = ""
    private var watchTask: Task<Void, Never>?
    private var clipboardTask: Task<Void, Never>?
    private var timer: Timer?
    private var changeCount: Int?
    private var readingClipboard = false
    private static let activationKey = "fileTools.airDropActivatedAt"
    private static let optimizedType = NSPasteboard.PasteboardType("com.sachinmitra.bento.optimized-media")

    private enum Payload {
        case image(Data)
        case video(URL)
    }

    private static var clipboardEnabled: Bool {
        AppFeature.fileTools.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.fileToolsOptimizeClipboard)
    }

    static var screenshotOptimizationEnabled: Bool {
        AppFeature.fileTools.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.fileToolsOptimizeScreenshots)
    }

    func syncWithPreferences() {
        let defaults = UserDefaults.standard
        if AppFeature.fileTools.isAvailable && defaults.bool(forKey: DefaultsKey.fileToolsWatchAirDrop) {
            startWatching()
        } else {
            watchTask?.cancel()
            watchTask = nil
            defaults.removeObject(forKey: Self.activationKey)
            airDropStatus = ""
        }
        if Self.clipboardEnabled {
            guard timer == nil else { return }
            changeCount = nil
            timer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
                self?.pollClipboard()
            }
        } else {
            timer?.invalidate()
            timer = nil
            clipboardTask?.cancel()
        }
    }

    private func startWatching() {
        guard watchTask == nil else { return }
        let manager = FileManager.default
        guard let downloads = manager.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            airDropStatus = "Downloads is unavailable."
            return
        }
        let defaults = UserDefaults.standard
        let since = defaults.object(forKey: Self.activationKey) as? Date ?? Date()
        defaults.set(since, forKey: Self.activationKey)
        airDropStatus = "Checking the Downloads watch rule…"
        watchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let nextScan: UInt64
                do {
                    let result = try await BentoFileConverter.scanAirDrop(downloads, since: since)
                    self?.airDropStatus = result.status
                    nextScan = result.retry == true ? 300 : 20
                } catch is CancellationError {
                    return
                } catch {
                    self?.airDropStatus = error.localizedDescription
                    nextScan = 300
                }
                try? await Task.sleep(nanoseconds: nextScan * 1_000_000_000)
            }
        }
    }

    private func pollClipboard() {
        guard !readingClipboard, clipboardTask == nil, Self.clipboardEnabled else { return }
        readingClipboard = true
        let previous = changeCount
        GeneralPasteboardAccess.shared.async({
            let board = NSPasteboard.general
            let current = board.changeCount
            guard let previous, previous != current else { return (current, nil as Payload?) }
            let types = (board.types ?? []).map(\.rawValue)
            guard !ClipboardHistorySensitiveText.isConcealed(types),
                  !ClipboardHistorySensitiveText.isTransient(types),
                  !types.contains(Self.optimizedType.rawValue),
                  board.pasteboardItems?.count == 1 else { return (current, nil) }
            if let path = board.string(forType: .fileURL), let url = URL(string: path), url.isFileURL,
               let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .movie) {
                return (current, .video(url))
            }
            guard !types.contains(NSPasteboard.PasteboardType.string.rawValue),
                  !types.contains(NSPasteboard.PasteboardType.fileURL.rawValue),
                  !types.contains(NSPasteboard.PasteboardType.html.rawValue) else { return (current, nil) }
            for type in [.png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .tiff] {
                if let data = board.data(forType: type), data.count >= 48_000, data.count <= 96_000_000 {
                    return (current, .image(data))
                }
            }
            return (current, nil)
        }) { [weak self] count, payload in
            guard let self else { return }
            self.readingClipboard = false
            self.changeCount = count
            guard let payload, Self.clipboardEnabled else { return }
            self.optimize(payload, changeCount: count)
        }
    }

    private func optimize(_ payload: Payload, changeCount: Int) {
        clipboardTask = Task { @MainActor in
            defer { self.clipboardTask = nil }
            switch payload {
            case .image(let input):
                let optimized = await Task.detached(priority: .utility) {
                    Self.optimizedImage(input)
                }.value
                guard !Task.isCancelled, let optimized else { return }
                Self.publishToClipboard(changeCount: changeCount) {
                    $0.setData(optimized.data, forType: NSPasteboard.PasteboardType(optimized.type.identifier))
                }
            case .video(let input):
                guard let optimized = try? await Self.optimizedVideo(input) else { return }
                let folder = optimized.deletingLastPathComponent()
                guard !Task.isCancelled else { try? FileManager.default.removeItem(at: folder); return }
                Self.publishToClipboard(changeCount: changeCount, onRejected: {
                    DispatchQueue.global(qos: .utility).async {
                        try? FileManager.default.removeItem(at: folder)
                    }
                }) {
                    $0.writeObjects([optimized as NSURL])
                }
            }
        }
    }

    private static func publishToClipboard(changeCount: Int, onRejected: @escaping () -> Void = {},
                                           _ write: @escaping (NSPasteboard) -> Bool) {
        GeneralPasteboardAccess.shared.async({
            let board = NSPasteboard.general
            guard clipboardEnabled, board.changeCount == changeCount else { return false }
            board.clearContents()
            guard write(board) else { return false }
            board.declareVorssaintSource()
            board.setData(Data(), forType: optimizedType)
            return true
        }) { success in
            if success {
                QuickToolHUD.show(icon: "arrow.down.right.and.arrow.up.left", message: "Copied media optimized")
            } else {
                onRejected()
            }
        }
    }

    private static func optimizedImage(_ data: Data) -> (data: Data, type: UTType)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 24_000_000 / height,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height),
              ] as CFDictionary) else { return nil }
        let type: UTType = ScreenshotImageFile.hasTransparency(image) ? .png : .jpeg
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary : nil
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination), buffer.length < data.count else { return nil }
        return (buffer as Data, type)
    }

    private static func optimizedVideo(_ input: URL) async throws -> URL? {
        let manager = FileManager.default
        let values = try input.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 100_000,
              let caches = manager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let cache = caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Bento")
            .appendingPathComponent("Optimized Media", isDirectory: true)
        try manager.createDirectory(at: cache, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        for item in (try? manager.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let creation = try? item.resourceValues(forKeys: [.creationDateKey]).creationDate, creation < cutoff {
                try? manager.removeItem(at: item)
            }
        }
        let folder = try FileArchive.staging(in: cache)
        let output = folder.appendingPathComponent(input.deletingPathExtension().lastPathComponent + " (optimized).mp4")
        var keep = false
        defer { if !keep { try? manager.removeItem(at: folder) } }
        try await BentoFileConverter.optimizeVideo(input, to: output)
        let outputSize = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard outputSize > 0, outputSize < size else { return nil }
        if let quarantine = FileToolAttributes.read("com.apple.quarantine", from: input) {
            try FileToolAttributes.write(quarantine, name: "com.apple.quarantine", to: output)
        }
        keep = true
        return output
    }
}
