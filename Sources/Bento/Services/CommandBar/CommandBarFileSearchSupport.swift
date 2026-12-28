// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The rules behind file search. Hidden paths and package contents are never
/// offered, whatever the settings, so results stay what Finder already shows.
enum CommandBarFileSearchSupport {
    static let defaultScopes = "~/Downloads\n~/Documents\n~/Desktop"

    struct Hit: Equatable {
        let path: String
        /// Populated when Spotlight matched the PDF title instead of its filename.
        var documentTitle: String? = nil

        var title: String { documentTitle ?? (path as NSString).lastPathComponent }
    }

    /// Folders that flood a home search, shipped rather than stored.
    static let shippedIgnores = [
        "node_modules", ".git", "DerivedData", "Pods", ".build", "vendor",
    ]

    static let shortestQuery = 2

    /// How many names Spotlight may return before filtering.
    static let candidateLimit = 1000

    /// How many rows survive to be ranked. Past this the ranking is deciding
    /// between files nobody will scroll to.
    static let resultLimit = 12

    /// Only the Downloads folder itself qualifies. Never walk a parent folder,
    /// subfolders, or a path the user removed from the list.
    static func downloadsScope(in scopes: [String], home: String) -> String? {
        scopes.first { $0 == home + "/Downloads" }
    }

    /// A zero-byte PDF is often a failed download beside the actual book.
    /// Missing size metadata alone does not mean the file is empty.
    static func isEmptyPDF(_ name: String, size: @autoclosure () -> Int?) -> Bool {
        name.lowercased().hasSuffix(".pdf") && size() == 0
    }

    struct DownloadNames {
        private let entries: [(name: String, folded: String)]

        init(_ names: [String]) {
            entries = names.compactMap { name in
                guard !name.hasPrefix(".") else { return nil }
                return (name, CommandBarSearch.normalized(name))
            }
        }

        func matches(_ query: String, in folder: String, size: (String) -> Int?) -> [Hit] {
            let words = CommandBarSearch.normalized(query).split(separator: " ").map(String.init)
            guard !words.isEmpty else { return [] }
            var hits: [Hit] = []
            for entry in entries where words.allSatisfy({ entry.folded.contains($0) }) {
                let path = folder + "/" + entry.name
                guard !isEmptyPDF(entry.name, size: size(path)) else { continue }
                hits.append(Hit(path: path))
                if hits.count == candidateLimit { break }
            }
            return hits
        }
    }

    // MARK: - What is asked of Spotlight

    /// The Spotlight query: every word in the file name, in any order.
    static func expression(for query: String) -> String? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty,
              query.trimmingCharacters(in: .whitespaces).count >= shortestQuery
        else { return nil }
        func matching(_ attribute: String) -> String {
            words.map { "\(attribute) == \"*\(escaped($0))*\"cd" }.joined(separator: " && ")
        }
        let name = matching("kMDItemFSName")
        let title = matching("kMDItemTitle")
        return "(\(name)) || (kMDItemContentType == \"com.adobe.pdf\" && \(title))"
    }

    /// Escapes quotes and wildcards, so a typed "*" is a literal character.
    static func escaped(_ word: String) -> String {
        var result = ""
        for character in word {
            if character == "\\" || character == "\"" || character == "*" || character == "?" {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }

    // MARK: - Where it looks

    /// The folders a saved list means. The home folder expands to its visible
    /// children, leaving out ~/Library; an empty list searches nothing.
    static func resolvedScopes(_ saved: [String],
                               homeDirectory: String,
                               homeChildren: [String],
                               isSearchableDirectory: (String) -> Bool) -> [String] {
        let home = standardized(homeDirectory)
        var seen = Set<String>()
        var scopes: [String] = []
        for raw in saved {
            let path = standardized(expandingTilde(raw, home: home))
            guard !path.isEmpty else { continue }
            if path == home {
                for child in homeChildren where child != "Library" && !child.hasPrefix(".") {
                    let expanded = home + "/" + child
                    if isSearchableDirectory(expanded), seen.insert(expanded).inserted {
                        scopes.append(expanded)
                    }
                }
                continue
            }
            if isSearchableDirectory(path), seen.insert(path).inserted { scopes.append(path) }
        }
        return scopes
    }

    private static func expandingTilde(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }

    private static func standardized(_ path: String) -> String {
        var result = (path as NSString).standardizingPath
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result
    }

    // MARK: - What never comes back

    /// False for hidden paths and anything inside a package.
    static func isOfferable(path: String, isPackage: (String) -> Bool) -> Bool {
        let standardizedPath = standardized(path)
        let components = standardizedPath.split(separator: "/").map(String.init)
        guard let last = components.last, !last.hasPrefix(".") else { return false }
        var ancestor = ""
        for component in components.dropLast() {
            if component.hasPrefix(".") { return false }
            ancestor += "/" + component
            if isPackage(ancestor) { return false }
        }
        return true
    }

    /// Whether an ignore pattern matches a whole name in the path ("build"
    /// never matches "rebuild-notes.md"), or its extension.
    static func isIgnored(path: String, patterns: [String]) -> Bool {
        guard !patterns.isEmpty else { return false }
        let components = path.split(separator: "/").map { $0.lowercased() }
        for pattern in patterns {
            let wanted = pattern.trimmingCharacters(in: .whitespaces).lowercased()
            guard !wanted.isEmpty else { continue }
            if components.contains(wanted) { return true }
            if wanted.hasPrefix("*."), let name = components.last,
               name.hasSuffix(String(wanted.dropFirst())) {
                return true
            }
            if wanted.hasPrefix("."), !wanted.contains("/"), let name = components.last,
               name != wanted, name.hasSuffix(wanted) {
                return true
            }
        }
        return false
    }

    /// Rank on the worker before applying the cap so an exact book title survives
    /// a broad search. Only a short list joins the main-thread launcher pool.
    static func offerable(_ hits: [Hit], query: String, patterns: [String],
                          isPackage: (String) -> Bool) -> [Hit] {
        var packageCache: [String: Bool] = [:]
        func cachedIsPackage(_ path: String) -> Bool {
            if let cached = packageCache[path] { return cached }
            let value = isPackage(path)
            packageCache[path] = value
            return value
        }

        return ranked(hits, query: query, patterns: patterns) {
            isOfferable(path: $0, isPackage: cachedIsPackage)
        }
    }

    /// Both lists have already passed the worker's filesystem checks.
    static func merge(_ previous: [Hit], _ incoming: [Hit], query: String) -> [Hit] {
        if previous.isEmpty { return incoming }
        if incoming.isEmpty { return previous }
        return ranked(previous + incoming, query: query, patterns: []) { _ in true }
    }

    private static func ranked(_ hits: [Hit], query: String, patterns: [String],
                               accepts: (String) -> Bool) -> [Hit] {
        let search = CommandBarSearchQuery(query)
        var ranked: [(hit: Hit, match: CommandBarSearchQuery.Match, depth: Int)] = []
        for hit in hits where !isIgnored(path: hit.path, patterns: patterns) {
            let text = CommandBarPreparedText(title: CommandBarSearch.normalized(hit.title), keywords: "")
            if let match = search.match(text, literalOnly: true) {
                let depth = hit.path.utf8.count(where: { $0 == UInt8(ascii: "/") })
                ranked.append((hit, match, depth))
            }
        }
        ranked.sort {
            if $0.match.tier != $1.match.tier { return $0.match.tier > $1.match.tier }
            if $0.match.score != $1.match.score { return $0.match.score > $1.match.score }
            // A book directly in Downloads wins a tie with nested project notes.
            if $0.depth != $1.depth { return $0.depth < $1.depth }
            return $0.hit.path < $1.hit.path
        }
        var seen = Set<String>()
        var result: [Hit] = []
        for (hit, _, _) in ranked {
            guard seen.insert(hit.path).inserted, accepts(hit.path) else { continue }
            result.append(hit)
            if result.count >= resultLimit { break }
        }
        return result
    }

    /// A screenshot that has the words only somewhere in its text follows every
    /// command, app and setting.
    static func screenshotsLast(_ ranked: [Int], id: (Int) -> String, tier: (Int) -> Int) -> [Int] {
        func isLoose(_ index: Int) -> Bool {
            tier(index) < CommandBarSearch.strongMatchTier && id(index).hasPrefix("recall.capture.")
        }
        return ranked.filter { !isLoose($0) } + ranked.filter(isLoose)
    }

    /// Keep the ranked slots for other sources and the order within each source.
    /// Apps whose titles match get the first of the slots shared with files.
    static func appsBeforeFiles(_ ranked: [Int], id: (Int) -> String, tier: (Int) -> Int) -> [Int] {
        var slots: [Int] = []
        var apps: [Int] = []
        var files: [Int] = []
        for (slot, index) in ranked.enumerated() {
            let rowID = id(index)
            if rowID.hasPrefix("file.") {
                files.append(index)
            } else if !files.isEmpty, rowID.hasPrefix("app."), tier(index) >= CommandBarSearch.strongMatchTier {
                apps.append(index)
            } else {
                continue
            }
            slots.append(slot)
        }
        guard !apps.isEmpty else { return ranked }
        var result = ranked
        for (slot, index) in zip(slots, apps + files) { result[slot] = index }
        return result
    }

    // MARK: - What is stored

    /// One path or pattern per line.
    static func decodeList(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func encodeList(_ items: [String]) -> String {
        decodeList(items.joined(separator: "\n")).joined(separator: "\n")
    }

    static func abbreviating(_ path: String, homeDirectory: String) -> String {
        let home = standardized(homeDirectory)
        guard !home.isEmpty, path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// Only the current request may publish; retyping a query makes a new one.
    struct Requests {
        struct Request: Equatable {
            let query: String
            fileprivate let id = UUID()
        }

        private(set) var current: Request?

        mutating func begin(_ query: String) -> Request? {
            guard current?.query != query else { return nil }
            let request = Request(query: query)
            current = request
            return request
        }

        mutating func cancel() {
            current = nil
        }

        mutating func finish(_ request: Request) -> Bool {
            guard current == request else { return false }
            cancel()
            return true
        }
    }
}
