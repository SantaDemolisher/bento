// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// A site the launcher can search straight away: "yt lofi girl" or
/// "youtube lofi girl" opens YouTube's results for "lofi girl" in the default
/// browser, without going to the site first.
struct LauncherSiteSearch: Equatable {
    let name: String
    /// What the person types before the search, short form first.
    let keywords: [String]
    /// The search address; the escaped search is added to the end.
    let base: String
    let symbolName: String

    func url(for term: String) -> URL? {
        URL(string: base + CommandBarLinks.escaped(term))
    }
}

enum LauncherSiteSearches {
    static let all: [LauncherSiteSearch] = [
        .init(name: "YouTube", keywords: ["yt", "youtube"],
              base: "https://www.youtube.com/results?search_query=", symbolName: "play.rectangle"),
        .init(name: "Amazon", keywords: ["az", "amazon"],
              base: "https://www.amazon.com/s?k=", symbolName: "cart"),
        .init(name: "Google", keywords: ["gg", "google"],
              base: "https://www.google.com/search?q=", symbolName: "magnifyingglass"),
        .init(name: "Google Images", keywords: ["img", "images"],
              base: "https://www.google.com/search?tbm=isch&q=", symbolName: "photo"),
        .init(name: "Google Maps", keywords: ["gmaps"],
              base: "https://www.google.com/maps/search/", symbolName: "map"),
        .init(name: "Wikipedia", keywords: ["wiki", "wikipedia"],
              base: "https://en.wikipedia.org/w/index.php?search=", symbolName: "book"),
        .init(name: "Reddit", keywords: ["rd", "reddit"],
              base: "https://www.reddit.com/search/?q=", symbolName: "bubble.left.and.bubble.right"),
        .init(name: "GitHub", keywords: ["gh", "github"],
              base: "https://github.com/search?q=", symbolName: "chevron.left.forwardslash.chevron.right"),
        .init(name: "X", keywords: ["tw", "twitter"],
              base: "https://x.com/search?q=", symbolName: "bubble.left"),
        .init(name: "Netflix", keywords: ["nf", "netflix"],
              base: "https://www.netflix.com/search?q=", symbolName: "tv"),
        .init(name: "Spotify", keywords: ["sp", "spotify"],
              base: "https://open.spotify.com/search/", symbolName: "music.note"),
        .init(name: "eBay", keywords: ["eb", "ebay"],
              base: "https://www.ebay.com/sch/i.html?_nkw=", symbolName: "tag"),
        .init(name: "IMDb", keywords: ["imdb"],
              base: "https://www.imdb.com/find/?q=", symbolName: "film"),
        .init(name: "DuckDuckGo", keywords: ["ddg", "duckduckgo"],
              base: "https://duckduckgo.com/?q=", symbolName: "magnifyingglass"),
        .init(name: "Perplexity", keywords: ["pp", "perplexity"],
              base: "https://www.perplexity.ai/search?q=", symbolName: "sparkle.magnifyingglass"),
    ]

    /// The site the query starts with and what to search it for, or nil when
    /// the query names no site or has nothing after the keyword. A keyword the
    /// person saved a link under is theirs, so it is skipped here.
    static func match(_ query: String,
                      savedNames: [String] = []) -> (site: LauncherSiteSearch, term: String)? {
        let taken = Set(savedNames.map { CommandBarSearch.normalized($0) })
        for site in all {
            for keyword in site.keywords where !taken.contains(keyword) {
                if let term = CommandBarLinks.trailingArgument(query: query, name: keyword),
                   !term.isEmpty {
                    return (site, term)
                }
            }
        }
        return nil
    }

    /// Where the search row goes among the ranked rows that start at `start`:
    /// first, or just after a row named exactly what was typed.
    static func insertionIndex(titles: [String], from start: Int, query: String) -> Int {
        let typed = CommandBarSearch.normalized(query)
        guard start < titles.count,
              let exact = titles[start...].firstIndex(where: { CommandBarSearch.normalized($0) == typed })
        else { return min(start, titles.count) }
        return exact + 1
    }
}
