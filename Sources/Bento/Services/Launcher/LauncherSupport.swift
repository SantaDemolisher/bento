// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

enum LauncherTimerQuery {
    /// "start a one hour timer", "timer 15", "remind me in half an hour", in
    /// seconds. Nil for anything that is not only about a timer.
    static func seconds(in query: String) -> Int? {
        // Every keystroke asks, and one word is never a whole request.
        guard query.contains(" "), query.utf8.count < 80 else { return nil }
        return LauncherRequest(query).timerSeconds
    }

    /// "1 hr 30 min"
    static func label(_ seconds: Int) -> String {
        let parts = [(seconds / 3600, "hr"), (seconds / 60 % 60, "min"), (seconds % 60, "sec")]
        return parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " ")
    }
}

/// What the launcher knows about a row beyond its title: where it leads,
/// what Return is called for it, and what a preview or a copy should use.
struct LauncherRowDetail {
    /// A web page: tabs, bookmarks, history, quicklinks.
    var url: URL?
    /// A file on this Mac: recent documents, files.
    var filePath: String?
    /// The verb the footer shows next to Return ("Switch to Tab").
    var primaryActionTitle: String?
    /// Small text at the right edge of the row ("Chrome", "in 20 min").
    var accessory: String?
    /// What ⌘C and "Copy" put on the clipboard.
    var copyText: String?
    /// The browser a tab lives in, by bundle id, for switching to it.
    var browserBundleID: String?

    init(url: URL? = nil, filePath: String? = nil, primaryActionTitle: String? = nil,
         accessory: String? = nil, copyText: String? = nil, browserBundleID: String? = nil) {
        self.url = url
        self.filePath = filePath
        self.primaryActionTitle = primaryActionTitle
        self.accessory = accessory
        self.copyText = copyText
        self.browserBundleID = browserBundleID
    }
}

/// Names of the launcher's own kinds of result.
enum LauncherSources {
    static func title(_ source: CommandBarSource) -> String {
        let text = FeatureStrings.launcher(L10n.shared.language)
        switch source {
        case .browserTabs: return text.sourceBrowserTabs
        case .bookmarks: return text.sourceBookmarks
        case .history: return text.sourceHistory
        case .contacts: return text.sourceContacts
        case .calendar: return text.sourceCalendar
        case .recentDocuments: return text.sourceRecentDocuments
        case .scriptCommands: return text.sourceScriptCommands
        case .ai: return text.sourceAI
        case .screenHistory: return text.sourceScreenHistory
        case .recentSearches: return text.sourceRecentSearches
        default: return source.rawValue
        }
    }
}

/// The search engines the web fallback can use.
enum LauncherSearchEngine: String, CaseIterable, Identifiable {
    case google, duckDuckGo, kagi, bing, perplexity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .google: return "Google"
        case .duckDuckGo: return "DuckDuckGo"
        case .kagi: return "Kagi"
        case .bing: return "Bing"
        case .perplexity: return "Perplexity"
        }
    }

    func url(for query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        let base: String
        switch self {
        case .google: base = "https://www.google.com/search?q="
        case .duckDuckGo: base = "https://duckduckgo.com/?q="
        case .kagi: base = "https://kagi.com/search?q="
        case .bing: base = "https://www.bing.com/search?q="
        case .perplexity: base = "https://www.perplexity.ai/search?q="
        }
        return URL(string: base + encoded)
    }

    static func from(_ raw: String?) -> LauncherSearchEngine {
        LauncherSearchEngine(rawValue: raw ?? "") ?? .google
    }
}
