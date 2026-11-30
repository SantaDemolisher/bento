// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UniformTypeIdentifiers

struct BrowserRule: Identifiable, Codable, Equatable {
    var id = UUID()
    var domain = ""
    var source = ""
    var browser = ""
    var enabled = true

    var hasCondition: Bool {
        !domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func matches(_ url: URL, source bundleIdentifier: String?) -> Bool {
        guard enabled, hasCondition, !browser.isEmpty, let address = url.host else { return false }
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if !source.isEmpty, bundleIdentifier?.caseInsensitiveCompare(source) != .orderedSame { return false }
        let pattern = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if pattern.isEmpty { return true }
        let wildcard = pattern.hasPrefix("*.")
        let domain = wildcard ? String(pattern.dropFirst(2)) : pattern
        guard let base = BrowserRules.normalizedHost(domain),
              let host = BrowserRules.normalizedHost(address) else { return false }
        return (!wildcard && host == base) || host.hasSuffix("." + base)
    }
}

enum BrowserRules {
    static func decode(_ storage: String) -> [BrowserRule] {
        (try? JSONDecoder().decode([BrowserRule].self, from: Data(storage.utf8))) ?? []
    }

    static func encode(_ rules: [BrowserRule]) -> String {
        (try? JSONEncoder().encode(rules)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func normalizedHost(_ value: String) -> String? {
        let host = value.hasSuffix(".") ? String(value.dropLast()) : value
        guard !host.isEmpty, !host.contains(".."),
              !host.contains(where: { $0.isWhitespace || "*/@#?".contains($0) }) else { return nil }
        var address = URLComponents()
        address.scheme = "https"
        address.host = host
        return address.url?.host?.lowercased()
    }

    static func webURL(_ input: String) -> URL? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// A local file that belongs in a browser when it's opened, not in File Tools.
    static func isDocument(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .html) || type.conforms(to: .pdf)
    }

    static func destination(for url: URL, source: String?, rules: [BrowserRule],
                            fallback: String, installed: Set<String>, routingEnabled: Bool = true) -> String? {
        let activeRules = routingEnabled ? rules : []
        return activeRules.first { installed.contains($0.browser) && $0.matches(url, source: source) }?.browser
            ?? (installed.contains(fallback) ? fallback : nil)
    }

    /// Bento: the browser to remember as the fallback when Bento becomes the
    /// default. Afterwards "the app macOS opens links with" is Bento itself,
    /// so an unset fallback would quietly move every link to Safari. A
    /// fallback the user already chose is kept.
    static func fallbackToKeep(existing: String, previousDefault: String?, bento: String?) -> String? {
        guard existing.isEmpty, let previousDefault, !previousDefault.isEmpty,
              previousDefault != bento else { return nil }
        return previousDefault
    }
}
