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

        var best: (chunks: Int, singleLetters: Bool, fromStart: Bool)?
        var path: [(word: Int, length: Int)] = []
        var budget = 400

        func search(_ position: Int, _ wordIndex: Int) {
            guard budget > 0, best == nil || best?.fromStart == false else { return }
            budget -= 1
            if position == needle.count {
                guard path.count >= 2 else { return }
                let single = path.allSatisfy { $0.length == 1 }
                let consecutive = zip(path, path.dropFirst()).allSatisfy { $1.word == $0.word + 1 }
                let fromStart = single && consecutive && path.first?.word == 0
                if best == nil || (fromStart && best?.fromStart == false) {
                    best = (path.count, single, fromStart)
                }
                return
            }
            guard wordIndex < limited.count else { return }
            for word in wordIndex..<limited.count {
                let bytes = limited[word]
                guard let first = bytes.first, first == needle[position] else { continue }
                var length = 0
                while length < bytes.count, position + length < needle.count,
                      bytes[length] == needle[position + length] {
                    length += 1
                }
                // Longest run first: "gchr" prefers g|chr over g|c|h|r.
                var take = length
                while take >= 1 {
                    path.append((word, take))
                    search(position + take, word + 1)
                    path.removeLast()
                    if best?.fromStart == true { return }
                    take -= 1
                }
            }
        }
        search(0, 0)
        guard let best else { return nil }
        return Chunks(isAcronym: best.singleLetters, isAcronymFromStart: best.fromStart)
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
        let letters = query.utf8.filter { $0 != 0x20 }
        guard letters.count >= 2 else { return false }
        if letters.contains(where: { $0 >= 0x80 }) {
            let initials = title.split(separator: " ").compactMap(\.first)
            return initials.count >= 2 && query.filter { $0 != " " }.elementsEqual(initials)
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
            }
        }
        return words >= 2 && index == letters.count
    }
}
