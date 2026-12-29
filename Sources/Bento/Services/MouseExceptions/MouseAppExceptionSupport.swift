// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// The mouse and keyboard features that can be told to leave an app alone.
/// Each keeps its own list.
enum MouseExceptionScope: String, CaseIterable {
    case smoothScroll
    case linearScroll
    case scrollSpeed
    case scrollDirection
    case focusFollowsMouse
    case navigation
    case buttonShortcuts
    case middleClick
    case superKey

    /// One row for each case.
    private var row: (defaultsKey: String, feature: AppFeature) {
        switch self {
        case .smoothScroll: (DefaultsKey.smoothScrollExceptions, .smoothScroll)
        case .linearScroll: (DefaultsKey.linearScrollExceptions, .linearScroll)
        case .scrollSpeed: (DefaultsKey.scrollSpeedExceptions, .scrollSpeed)
        case .scrollDirection: (DefaultsKey.scrollInverterExceptions, .scrollInverter)
        case .focusFollowsMouse: (DefaultsKey.focusFollowsMouseExceptions, .focusFollowsMouse)
        case .navigation: (DefaultsKey.mouseNavigationExceptions, .mouseNavigation)
        case .buttonShortcuts: (DefaultsKey.mouseButtonExceptions, .mouseButtonShortcuts)
        case .middleClick: (DefaultsKey.middleClickExceptions, .middleClick)
        case .superKey: (DefaultsKey.superKeyExceptions, .superKey)
        }
    }

    var defaultsKey: String { row.defaultsKey }
    var feature: AppFeature { row.feature }
}

/// Which window answers for the app being used, and how long an answer is reused.
enum MouseAppExceptionSupport {
    struct Window: Equatable {
        let frame: CGRect
        let layer: Int
        let alpha: Double
        let processID: Int32
        let number: CGWindowID

        init(frame: CGRect, layer: Int, alpha: Double = 1, processID: Int32, number: CGWindowID = 0) {
            self.frame = frame
            self.layer = layer
            self.alpha = alpha
            self.processID = processID
            self.number = number
        }
    }

    static func windows(from descriptions: [[String: Any]]) -> [Window] {
        descriptions.compactMap { info in
            guard let raw = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (raw["X"] as? NSNumber)?.doubleValue,
                  let y = (raw["Y"] as? NSNumber)?.doubleValue,
                  let width = (raw["Width"] as? NSNumber)?.doubleValue,
                  let height = (raw["Height"] as? NSNumber)?.doubleValue,
                  let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            else { return nil }
            return Window(frame: CGRect(x: x, y: y, width: width, height: height),
                          layer: layer,
                          alpha: (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                          processID: pid,
                          number: (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0)
        }
    }

    /// Ordinary windows (0) and floating panels (3). Layers above, such as the
    /// Dock, menus and Launchpad, answer only through `pointerSurface`.
    static let appWindowLayers = 0...3

    /// How long a resolved window answers before the window server is asked again.
    static let resolveLifetime: TimeInterval = 0.5

    /// The app window under `point` that takes the event, or the frontmost one
    /// when that isn't known, skipping this app's own panels. A window tool's
    /// frame can lie on top and let everything through.
    static func pointerWindow(in windows: [Window],
                              at point: CGPoint,
                              receivingWindowID: CGWindowID? = nil,
                              ownProcessID: Int32) -> Window? {
        let candidates = windows.lazy.filter { window in
            window.alpha > 0
                && appWindowLayers.contains(window.layer)
                && window.processID != ownProcessID
                && window.frame.contains(point)
        }
        if let receivingWindowID, receivingWindowID != 0,
           let receiver = candidates.first(where: { $0.number == receivingWindowID }) {
            return receiver
        }
        return candidates.first
    }

    /// Another process's window above the app band that the window server's
    /// hit test hands the event to (a menu, a banner, Launchpad). It answers
    /// instead of the app window it covers.
    static func pointerSurface(in windows: [Window],
                               receivingWindowID: CGWindowID?,
                               ownProcessID: Int32) -> Window? {
        guard let receivingWindowID, receivingWindowID != 0 else { return nil }
        return windows.first { window in
            window.number == receivingWindowID
                && window.layer > appWindowLayers.upperBound
                && window.processID != ownProcessID
        }
    }

    static let dockBundleID = "com.apple.dock"
    /// The Dock draws Launchpad's grid, so a listed Launchpad stands for every Dock surface.
    static let launchpadBundleID = "com.apple.launchpad.launcher"

    /// What a surface answers to: its owner, plus Launchpad for the Dock.
    static func surfaceIdentities(_ ownerIdentities: [String]) -> [String] {
        ownerIdentities.contains(dockBundleID) ? ownerIdentities + [launchpadBundleID] : ownerIdentities
    }

    /// A window answers while the pointer stays inside it, "no window" only at
    /// the same spot; both expire with `resolveLifetime`.
    static func cacheHolds(region: CGRect?,
                           resolvedPoint: CGPoint,
                           resolvedAt: TimeInterval,
                           point: CGPoint,
                           now: TimeInterval) -> Bool {
        guard now >= resolvedAt, now - resolvedAt < resolveLifetime else { return false }
        guard region != nil else { return point == resolvedPoint }
        return cacheNamesWindow(region: region, point: point)
    }

    /// Whether an aged answer still names the window under the pointer.
    static func cacheNamesWindow(region: CGRect?, point: CGPoint) -> Bool {
        guard let region else { return false }
        return region.contains(point)
    }

    static func isExcepted(_ bundleID: String?, exceptions: Set<String>) -> Bool {
        guard let bundleID, !exceptions.isEmpty else { return false }
        return exceptions.contains(bundleID)
    }

    /// A program without a bundle identifier is listed by its file path,
    /// told from an identifier by the leading slash.
    static func isExecutablePathIdentity(_ identity: String) -> Bool {
        identity.hasPrefix("/")
    }

    /// Symlinks resolved, so the picked and the running spelling of a file
    /// meet. A relative path is no identity.
    static func executablePathIdentity(_ path: String?) -> String? {
        guard let path, isExecutablePathIdentity(path) else { return nil }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// The bundle identifier, or the file being run without one.
    static func identity(bundleID: String?, executablePath: @autoclosure () -> String?) -> String? {
        bundleID ?? executablePathIdentity(executablePath())
    }

    /// The bundle identifier, plus the file being run while a list names a
    /// path (a JVM shares one identifier across programs). The path is not
    /// read otherwise: this runs under the event taps.
    static func identities(bundleID: String?,
                           executablePath: @autoclosure () -> String?,
                           readsPath: Bool) -> [String] {
        var identities = bundleID.map { [$0] } ?? []
        if readsPath, let path = executablePathIdentity(executablePath()) {
            identities.append(path)
        }
        return identities
    }

    /// What a picked file is reported as once it runs. A bundle's own
    /// executable reports the bundle identifier; anything shipped deeper
    /// inside (a bundled Java runtime) reports none and stays a path.
    static func pickedIdentity(for url: URL) -> String? {
        if let bundle = Bundle(url: url) {
            return bundle.bundleIdentifier ?? executablePathIdentity(bundle.executableURL?.path)
        }
        let picked = executablePathIdentity(url.path)
        var candidate = url.deletingLastPathComponent()
        while candidate.path != "/" {
            if candidate.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
               let bundle = Bundle(url: candidate),
               executablePathIdentity(bundle.executableURL?.path) == picked {
                return bundle.bundleIdentifier ?? picked
            }
            let parent = candidate.deletingLastPathComponent()
            guard parent != candidate else { break }
            candidate = parent
        }
        return picked
    }

    static func sourceProcessID(_ rawValue: Int64) -> Int32? {
        guard rawValue > 0 else { return nil }
        return Int32(exactly: rawValue)
    }

    static func isExcepted(_ bundleIDs: [String], exceptions: Set<String>) -> Bool {
        bundleIDs.contains(where: exceptions.contains)
    }
}
