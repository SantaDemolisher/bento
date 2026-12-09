// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// What starts checked and what never appears. Only strong evidence plus
/// cheap rebuilds start checked.
enum CleanerPolicy {
    /// Leftovers are an educated guess.
    static let precheckLeftovers = false

    /// Every executable gone and no living owner: two independent signals.
    static let precheckLoginItems = true

    /// Logs are diagnostic text apps rewrite freely.
    static let precheckLogs = true

    /// Build products and simulator caches regenerate on the next build.
    static let precheckDeveloper = true

    /// Relative to the home folder; all rebuilt by Xcode.
    static let developerJunkPaths: [String] = [
        "/Library/Developer/Xcode/DerivedData",
        "/Library/Developer/Xcode/DocumentationCache",
        "/Library/Developer/CoreSimulator/Caches",
        "/Library/Developer/Xcode/iOS DeviceSupport",
        "/Library/Developer/Xcode/watchOS DeviceSupport",
        "/Library/Developer/Xcode/tvOS DeviceSupport",
    ]

    /// Device backups are the user's safety net.
    static let precheckDeviceBackups = false

    /// Screenshots sit in the user's own folders.
    static let precheckScreenshots = false

    /// How long a screenshot must go untouched to count as forgotten. Zero
    /// turns the search off.
    static let screenshotAgeChoices = [7, 14, 30, 60, 90]
    static let defaultScreenshotAgeDays = 30

    static func sanitizedScreenshotAgeDays(_ raw: Int) -> Int {
        raw <= 0 ? 0 : min(raw, 3650)
    }

    /// Cache folders never listed: Bento's own and entries known to break
    /// things when removed.
    private static let hiddenCachePrefixes = [
        "com.sachinmitra.bento",
        // This is another app's cache, but it holds recent captures too.
        "com.vorssaint",
        "CloudKit", "com.apple.bird",
        "com.apple.coreaudio", "com.apple.audio.", "coreaudiod",
        "com.apple.systempreferences", "com.apple.controlcenter",
        "com.apple.finder", "com.apple.dock",
        "com.apple.FontRegistry", "com.apple.ATS",
        "com.apple.akd", "com.apple.AuthKit",
        "com.paceap.", "com.native-instruments", "com.fabfilter",
        // This cache also holds installed customizations that cannot be rebuilt.
        "com.spotify.client",
    ]

    /// Caches holding downloads worth keeping: shown, never checked.
    private static let sensitiveCachePrefixes = [
        "ms-playwright",
    ]

    static func isExcludedCacheEntry(_ name: String, audioPluginIDs: Set<String> = []) -> Bool {
        let lowered = name.lowercased()
        // A localization name is not evidence of disposable data.
        if lowered.hasSuffix(".localized") { return true }
        if hiddenCachePrefixes.contains(where: { lowered.hasPrefix($0.lowercased()) }) { return true }
        // A plugin can keep its activation in a cache named for its bundle.
        // Other apps from the same vendor still have ordinary caches.
        return !audioPluginIDs.isEmpty && CleanerSupport.looksLikeBundleID(name)
            && CleanerSupport.isOwned(candidate: name, byInstalled: audioPluginIDs)
    }

    /// Plain-named caches known to be pure downloads or build junk.
    private static let safePlainNameCaches: Set<String> = [
        "homebrew", "pip", "node-gyp", "yarn", "npm", "google",
        "electron", "cypress", "typescript", "puppeteer",
    ]

    /// Apple's caches never start checked (eager rebuilds); third-party ones
    /// do unless worth keeping; plain names only when known junk.
    static func precheckCacheEntry(_ name: String, audioPluginIDs: Set<String> = []) -> Bool {
        guard !isExcludedCacheEntry(name, audioPluginIDs: audioPluginIDs) else { return false }
        let lowered = name.lowercased()
        if sensitiveCachePrefixes.contains(where: { lowered.hasPrefix($0.lowercased()) }) { return false }
        if CleanerSupport.looksLikeBundleID(name) {
            return !lowered.hasPrefix("com.apple.")
        }
        return safePlainNameCaches.contains(lowered)
    }
}
