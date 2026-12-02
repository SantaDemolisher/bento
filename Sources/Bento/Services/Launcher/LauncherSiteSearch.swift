// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// A site the launcher can search straight away: "yt lofi girl" or
/// "youtube lofi girl" opens YouTube's results for "lofi girl" in the default
/// browser, without going to the site first.
struct LauncherSiteSearch: Equatable, Identifiable {
    /// Stable: settings are saved against it.
    let id: String
    let name: String
    /// What the person types before the search. The first one is the short
    /// keyword: typed with a space after it, it turns into the site's chip.
    /// Any of them followed by ":" does the same ("youtube:").
    let keywords: [String]
    /// The search address, with `{query}` where the search goes.
    let template: String
    let symbolName: String
    /// The site's own colour, for its chip and its row.
    let color: ColorValue

    var shortKeyword: String { keywords.first ?? "" }

    func url(for term: String) -> URL? {
        URL(string: CommandBarLinks.expand(template, kind: .link, query: term))
    }

    /// The site's front page, for a chip with nothing typed after it yet.
    var homeURL: URL? {
        guard var parts = URLComponents(string: CommandBarLinks.expand(template, kind: .link)),
              parts.scheme != nil, parts.host?.isEmpty == false else { return nil }
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    var host: String { url(for: "")?.host ?? "" }
}

/// What the person changed about the site searches. Only differences from
/// the built-in list are kept, so a new built-in site shows up for everyone.
struct LauncherSiteSearchSettings: Codable, Equatable {
    struct Custom: Codable, Equatable, Identifiable {
        var id = UUID()
        var name = ""
        var keyword = ""
        var template = ""

        init(id: UUID = UUID(), name: String = "", keyword: String = "", template: String = "") {
            self.id = id
            self.name = name
            self.keyword = keyword
            self.template = template
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            keyword = try container.decodeIfPresent(String.self, forKey: .keyword) ?? ""
            template = try container.decodeIfPresent(String.self, forKey: .template) ?? ""
        }
    }

    /// Built-in sites switched off, by id.
    var disabled: Set<String> = []
    /// Short keywords the person chose for built-in sites, by id.
    var keywords: [String: String] = [:]
    var custom: [Custom] = []

    init(disabled: Set<String> = [], keywords: [String: String] = [:], custom: [Custom] = []) {
        self.disabled = disabled
        self.keywords = keywords
        self.custom = custom
    }

    /// One field at a time, so settings saved before a field existed still load.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        disabled = try container.decodeIfPresent(Set<String>.self, forKey: .disabled) ?? []
        keywords = try container.decodeIfPresent([String: String].self, forKey: .keywords) ?? [:]
        custom = try container.decodeIfPresent([Custom].self, forKey: .custom) ?? []
    }

    static func decode(_ raw: String?) -> LauncherSiteSearchSettings {
        guard let data = raw?.data(using: .utf8),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return settings
    }

    var encoded: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

enum LauncherSiteSearches {
    private static func rgb(_ hex: Int) -> ColorValue {
        ColorValue(red: Double((hex >> 16) & 0xFF) / 255,
                   green: Double((hex >> 8) & 0xFF) / 255,
                   blue: Double(hex & 0xFF) / 255)
    }

    static let builtIn: [LauncherSiteSearch] = [
        .init(id: "youtube", name: "YouTube", keywords: ["yt", "youtube"],
              template: "https://www.youtube.com/results?search_query={query}",
              symbolName: "play.rectangle", color: rgb(0xFF0033)),
        .init(id: "amazon", name: "Amazon", keywords: ["az", "amazon"],
              template: "https://www.amazon.com/s?k={query}", symbolName: "cart.fill", color: rgb(0xFF9900)),
        .init(id: "google", name: "Google", keywords: ["gg", "google"],
              template: "https://www.google.com/search?q={query}",
              symbolName: "magnifyingglass", color: rgb(0x4285F4)),
        .init(id: "googleImages", name: "Google Images", keywords: ["img", "images"],
              template: "https://www.google.com/search?tbm=isch&q={query}",
              symbolName: "photo", color: rgb(0x34A853)),
        .init(id: "googleMaps", name: "Google Maps", keywords: ["gmaps"],
              template: "https://www.google.com/maps/search/{query}", symbolName: "map", color: rgb(0x0F9D58)),
        .init(id: "wikipedia", name: "Wikipedia", keywords: ["wiki", "wikipedia"],
              template: "https://en.wikipedia.org/w/index.php?search={query}",
              symbolName: "book.closed", color: rgb(0x72777D)),
        .init(id: "reddit", name: "Reddit", keywords: ["rd", "reddit"],
              template: "https://www.reddit.com/search/?q={query}",
              symbolName: "bubble.left.and.bubble.right.fill", color: rgb(0xFF4500)),
        .init(id: "github", name: "GitHub", keywords: ["gh", "github"],
              template: "https://github.com/search?q={query}",
              symbolName: "chevron.left.forwardslash.chevron.right", color: rgb(0x6E5494)),
        .init(id: "x", name: "X", keywords: ["tw", "twitter"],
              template: "https://x.com/search?q={query}", symbolName: "bubble.left", color: rgb(0x1D9BF0)),
        .init(id: "netflix", name: "Netflix", keywords: ["nf", "netflix"],
              template: "https://www.netflix.com/search?q={query}", symbolName: "tv", color: rgb(0xE50914)),
        .init(id: "spotify", name: "Spotify", keywords: ["sp", "spotify"],
              template: "https://open.spotify.com/search/{query}", symbolName: "music.note", color: rgb(0x1DB954)),
        .init(id: "ebay", name: "eBay", keywords: ["eb", "ebay"],
              template: "https://www.ebay.com/sch/i.html?_nkw={query}", symbolName: "tag.fill", color: rgb(0x0064D2)),
        .init(id: "imdb", name: "IMDb", keywords: ["imdb"],
              template: "https://www.imdb.com/find/?q={query}", symbolName: "film", color: rgb(0xE2B616)),
        .init(id: "duckduckgo", name: "DuckDuckGo", keywords: ["ddg", "duckduckgo"],
              template: "https://duckduckgo.com/?q={query}", symbolName: "magnifyingglass", color: rgb(0xDE5833)),
        .init(id: "perplexity", name: "Perplexity", keywords: ["pp", "perplexity"],
              template: "https://www.perplexity.ai/search?q={query}",
              symbolName: "sparkle.magnifyingglass", color: rgb(0x20808D)),
    ]

    /// A site the person added themselves wears a calm neutral.
    static let customColor = ColorValue(red: 0.45, green: 0.47, blue: 0.52)

    /// A keyword as it is stored and compared: one lowercase word.
    static func cleanKeyword(_ raw: String) -> String {
        CommandBarSearch.normalized(raw)
            .split(whereSeparator: { $0 == " " || $0 == ":" }).first.map(String.init) ?? ""
    }

    /// The sites in effect: built-ins as the person set them up, then their
    /// own. A keyword is only ever one site's; the first to claim it keeps it.
    static func sites(_ settings: LauncherSiteSearchSettings) -> [LauncherSiteSearch] {
        var claimed: Set<String> = []
        func unclaimed(_ words: [String]) -> [String] {
            var kept: [String] = []
            for word in words where !word.isEmpty && !claimed.contains(word) {
                claimed.insert(word)
                kept.append(word)
            }
            return kept
        }
        var result: [LauncherSiteSearch] = []
        for site in builtIn where !settings.disabled.contains(site.id) {
            var words = site.keywords
            if let chosen = settings.keywords[site.id].map(cleanKeyword), !chosen.isEmpty {
                words[0] = chosen
            }
            let kept = unclaimed(words)
            // A site whose short keyword went to another keeps only its long
            // one, and that must not turn into a chip on a space.
            guard kept.first == words[0] else {
                if !kept.isEmpty {
                    result.append(.init(id: site.id, name: site.name, keywords: [""] + kept,
                                        template: site.template, symbolName: site.symbolName, color: site.color))
                }
                continue
            }
            result.append(.init(id: site.id, name: site.name, keywords: kept, template: site.template,
                                symbolName: site.symbolName, color: site.color))
        }
        for custom in settings.custom {
            let keyword = cleanKeyword(custom.keyword)
            let name = custom.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, isUsableTemplate(custom.template),
                  !unclaimed([keyword]).isEmpty else { continue }
            result.append(.init(id: "custom.\(custom.id.uuidString)", name: name, keywords: [keyword],
                                template: normalizedTemplate(custom.template),
                                symbolName: "globe", color: customColor))
        }
        return result
    }

    /// A pasted address with `{query}` in it, with or without its scheme.
    static func isUsableTemplate(_ raw: String) -> Bool {
        let template = normalizedTemplate(raw)
        guard template.contains(CommandBarLinkPlaceholder.query.token),
              let url = URL(string: CommandBarLinks.expand(template, kind: .link, query: "test")),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else { return false }
        return true
    }

    static func normalizedTemplate(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("://") ? trimmed : "https://" + trimmed
    }

    /// The site the query starts with and what to search it for, or nil when
    /// the query names no site or has nothing after the keyword. A keyword the
    /// person saved a link under is theirs, so it is skipped here.
    static func match(_ query: String,
                      in sites: [LauncherSiteSearch] = builtIn,
                      savedNames: [String] = []) -> (site: LauncherSiteSearch, term: String)? {
        let taken = Set(savedNames.map { CommandBarSearch.normalized($0) })
        for site in sites {
            for keyword in site.keywords where !keyword.isEmpty && !taken.contains(keyword) {
                if let term = CommandBarLinks.trailingArgument(query: query, name: keyword),
                   !term.isEmpty {
                    return (site, term)
                }
            }
        }
        return nil
    }

    /// The site a query names on its own ("yt", "youtube"), for the row that
    /// offers to search it.
    static func named(_ query: String,
                      in sites: [LauncherSiteSearch] = builtIn,
                      savedNames: [String] = []) -> LauncherSiteSearch? {
        let typed = CommandBarSearch.normalized(query)
        guard !typed.isEmpty, !savedNames.contains(where: { CommandBarSearch.normalized($0) == typed })
        else { return nil }
        return sites.first { $0.keywords.contains(typed) }
    }

    /// Typed text that turns into a site's chip: the short keyword and a
    /// space ("yt "), or any keyword and a colon ("youtube:"). What follows
    /// stays in the field. A long keyword and a space stays text, because
    /// "google chrome" and "amazon music" are apps people open. Also gives
    /// the keyword as it was typed and whether a colon made the chip.
    static func scope(_ text: String,
                      in sites: [LauncherSiteSearch] = builtIn,
                      savedNames: [String] = [])
        -> (site: LauncherSiteSearch, rest: String, keyword: String, colon: Bool)? {
        guard let first = text.first, !first.isWhitespace else { return nil }
        guard let end = text.firstIndex(where: { $0.isWhitespace || $0 == ":" }) else { return nil }
        let word = CommandBarSearch.normalized(String(text[..<end]))
        guard !word.isEmpty,
              !savedNames.contains(where: { CommandBarSearch.normalized($0) == word }) else { return nil }
        let colon = text[end] == ":"
        guard let site = sites.first(where: { site in
            colon ? site.keywords.contains(word) : site.shortKeyword == word
        }) else { return nil }
        let rest = text[text.index(after: end)...].drop(while: { $0.isWhitespace })
        return (site, String(rest), String(text[..<end]), colon)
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
