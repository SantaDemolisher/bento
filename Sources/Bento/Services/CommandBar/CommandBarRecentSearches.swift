// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// What was typed in the last few openings. The bar starts empty each time,
/// so this is how a search comes back. It stays in memory: typed text is
/// never written to disk. Pure, so it is tested.
struct CommandBarRecentSearches: Equatable {
    static let limit = 12

    /// Newest first.
    private(set) var searches: [String] = []
    /// A sum or conversion left in the bar, for the next opening to keep.
    private(set) var held: String?

    /// Notes what was in the field as the bar closed, and the id of the row
    /// that led the list.
    mutating func barClosed(query: String, topRowID: String?, keepsSearch: Bool = true) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        held = !text.isEmpty && Self.isSumOrConversion(rowID: topRowID) ? text : nil
        // One letter is a shortcut to a row, not a search to come back to.
        guard keepsSearch else { return searches.removeAll() }
        remember(text)
    }

    /// Keeps a search to go back to, as Escape clears it.
    mutating func remember(_ query: String) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 1 else { return }
        let folded = CommandBarSearch.normalized(text)
        searches.removeAll { CommandBarSearch.normalized($0) == folded }
        searches.insert(text, at: 0)
        searches.removeLast(max(0, searches.count - Self.limit))
    }

    mutating func clear() {
        self = CommandBarRecentSearches()
    }

    /// Sums, units, currency, time zones, dates and color conversions. A
    /// color typed on its own or a definition is a search like any other.
    static func isSumOrConversion(rowID: String?) -> Bool {
        guard let rowID else { return false }
        return rowID.hasPrefix("math.") || rowID == "date.result" || rowID == "color.result"
    }
}
