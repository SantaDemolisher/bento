// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Bookmarks from every browser on this Mac, read from their own files in the
/// background and kept between openings; re-read when a file changed.
final class LauncherBookmarksProvider: LauncherProvider {
    let source = CommandBarSource.bookmarks
    private(set) var searchableEntries: [CommandBarEntry] = []
    private var lastRead: Date?
    private var reading = false

    func launcherWillOpen() {
        if let lastRead, Date().timeIntervalSince(lastRead) < 300 { return }
        guard !reading else { return }
        reading = true
        let storedKeys = CommandBarService.shared.storedBrowserRowKeys
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let browsers = LauncherBrowser.all.filter(LauncherBrowserRows.isInstalled)
            let pages = LauncherBrowserData.merged(browsers.flatMap(LauncherBrowserData.bookmarks))
            let rows = LauncherBrowserRows.rows(for: pages, prefix: "bookmark.", kind: .bookmark, storedKeys: storedKeys)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                self.lastRead = Date()
                self.searchableEntries = rows
                LauncherRegistry.shared.providerDidChange()
            }
        }
    }
}

/// Browser history, the most-visited and most-recent pages first. Deep and
/// noisy, so it only joins searches of three letters or more and sits under
/// everything the Mac itself holds.
final class LauncherHistoryProvider: LauncherProvider {
    let source = CommandBarSource.history
    private(set) var searchableEntries: [CommandBarEntry] = []
    var minimumQueryLength: Int { 3 }
    private var lastRead: Date?
    private var reading = false

    func launcherWillOpen() {
        if let lastRead, Date().timeIntervalSince(lastRead) < 180 { return }
        guard !reading else { return }
        reading = true
        let storedKeys = CommandBarService.shared.storedBrowserRowKeys
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let browsers = LauncherBrowser.all.filter(LauncherBrowserRows.isInstalled)
            let now = Date().timeIntervalSince1970
            let pages = LauncherBrowserData.merged(browsers.flatMap { LauncherBrowserData.history($0) })
                .sorted { LauncherBrowserData.frecency($0, now: now) > LauncherBrowserData.frecency($1, now: now) }
            let rows = LauncherBrowserRows.rows(for: pages, prefix: "history.", kind: .history, storedKeys: storedKeys, limit: 3000)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                self.lastRead = Date()
                self.searchableEntries = rows
                LauncherRegistry.shared.providerDidChange()
            }
        }
    }
}

/// Open tabs of running browsers that already allow Bento to script them.
/// Read fresh on every opening; never prompts on its own. A browser that
/// would need consent gets one "Allow" row, and only running that row asks.
final class LauncherTabsProvider: LauncherProvider {
    let source = CommandBarSource.browserTabs
    private(set) var searchableEntries: [CommandBarEntry] = []
    private var generation = 0

    var hasContent: Bool { !searchableEntries.isEmpty }

    func launcherWillOpen() {
        generation &+= 1
        let current = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Asking what is running takes milliseconds the opening bar needs.
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            let browsers = LauncherBrowser.all.filter { $0.scriptableTabs && running.contains($0.bundleID) }
            guard !browsers.isEmpty else { return }
            var rows: [CommandBarEntry] = []
            for browser in browsers {
                switch LauncherAutomation.status(bundleID: browser.bundleID) {
                case .granted:
                    let result = AppleScriptRunner.runDetailed(LauncherBrowserData.tabsScript(browser))
                    guard result.ok else { continue }
                    rows += LauncherBrowserData.parseTabs(result.output, browser: browser)
                        .map(LauncherBrowserRows.row(for:))
                case .undetermined:
                    rows.append(LauncherBrowserRows.allowRow(browser))
                case .denied, .notDeterminable:
                    continue
                }
            }
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.searchableEntries = rows
                LauncherRegistry.shared.providerDidChange()
            }
        }
    }

    func launcherDidClose() {
        // Closed or moved tabs must not be actionable while the next scan is running.
        generation &+= 1
        searchableEntries = []
    }
}

/// Turning pages and tabs into rows.
enum LauncherBrowserRows {
    enum Kind { case bookmark, history }

    private static var appPaths: [String: String] = [:]
    private static let lock = NSLock()

    static func appPath(_ bundleID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = appPaths[bundleID] { return cached.isEmpty ? nil : cached }
        let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path ?? ""
        appPaths[bundleID] = path
        return path.isEmpty ? nil : path
    }

    static func isInstalled(_ browser: LauncherBrowser) -> Bool {
        appPath(browser.bundleID) != nil
    }

    static func icon(_ bundleID: String) -> CommandBarEntry.Icon {
        appPath(bundleID).map { .appIcon(path: $0) } ?? .symbol("globe")
    }

    static func stableID(_ url: String) -> String {
        digest(LauncherBrowserData.normalizedURL(url))
    }

    private static func digest(_ key: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(hash, radix: 36)
    }

    static func rows(for pages: [LauncherWebPage], prefix: String, kind: Kind,
                     storedKeys: Set<String>, limit: Int = .max) -> [CommandBarEntry] {
        let keys = LauncherBrowserData.identityKeys(for: pages) { storedKeys.contains(prefix + digest($0)) }
        return zip(pages, keys).prefix(limit).map { page, key in
            row(for: page, id: prefix + digest(key), kind: kind)
        }
    }

    private static func row(for page: LauncherWebPage, id: String, kind: Kind) -> CommandBarEntry {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let host = LauncherBrowserData.host(page.url)
        let url = URL(string: page.url)
        let caption = String(format: kind == .bookmark ? text.bookmarkCaptionFormat : text.historyCaptionFormat,
                             host.isEmpty ? page.browser : host)
        var row = CommandBarEntry(
            id: id,
            title: page.title,
            subtitle: caption,
            keywords: LauncherBrowserData.keywords(for: page.url) + " " + page.browser.lowercased(),
            icon: icon(page.bundleID),
            run: { _ in if let url { LauncherActions.open(url, withBundleID: page.bundleID) } })
        row.launcher = LauncherRowDetail(url: url, primaryActionTitle: text.primaryOpen,
                                         accessory: page.browser, copyText: page.url,
                                         browserBundleID: page.bundleID)
        return row
    }

    static func row(for tab: LauncherTab) -> CommandBarEntry {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let host = LauncherBrowserData.host(tab.url)
        var row = CommandBarEntry(
            id: "tab.\(tab.bundleID).\(tab.window).\(tab.index)",
            stableKey: "tab." + stableID(tab.url),
            title: tab.title,
            subtitle: String(format: text.tabCaptionFormat, host.isEmpty ? tab.browser : host),
            keywords: LauncherBrowserData.keywords(for: tab.url) + " tab " + tab.browser.lowercased(),
            icon: icon(tab.bundleID),
            // Window and tab numbers are reused, so habits stay with the page.
            countsUsage: false,
            run: { _ in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = AppleScriptRunner.runDetailed(LauncherBrowserData.switchScript(tab))
                    if !result.ok, let url = URL(string: tab.url) {
                        DispatchQueue.main.async { LauncherActions.open(url, withBundleID: tab.bundleID) }
                    }
                }
            })
        row.launcher = LauncherRowDetail(url: URL(string: tab.url), primaryActionTitle: text.primarySwitch,
                                         accessory: tab.browser, copyText: tab.url,
                                         browserBundleID: tab.bundleID)
        return row
    }

    static func allowRow(_ browser: LauncherBrowser) -> CommandBarEntry {
        let text = FeatureStrings.launcher(L10n.shared.language)
        return CommandBarEntry(
            id: "tab.allow.\(browser.bundleID)",
            title: String(format: text.allowTabsFormat, browser.name),
            subtitle: text.allowTabsCaption,
            keywords: "tabs permission automation " + browser.name.lowercased(),
            icon: icon(browser.bundleID),
            trouble: .needsPermission,
            countsUsage: false,
            run: { _ in
                DispatchQueue.global(qos: .userInitiated).async {
                    AppleScriptRunner.consentToAutomate(bundleID: browser.bundleID)
                }
            })
    }
}

/// Whether Bento may already script an app, without ever prompting.
enum LauncherAutomation {
    static func status(bundleID: String) -> Permissions.AutomationStatus {
        var descriptor = AEAddressDesc()
        let created = bundleID.withCString { pointer in
            AECreateDesc(typeApplicationBundleID, pointer, bundleID.utf8.count, &descriptor)
        }
        guard created == noErr else { return .notDeterminable }
        defer { AEDisposeDesc(&descriptor) }
        switch AEDeterminePermissionToAutomateTarget(&descriptor, typeWildCard, typeWildCard, false) {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .undetermined
        default: return .notDeterminable
        }
    }
}
