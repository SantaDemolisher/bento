// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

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
        guard enabled, hasCondition, !browser.isEmpty, let host = url.host?.lowercased() else { return false }
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if !source.isEmpty, bundleIdentifier?.caseInsensitiveCompare(source) != .orderedSame { return false }
        let pattern = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if pattern.isEmpty { return true }
        let wildcard = pattern.hasPrefix("*.")
        let base = wildcard ? String(pattern.dropFirst(2)) : pattern
        guard !base.isEmpty, !base.contains("*"), !base.contains("/"), !base.contains("@") else { return false }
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

    static func webURL(_ input: String) -> URL? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func destination(for url: URL, source: String?, rules: [BrowserRule],
                            fallback: String, installed: Set<String>) -> String? {
        rules.first { installed.contains($0.browser) && $0.matches(url, source: source) }?.browser
            ?? (installed.contains(fallback) ? fallback : nil)
    }
}
