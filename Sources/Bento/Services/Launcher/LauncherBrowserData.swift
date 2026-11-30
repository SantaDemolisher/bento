// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
import SQLite3

/// The browsers on this Mac whose bookmarks and history the launcher can
/// read from their own profile files, without asking the browser anything.
struct LauncherBrowser: Equatable, Hashable {
    enum Engine: Equatable, Hashable { case chromium, firefox, safari }

    let name: String
    let bundleID: String
    let engine: Engine
    /// Under ~/Library/Application Support (Chromium, Firefox) or ~/Library (Safari).
    let dataPath: String
    /// Whether its open tabs can be read over AppleScript.
    let scriptableTabs: Bool

    static let all: [LauncherBrowser] = [
        LauncherBrowser(name: "Safari", bundleID: "com.apple.Safari", engine: .safari,
                        dataPath: "Safari", scriptableTabs: true),
        LauncherBrowser(name: "Chrome", bundleID: "com.google.Chrome", engine: .chromium,
                        dataPath: "Google/Chrome", scriptableTabs: true),
        LauncherBrowser(name: "Arc", bundleID: "company.thebrowser.Browser", engine: .chromium,
                        dataPath: "Arc/User Data", scriptableTabs: true),
        LauncherBrowser(name: "Edge", bundleID: "com.microsoft.edgemac", engine: .chromium,
                        dataPath: "Microsoft Edge", scriptableTabs: true),
        LauncherBrowser(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", engine: .chromium,
                        dataPath: "Vivaldi", scriptableTabs: true),
        LauncherBrowser(name: "Brave", bundleID: "com.brave.Browser", engine: .chromium,
                        dataPath: "BraveSoftware/Brave-Browser", scriptableTabs: true),
        LauncherBrowser(name: "Zen", bundleID: "app.zen-browser.zen", engine: .firefox,
                        dataPath: "zen/Profiles", scriptableTabs: false),
        LauncherBrowser(name: "Firefox", bundleID: "org.mozilla.firefox", engine: .firefox,
                        dataPath: "Firefox/Profiles", scriptableTabs: false),
    ]
}

/// One page the person kept or visited.
struct LauncherWebPage: Equatable {
    let title: String
    let url: String
    let browser: String
    let bundleID: String
    /// Visits, for ranking history; 0 for bookmarks.
    let visits: Int
    /// Seconds since 1970 of the last visit; 0 when unknown.
    let lastVisit: Double
}

/// One open tab, addressed the way the browser's AppleScript addresses it.
struct LauncherTab: Equatable {
    let title: String
    let url: String
    let browser: String
    let bundleID: String
    let window: Int
    let index: Int
}

enum LauncherBrowserData {
    static var applicationSupport: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    /// Chromium profile folders that hold a bookmarks or history file.
    static func chromiumProfiles(_ browser: LauncherBrowser) -> [URL] {
        let root = applicationSupport.appendingPathComponent(browser.dataPath, isDirectory: true)
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return children
            .filter { $0 == "Default" || $0.hasPrefix("Profile ") }
            .sorted()
            .map { root.appendingPathComponent($0, isDirectory: true) }
    }

    static func firefoxProfiles(_ browser: LauncherBrowser) -> [URL] {
        let root = applicationSupport.appendingPathComponent(browser.dataPath, isDirectory: true)
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return children.sorted().map { root.appendingPathComponent($0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("places.sqlite").path) }
    }

    // MARK: - Bookmarks

    static func bookmarks(_ browser: LauncherBrowser) -> [LauncherWebPage] {
        switch browser.engine {
        case .chromium:
            return chromiumProfiles(browser).flatMap { profile -> [LauncherWebPage] in
                guard let data = try? Data(contentsOf: profile.appendingPathComponent("Bookmarks")) else { return [] }
                return chromiumBookmarks(data, browser: browser)
            }
        case .firefox:
            return firefoxProfiles(browser).flatMap { profile in
                query(database: profile.appendingPathComponent("places.sqlite"),
                      sql: """
                      SELECT b.title, p.url, 0, 0 FROM moz_bookmarks b JOIN moz_places p ON b.fk = p.id
                      WHERE b.type = 1 AND p.url NOT LIKE 'place:%' LIMIT 5000
                      """, browser: browser)
            }
        case .safari:
            let file = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Safari/Bookmarks.plist")
            guard let data = try? Data(contentsOf: file) else { return [] }
            return safariBookmarks(data, browser: browser)
        }
    }

    /// Every URL node of a Chromium `Bookmarks` JSON file.
    static func chromiumBookmarks(_ data: Data, browser: LauncherBrowser) -> [LauncherWebPage] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = object["roots"] as? [String: Any] else { return [] }
        var pages: [LauncherWebPage] = []
        func walk(_ node: [String: Any]) {
            if (node["type"] as? String) == "url", let url = node["url"] as? String {
                pages.append(LauncherWebPage(title: (node["name"] as? String) ?? url, url: url,
                                             browser: browser.name, bundleID: browser.bundleID,
                                             visits: 0, lastVisit: 0))
            }
            for child in (node["children"] as? [[String: Any]]) ?? [] { walk(child) }
        }
        for case let root as [String: Any] in roots.values { walk(root) }
        return pages
    }

    /// Safari keeps bookmarks in a binary property list of nested lists.
    static func safariBookmarks(_ data: Data, browser: LauncherBrowser) -> [LauncherWebPage] {
        guard let object = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [] }
        var pages: [LauncherWebPage] = []
        func walk(_ node: [String: Any]) {
            if (node["WebBookmarkType"] as? String) == "WebBookmarkTypeLeaf",
               let url = node["URLString"] as? String {
                let title = ((node["URIDictionary"] as? [String: Any])?["title"] as? String) ?? url
                pages.append(LauncherWebPage(title: title, url: url, browser: browser.name,
                                             bundleID: browser.bundleID, visits: 0, lastVisit: 0))
            }
            for child in (node["Children"] as? [[String: Any]]) ?? [] { walk(child) }
        }
        walk(object)
        return pages
    }

    // MARK: - History

    static func history(_ browser: LauncherBrowser, limit: Int = 1500) -> [LauncherWebPage] {
        switch browser.engine {
        case .chromium:
            // WebKit time: microseconds since 1601.
            return chromiumProfiles(browser).flatMap { profile in
                query(database: profile.appendingPathComponent("History"),
                      sql: """
                      SELECT title, url, visit_count, (last_visit_time / 1000000.0) - 11644473600
                      FROM urls WHERE hidden = 0 ORDER BY last_visit_time DESC LIMIT \(limit)
                      """, browser: browser)
            }
        case .firefox:
            // PRTime: microseconds since 1970.
            return firefoxProfiles(browser).flatMap { profile in
                query(database: profile.appendingPathComponent("places.sqlite"),
                      sql: """
                      SELECT title, url, visit_count, last_visit_date / 1000000.0 FROM moz_places
                      WHERE visit_count > 0 AND hidden = 0 AND url NOT LIKE 'place:%'
                      ORDER BY last_visit_date DESC LIMIT \(limit)
                      """, browser: browser)
            }
        case .safari:
            // Core Data time: seconds since 2001.
            let file = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Safari/History.db")
            return query(database: file, sql: """
                SELECT v.title, i.url, i.visit_count, MAX(v.visit_time) + 978307200
                FROM history_items i JOIN history_visits v ON v.history_item = i.id
                GROUP BY i.id ORDER BY MAX(v.visit_time) DESC LIMIT \(limit)
                """, browser: browser)
        }
    }

    /// Reads a browser's database from a private copy: the browser keeps the
    /// original locked while it runs, and a copy can never disturb it.
    static func query(database: URL, sql: String, browser: LauncherBrowser) -> [LauncherWebPage] {
        let manager = FileManager.default
        guard manager.isReadableFile(atPath: database.path) else { return [] }
        let folder = manager.temporaryDirectory
            .appendingPathComponent("bento-launcher-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: folder) }
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(database.lastPathComponent)
            try manager.copyItem(at: database, to: copy)
            for suffix in ["-wal", "-shm"] {
                let side = URL(fileURLWithPath: database.path + suffix)
                if manager.fileExists(atPath: side.path) {
                    try? manager.copyItem(at: side, to: URL(fileURLWithPath: copy.path + suffix))
                }
            }
            return rows(in: copy, sql: sql, browser: browser)
        } catch {
            return []
        }
    }

    private static func rows(in file: URL, sql: String, browser: LauncherBrowser) -> [LauncherWebPage] {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle else {
            return []
        }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        var pages: [LauncherWebPage] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            func text(_ column: Int32) -> String {
                sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
            }
            let url = text(1)
            guard url.hasPrefix("http") else { continue }
            let title = text(0)
            pages.append(LauncherWebPage(title: readableTitle(title, url: url), url: url,
                                         browser: browser.name, bundleID: browser.bundleID,
                                         visits: Int(sqlite3_column_int64(statement, 2)),
                                         lastVisit: sqlite3_column_double(statement, 3)))
        }
        return pages
    }

    // MARK: - Shaping rows

    /// One row per URL across browsers: the page visited most recently keeps
    /// its title, visits are added up.
    static func merged(_ pages: [LauncherWebPage]) -> [LauncherWebPage] {
        var order: [String] = []
        var byKey: [String: LauncherWebPage] = [:]
        for page in pages {
            let key = normalizedURL(page.url)
            if let existing = byKey[key] {
                let newer = page.lastVisit > existing.lastVisit ? page : existing
                byKey[key] = LauncherWebPage(title: newer.title, url: newer.url, browser: newer.browser,
                                             bundleID: newer.bundleID, visits: existing.visits + page.visits,
                                             lastVisit: max(existing.lastVisit, page.lastVisit))
            } else {
                order.append(key)
                byKey[key] = page
            }
        }
        return order.compactMap { byKey[$0] }
    }

    /// Frecency for history: visits that decay with age, so a page visited a
    /// lot last week outranks one opened once a year ago.
    static func frecency(_ page: LauncherWebPage, now: Double) -> Double {
        let days = max(0, (now - page.lastVisit) / 86_400)
        let recency = days < 1 ? 100.0 : days < 7 ? 70 : days < 30 ? 50 : days < 90 ? 30 : 10
        return recency * log2(Double(max(page.visits, 1)) + 1)
    }

    /// "https://www.example.com/path?x#y" → "example.com/path?x".
    static func normalizedURL(_ url: String) -> String {
        var text = url[...]
        for prefix in ["https://", "http://"] where text.prefix(prefix.count).lowercased() == prefix {
            text = text.dropFirst(prefix.count)
            break
        }
        // Only the authority's host is case-insensitive. Paths and query values
        // can name different pages, including video and document identifiers.
        let authorityEnd = text.firstIndex(where: { "/?#".contains($0) }) ?? text.endIndex
        let authority = text[..<authorityEnd]
        let hostStart = authority.lastIndex(of: "@").map { authority.index(after: $0) } ?? authority.startIndex
        var host = authority[hostStart...].lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var resource = text[authorityEnd...].prefix { $0 != "#" }
        if !resource.contains("?") {
            while resource.last == "/" { resource = resource.dropLast() }
        }
        return String(authority[..<hostStart]) + host + resource
    }

    /// Preserve existing pins and shortcuts wherever their old, case-folded URL
    /// still identifies a single page. An ambiguous old key cannot safely run either.
    static func identityKeys(for pages: [LauncherWebPage], isStored: (String) -> Bool) -> [String] {
        let normalized = pages.map { normalizedURL($0.url) }
        let legacy = normalized.map { key -> String in
            var folded = key.lowercased()
            while folded.last == "/" { folded.removeLast() }
            return folded
        }
        var seen = Set<String>()
        var ambiguous = Set<String>()
        for key in legacy where !seen.insert(key).inserted { ambiguous.insert(key) }
        return zip(normalized, legacy).map { exact, old in
            let key = "\u{0}" + exact
            // New choices always use the exact key, even before a case variant exists.
            if !ambiguous.contains(old), isStored(old), !isStored(key) { return old }
            return key
        }
    }

    /// A page without a title of its own reads as its site and path, never
    /// as a raw URL full of tracking parameters.
    static func readableTitle(_ title: String, url: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != url, !trimmed.hasPrefix("http://"), !trimmed.hasPrefix("https://") {
            return trimmed
        }
        guard let parsed = URL(string: url), let host = parsed.host else { return url }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = parsed.path == "/" ? "" : parsed.path
        let text = bare + path
        return text.count > 80 ? String(text.prefix(79)) + "…" : text
    }

    static func host(_ url: String) -> String {
        guard var host = URL(string: url)?.host else { return "" }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// The words a page also answers to: its host's name parts ("github"
    /// for github.com) and the path's words.
    static func keywords(for url: String) -> String {
        let host = host(url)
        let hostWords = host.split(separator: ".").dropLast().joined(separator: " ")
        let path = URL(string: url)?.path ?? ""
        let pieces: [Substring] = path.split(whereSeparator: { (character: Character) -> Bool in
            !character.isLetter && !character.isNumber
        })
        // Only real words: ids and hashes in a path (a channel id, a commit)
        // would otherwise answer to almost any three letters.
        let pathWords = pieces.filter { piece in
            (3...15).contains(piece.count) && piece.allSatisfy(\.isLetter)
        }.prefix(6).joined(separator: " ")
        return [host, hostWords, pathWords].filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Tabs

    /// Tab lines "window<TAB>index<TAB>url<TAB>title" from the AppleScript.
    static func parseTabs(_ output: String, browser: LauncherBrowser) -> [LauncherTab] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: Character("\t"), maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let window = Int(parts[0]), let index = Int(parts[1]) else { return nil }
            let url = String(parts[2])
            let title = String(parts[3])
            return LauncherTab(title: title.isEmpty ? url : title, url: url, browser: browser.name,
                               bundleID: browser.bundleID, window: window, index: index)
        }
    }

    static func tabsScript(_ browser: LauncherBrowser) -> String {
        let titleProperty = browser.engine == .safari ? "name" : "title"
        return """
        tell application id "\(browser.bundleID)"
            set output to ""
            set separator to character id 9
            set windowNumber to 0
            repeat with w in windows
                set windowNumber to windowNumber + 1
                set tabNumber to 0
                repeat with t in tabs of w
                    set tabNumber to tabNumber + 1
                    set output to output & windowNumber & separator & tabNumber & separator & (URL of t as text) & separator & (\(titleProperty) of t as text) & linefeed
                end repeat
            end repeat
            return output
        end tell
        """
    }

    static func switchScript(_ tab: LauncherTab) -> String {
        let select: String
        switch tab.bundleID {
        case "com.apple.Safari": select = "set current tab of w to tab n of w"
        case "company.thebrowser.Browser": select = "tell tab n of w to select"
        default: select = "set active tab index of w to n"
        }
        let raiseWindow = tab.bundleID == "company.thebrowser.Browser" ? "" : "set index of w to 1"
        return """
        tell application id "\(tab.bundleID)"
            set wantedURL to \(AppleScriptRunner.literal(tab.url))
            considering case
                try
                    set w to window \(tab.window)
                    set n to \(tab.index)
                    if (URL of tab n of w as text) is wantedURL then
                        \(select)
                        \(raiseWindow)
                        activate
                        return
                    end if
                end try
                repeat with w in windows
                    repeat with n from 1 to count of tabs of w
                        if (URL of tab n of w as text) is wantedURL then
                            \(select)
                            \(raiseWindow)
                            activate
                            return
                        end if
                    end repeat
                end repeat
            end considering
            error "Tab closed"
        end tell
        """
    }
}
