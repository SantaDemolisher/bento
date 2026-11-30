// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The matching a launcher needs beyond whole words, prefixes and typos:
/// a long name typed as its initials ("vsc", "gc") or as the first few
/// letters of each word ("gchr", "sysset"). Pure and allocation-light, since
/// the ranking asks it about every row that matched nothing simpler.
enum LauncherFuzzy {
    struct Chunks: Equatable {
        /// Every run was a single letter.
        let isAcronym: Bool
        /// The runs began at the first word and took consecutive words.
        let isAcronymFromStart: Bool
    }

    /// The longest a word list is read for; keywords can be long and a token
    /// that has not landed by then is not a word-start match worth showing.
    private static let wordLimit = 24

    /// Whether `token` can be spelled by taking a non-empty prefix of each of
    /// several words, in order, skipping any words between them. Both sides
    /// are already folded. Nil when it cannot, or when a single word would do
    /// (that is a prefix match and is scored elsewhere).
    static func wordStartChunks<Words: Collection>(_ token: String, in words: Words) -> Chunks?
    where Words.Element == Substring {
        guard words.count >= 2, let first = token.utf8.first else { return nil }
        // Cheap rejection first, before anything is copied: the first letter
        // must start some word. Most rows fail here.
        guard words.prefix(wordLimit).contains(where: { $0.utf8.first == first }) else { return nil }
        // Still without copying: every letter must appear, in order, in the
        // words. Rows that get past this are few, and only they pay for the
        // search below.
        var pending = token.utf8.makeIterator()
        var wanted = pending.next()
        for word in words.prefix(wordLimit) where wanted != nil {
            for byte in word.utf8 where byte == wanted {
                wanted = pending.next()
                if wanted == nil { break }
            }
        }
        guard wanted == nil else { return nil }
        let needle = Array(token.utf8)
        guard needle.count >= 2 else { return nil }
        if needle.contains(where: { $0 >= 0x80 }) {
            return chunks(Array(token), in: words.prefix(wordLimit).map { Array($0) })
        }
        return chunks(needle, in: words.prefix(wordLimit).map { Array($0.utf8) })
    }

    private static func chunks<Element: Equatable>(_ needle: [Element], in limited: [[Element]]) -> Chunks? {
        guard needle.count >= 2 else { return nil }
        var matchedInitials = 0
        for (index, word) in limited.enumerated() where word.first == needle[matchedInitials] {
            matchedInitials += 1
            if matchedInitials == needle.count {
                return Chunks(isAcronym: true, isAcronymFromStart: index + 1 == matchedInitials)
            }
        }

        // Track how much of the query preceding words can spell. Walk offsets
        // backwards so one word can only add one prefix. Keeping each offset
        // once avoids retracing every partition of a repeated prefix.
        var reachable = Array(repeating: false, count: needle.count)
        reachable[0] = true
        var furthest = 0
        for word in limited {
            for offset in stride(from: furthest, through: 0, by: -1)
                where reachable[offset] && word.first == needle[offset] {
                for (index, letter) in word.enumerated() {
                    let position = offset + index
                    guard letter == needle[position] else { break }
                    let end = position + 1
                    if end == needle.count {
                        if offset > 0 { return Chunks(isAcronym: false, isAcronymFromStart: false) }
                        break
                    }
                    reachable[end] = true
                    furthest = max(furthest, end)
                }
            }
        }
        return nil
    }

    /// The letters and digits a folded text contains, one bit each. A row
    /// whose mask lacks a letter of the query cannot match it, which rules
    /// out most of a large pool with one AND per row.
    static func characterMask<S: StringProtocol>(_ text: S) -> UInt64 {
        var mask: UInt64 = 0
        for byte in text.utf8 {
            switch byte {
            case 0x61...0x7A: mask |= 1 << UInt64(byte - 0x61)
            case 0x30...0x39: mask |= 1 << UInt64(26 + byte - 0x30)
            default: break
            }
        }
        return mask
    }

    /// True when `query` (folded, spaces ignored) is exactly the initials of
    /// the folded title's words, at least two of them: "gc" for "google chrome".
    static func isInitials(_ query: String, of title: String) -> Bool {
        matchesInitials(query, of: title, fullTitle: true)
    }

    /// An acronym may finish before the title does, as with "gc" and
    /// "Google Chrome Canary".
    static func hasInitialsPrefix(_ query: String, of title: String) -> Bool {
        matchesInitials(query, of: title, fullTitle: false)
    }

    private static func matchesInitials(_ query: String, of title: String, fullTitle: Bool) -> Bool {
        let letters = query.utf8.filter { $0 != 0x20 }
        guard letters.count >= 2 else { return false }
        if letters.contains(where: { $0 >= 0x80 }) {
            let initials = title.split(separator: " ").compactMap(\.first)
            let queryLetters = query.filter { $0 != " " }
            guard queryLetters.count >= 2 else { return false }
            return fullTitle ? initials.elementsEqual(queryLetters) : initials.starts(with: queryLetters)
        }
        var index = 0
        var atWordStart = true
        var words = 0
        for byte in title.utf8 {
            if byte == 0x20 {
                atWordStart = true
                continue
            }
            if atWordStart {
                atWordStart = false
                words += 1
                guard index < letters.count, letters[index] == byte else { return false }
                index += 1
                if !fullTitle, index == letters.count { return true }
            }
        }
        return words >= 2 && index == letters.count
    }
}
