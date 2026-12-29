// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Judging window captures and what stays in the thumbnail cache.
extension SwitcherSupport {
    /// Nobody sees a thumbnail while the displays sleep, the screen is locked
    /// or another account is on screen, and capturing then only risks the
    /// stall described on the capture queue (issue #1863).
    static func screenIsInView(session: [String: Any]?, displaysAsleep: Bool) -> Bool {
        SessionActivitySupport.isOnConsole(session)
            && !KeepAwakeAutomationSupport.isScreenLocked(sessionDictionary: session)
            && !displaysAsleep
    }

    /// A program that is not an app, such as the Java a game runs on, is
    /// listed by its path (issue #3033) and matched the way the mouse
    /// exceptions and Window Layout match it, by that path as well as by its
    /// bundle identifier.
    static func shouldPausePreviewCapture(frontmostBundleIdentifier: String?,
                                          frontmostExecutablePath: @autoclosure () -> String? = nil,
                                          excludedBundleIdentifiers: [String]) -> Bool {
        MouseAppExceptionSupport.identities(
            bundleID: frontmostBundleIdentifier,
            executablePath: frontmostExecutablePath(),
            readsPath: excludedBundleIdentifiers.contains(where: MouseAppExceptionSupport.isExecutablePathIdentity))
            .contains(where: excludedBundleIdentifiers.contains)
    }

    /// Grid resolution used to classify window captures.
    static let captureAlphaGridSize = 8

    /// Downsamples a capture into a small alpha grid for classification.
    static func alphaGrid(of image: CGImage) -> [Double]? {
        alpha(of: image, width: captureAlphaGridSize, height: captureAlphaGridSize)?.map { Double($0) / 255 }
    }

    /// The alpha of a capture drawn at a size, one byte per pixel, rows from
    /// the top.
    static func alpha(of image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] } : nil
    }

    /// Whether a window capture looks like Stage Manager's strip rendering
    /// instead of real window content.
    static func captureLooksTransformed(alphaGrid: [Double]) -> Bool {
        let gridSize = captureAlphaGridSize
        guard alphaGrid.count == gridSize * gridSize else { return false }
        let last = gridSize - 1
        let mid = gridSize / 2
        let probes = [
            (0, 0), (0, last), (last, 0), (last, last),
            (0, mid), (last, mid), (mid, 0), (mid, last),
        ]
        let transparent = probes.filter { alphaGrid[$0.0 * gridSize + $0.1] < 0.05 }.count
        return transparent >= 2
    }

    /// How far the two axes of a capture may disagree before it counts as a
    /// slice of a window instead of the whole window.
    static let captureCoverageTolerance = 0.08

    /// Whether a capture holds the whole window or only the part of it that
    /// was inside a display.
    static func captureCoversWindow(imageWidth: Int,
                                    imageHeight: Int,
                                    windowSize: CGSize) -> Bool {
        guard windowSize.width.isFinite, windowSize.height.isFinite,
              windowSize.width > 1, windowSize.height > 1
        else { return true }
        let horizontal = Double(imageWidth) / Double(windowSize.width)
        let vertical = Double(imageHeight) / Double(windowSize.height)
        guard horizontal > 0, vertical > 0 else { return true }
        return max(horizontal, vertical) / min(horizontal, vertical) <= 1 + captureCoverageTolerance
    }

    /// Corners of the opaque quadrilateral in a capture, in top-left-origin
    /// pixel coordinates.
    struct CaptureQuadCorners: Equatable {
        var topLeft: CGPoint
        var topRight: CGPoint
        var bottomRight: CGPoint
        var bottomLeft: CGPoint
    }

    /// Finds the extreme opaque pixels of a capture's alpha channel (one byte
    /// per pixel, rows from the top).
    static func opaqueQuadCorners(alpha: [UInt8],
                                  width: Int,
                                  height: Int,
                                  threshold: UInt8 = 250) -> CaptureQuadCorners? {
        guard width > 16, height > 16, alpha.count == width * height else { return nil }
        var topLeft = (score: Int.max, x: 0, y: 0)
        var topRight = (score: Int.min, x: 0, y: 0)
        var bottomRight = (score: Int.min, x: 0, y: 0)
        var bottomLeft = (score: Int.max, x: 0, y: 0)
        var opaqueCount = 0
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where alpha[row + x] >= threshold {
                opaqueCount += 1
                let sum = x + y
                let diff = x - y
                if sum < topLeft.score { topLeft = (sum, x, y) }
                if diff > topRight.score { topRight = (diff, x, y) }
                if sum > bottomRight.score { bottomRight = (sum, x, y) }
                if diff < bottomLeft.score { bottomLeft = (diff, x, y) }
            }
        }
        guard opaqueCount >= (width * height) / 10 else { return nil }
        let spanX = max(topRight.x, bottomRight.x) - min(topLeft.x, bottomLeft.x)
        let spanY = max(bottomLeft.y, bottomRight.y) - min(topLeft.y, topRight.y)
        guard spanX >= width / 2, spanY >= height / 2 else { return nil }
        return CaptureQuadCorners(topLeft: CGPoint(x: topLeft.x, y: topLeft.y),
                                  topRight: CGPoint(x: topRight.x, y: topRight.y),
                                  bottomRight: CGPoint(x: bottomRight.x, y: bottomRight.y),
                                  bottomLeft: CGPoint(x: bottomLeft.x, y: bottomLeft.y))
    }

    /// The thumbnails used longest ago, until the rest fit both the count and
    /// the bytes, never one the caller is refreshing.
    static func previewsToDrop(_ entries: [CGWindowID: (bytes: Int, lastUsed: TimeInterval)],
                               keeping active: Set<CGWindowID>, limit: Int, byteBudget: Int) -> [CGWindowID] {
        var count = entries.count
        var bytes = entries.values.reduce(0) { $0 + $1.bytes }
        let oldestFirst = entries.filter { !active.contains($0.key) }.sorted { $0.value.lastUsed < $1.value.lastUsed }
        return oldestFirst.prefix { entry in
            guard count > limit || bytes > byteBudget else { return false }
            count -= 1
            bytes -= entry.value.bytes
            return true
        }.map(\.key)
    }
}
