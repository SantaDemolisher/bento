// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The rules behind file search. Hidden paths and package contents are never
/// offered, whatever the settings, so results stay what Finder already shows.
enum CommandBarFileSearchSupport {
    /// Folders that flood a home search, shipped rather than stored.
    static let shippedIgnores = [
        "node_modules", ".git", "DerivedData", "Pods", ".build", "vendor",
    ]

    static let shortestQuery = 2

    /// How many names Spotlight may return before filtering.
    static let candidateLimit = 1000

    static let resultLimit = 200

    // MARK: - What is asked of Spotlight

    /// The Spotlight query: every word in the file name, in any order.
    static func expression(for query: String) -> String? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty,
              query.trimmingCharacters(in: .whitespaces).count >= shortestQuery
        else { return nil }
        let clauses = words.map { "kMDItemFSName == \"*\(escaped($0))*\"cd" }
        return clauses.joined(separator: " && ")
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

    /// Found paths minus hidden, packaged and ignored ones, capped.
    static func offerable(paths: [String],
                          patterns: [String],
                          isPackage: (String) -> Bool) -> [String] {
        var packageCache: [String: Bool] = [:]
        func cachedIsPackage(_ path: String) -> Bool {
            if let cached = packageCache[path] { return cached }
            let value = isPackage(path)
            packageCache[path] = value
            return value
        }

        var seen = Set<String>()
        var result: [String] = []
        for path in paths {
            guard isOfferable(path: path, isPackage: cachedIsPackage),
                  !isIgnored(path: path, patterns: patterns) else { continue }
            guard seen.insert(path).inserted else { continue }
            result.append(path)
            if result.count >= resultLimit { break }
        }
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
