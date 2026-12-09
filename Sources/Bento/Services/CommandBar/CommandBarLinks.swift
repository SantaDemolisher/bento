// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// A link, place or script the person saved under a name of their choosing.
struct CommandBarLink: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        /// Anything with a scheme: a site, or a link another app answers to.
        case link
        /// A folder or a file on this Mac.
        case place
        /// A local executable, run with whatever follows the name as its argument.
        case script

        var symbolName: String {
            switch self {
            case .link: return "link"
            case .place: return "folder"
            case .script: return "terminal"
            }
        }
    }

    var id = UUID()
    var name = ""
    var kind = Kind.link
    /// The destination, with placeholders still in it.
    var destination = ""
    /// Whether the bare name runs a script. Off by default: scripts run when
    /// typing pauses, so one expecting input would fire on nothing.
    var runsWithoutArgument = false

    /// Whether the script's global shortcut runs it directly, with no
    /// argument and no bar, so its output shows nowhere.
    var runsDirectly = false

    /// True when the destination takes what is typed after the name.
    var takesQuery: Bool {
        destination.contains(CommandBarLinkPlaceholder.query.token)
    }

    /// Query links and scripts read whatever follows their name.
    var takesArgument: Bool {
        kind == .script || takesQuery
    }
}

extension CommandBarLink {
    /// Field by field, so one missing key cannot drop the whole saved list.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .link
        destination = try container.decodeIfPresent(String.self, forKey: .destination) ?? ""
        runsWithoutArgument = try container.decodeIfPresent(Bool.self,
                                                            forKey: .runsWithoutArgument) ?? false
        runsDirectly = try container.decodeIfPresent(Bool.self,
                                                     forKey: .runsDirectly) ?? false
    }
}

/// Placeholders filled in when a destination opens.
enum CommandBarLinkPlaceholder: String, CaseIterable, Identifiable {
    case query
    case clipboard
    case selection
    case date

    var id: String { rawValue }
    var token: String { "{\(rawValue)}" }
}

/// Reading, writing and filling in saved links.
enum CommandBarLinks {
    /// Enough for a person, few enough that the list stays a list.
    static let limit = 60

    static func decode(_ data: Data?) -> [CommandBarLink] {
        guard let data, let links = try? JSONDecoder().decode([CommandBarLink].self, from: data)
        else { return [] }
        return links.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !$0.destination.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func encode(_ links: [CommandBarLink]) -> Data? {
        try? JSONEncoder().encode(Array(links.prefix(limit)))
    }

    /// The destination with placeholders filled in, escaped only for web links.
    static func expand(_ destination: String,
                       kind: CommandBarLink.Kind,
                       query: String = "",
                       clipboard: String = "",
                       selection: String = "",
                       date: String = "") -> String {
        var remaining = destination[...]
        var result = ""
        let values: [CommandBarLinkPlaceholder: String] = [
            .query: query, .clipboard: clipboard, .selection: selection, .date: date,
        ]
        while let opening = remaining.firstIndex(of: "{") {
            result += remaining[..<opening]
            remaining = remaining[opening...]
            if let placeholder = CommandBarLinkPlaceholder.allCases.first(where: { remaining.hasPrefix($0.token) }) {
                let value = values[placeholder] ?? ""
                result += kind == .link ? escaped(value) : value
                remaining = remaining.dropFirst(placeholder.token.count)
            } else {
                result += "{"
                remaining = remaining.dropFirst()
            }
        }
        return result + remaining
    }

    /// The path of a saved place for Reveal in Finder, unless it still holds
    /// a placeholder.
    static func revealPath(for link: CommandBarLink) -> String? {
        guard link.kind == .place else { return nil }
        let trimmed = link.destination.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              !CommandBarLinkPlaceholder.allCases.contains(where: { trimmed.contains($0.token) })
        else { return nil }
        return (trimmed as NSString).expandingTildeInPath
    }

    /// Escapes everything but unreserved characters, including "+" and "&".
    static func escaped(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// What follows a link's whole name in the query ("gh bento" → "bento"),
    /// or nil when the query does not start with the name.
    static func trailingArgument(query: String, name: String) -> String? {
        let normalizedName = CommandBarSearch.normalized(name)
        guard !normalizedName.isEmpty else { return nil }
        let normalizedQuery = CommandBarSearch.normalized(query)
        guard normalizedQuery.hasPrefix(normalizedName + " ") else { return nil }
        // Taken from the original text to keep capitals and accents; any
        // whitespace splits, matching the width-insensitive check above.
        let words = query.split(whereSeparator: \.isWhitespace).filter {
            !CommandBarSearch.strippingInvisibles(String($0)).isEmpty
        }
        let nameWords = normalizedName.split(separator: " ").count
        guard words.count > nameWords else { return nil }
        return String(query[words[nameWords].startIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What a link's row is scored against: the whole query once an argument
    /// follows its name, so the extra words don't sink it.
    static func rankingTitle(name: String, query: String) -> String {
        trailingArgument(query: query, name: name) != nil ? query : name
    }

    /// What a script would run with for this query, or nil when the query does
    /// not name it. A script marked `runsWithoutArgument` also answers to its
    /// exact bare name, never a prefix of it.
    static func scriptArgument(for link: CommandBarLink, query: String) -> String? {
        if let trailing = trailingArgument(query: query, name: link.name) { return trailing }
        guard link.runsWithoutArgument else { return nil }
        let normalizedName = CommandBarSearch.normalized(link.name)
        guard !normalizedName.isEmpty,
              CommandBarSearch.normalized(query) == normalizedName else { return nil }
        return ""
    }

    /// The script a row shortcut runs directly, or nil to open the bar instead.
    static func directRunScript(forStableKey key: String,
                                in links: [CommandBarLink]) -> CommandBarLink? {
        let prefix = CommandBarSource.links.idPrefix ?? "link."
        guard key.hasPrefix(prefix),
              let id = UUID(uuidString: String(key.dropFirst(prefix.count))),
              let link = links.first(where: { $0.id == id }),
              link.kind == .script, link.runsDirectly else { return nil }
        return link
    }

    /// Every script the query names; the answer row replaces their rows.
    static func matchingScriptLinks(in links: [CommandBarLink],
                                    query: String) -> [CommandBarLink] {
        links.filter { $0.kind == .script && scriptArgument(for: $0, query: query) != nil }
    }

    /// The script with the longest name the query names, and its argument.
    static func matchingScriptLink(in links: [CommandBarLink],
                                   query: String) -> (link: CommandBarLink, argument: String)? {
        var best: (link: CommandBarLink, argument: String, nameLength: Int)?
        for link in matchingScriptLinks(in: links, query: query) {
            guard let argument = scriptArgument(for: link, query: query) else { continue }
            let nameLength = CommandBarSearch.normalized(link.name).count
            if let best, nameLength <= best.nameLength { continue }
            best = (link, argument, nameLength)
        }
        return best.map { ($0.link, $0.argument) }
    }

    /// Whether the query names this script, so its run shows an answer row.
    static func queryShowsAnswer(for link: CommandBarLink, argument: String,
                                 query: String, in links: [CommandBarLink]) -> Bool {
        guard let match = matchingScriptLink(in: links, query: query) else { return false }
        return match.link.id == link.id && match.argument == argument
    }

    /// Trimmed script output, or nil when it printed nothing.
    static func resultText(_ output: String) -> String? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The URL a link opens; a destination without a scheme is a site.
    static func url(for link: CommandBarLink, expanded: String) -> URL? {
        let trimmed = expanded.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        switch link.kind {
        case .place:
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
        case .link:
            if let url = URL(string: trimmed), url.scheme != nil { return url }
            return URL(string: "https://" + trimmed)
        case .script:
            // A script runs; it does not open anything.
            return nil
        }
    }

    /// A web address typed on its own, or nil when the text is a search.
    static func typedURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let linkDetector else { return nil }
        let wholeValue = NSRange(location: 0, length: trimmed.utf16.count)
        guard let match = linkDetector.firstMatch(in: trimmed, options: [], range: wholeValue),
              match.range == wholeValue,
              let detectedScheme = match.url?.scheme?.lowercased(),
              detectedScheme == "http" || detectedScheme == "https"
        else { return nil }

        let url: URL?
        if let explicit = URL(string: trimmed),
           let scheme = explicit.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            url = explicit
        } else {
            url = URL(string: "https://" + trimmed)
        }
        guard let url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }

    private static let linkDetector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue)
}
