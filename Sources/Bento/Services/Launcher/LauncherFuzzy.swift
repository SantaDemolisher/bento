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
    static let wordLimit = 24

    /// One word of a text packed as UTF-8, and the letters it contains.
    struct PackedWord {
        /// Set in `mask` when the word is not plain ASCII, so its byte count
        /// is not its character count. No letter or digit uses this bit.
        static let wide: UInt64 = 1 << 63

        let start: Int32
        let count: Int32
        let mask: UInt64
    }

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

    /// The same answer for an ASCII token over packed words, without
    /// allocating. The caller passes at most `wordLimit` words. Deliberately
    /// not generic: the ranking calls it from another file, where a generic
    /// would not be specialised.
    static func wordStartChunks(_ token: UnsafeBufferPointer<UInt8>,
                                in text: UnsafeBufferPointer<UInt8>,
                                words: UnsafeBufferPointer<PackedWord>) -> Chunks? {
        let count = token.count
        guard words.count >= 2, count >= 2 else { return nil }
        guard count < 64 else {
            return chunks(Array(token), in: words.map { word in
                Array(text[Int(word.start)..<Int(word.start + word.count)])
            })
        }
        var matchedInitials = 0
        for index in 0..<words.count where text[Int(words[index].start)] == token[matchedInitials] {
            matchedInitials += 1
            if matchedInitials == count {
                return Chunks(isAcronym: true, isAcronymFromStart: index + 1 == matchedInitials)
            }
        }
        // No initial started the token, so no run can either.
        guard matchedInitials > 0 else { return nil }

        // `chunks` below, with one bit per reachable offset.
        var reachable: UInt64 = 1
        for word in words {
            let start = Int(word.start), length = Int(word.count)
            let first = text[start]
            // A word adds one prefix at most, so it only starts from offsets
            // the words before it reached.
            var offsets = reachable
            while offsets != 0 {
                let offset = offsets.trailingZeroBitCount
                offsets &= offsets - 1
                guard token[offset] == first else { continue }
                var taken = 0
                while taken < length, text[start + taken] == token[offset + taken] {
                    taken += 1
                    if offset + taken == count {
                        if offset > 0 { return Chunks(isAcronym: false, isAcronymFromStart: false) }
                        break
                    }
                    reachable |= 1 << UInt64(offset + taken)
                }
            }
        }
        return nil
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
        for byte in text.utf8 { mask |= characterBit(byte) }
        return mask
    }

    /// The words between the spaces of a text packed as UTF-8.
    static func packedWords(_ text: UnsafeBufferPointer<UInt8>) -> [PackedWord] {
        var words: [PackedWord] = []
        words.reserveCapacity(text.reduce(1) { $1 == 0x20 ? $0 + 1 : $0 })
        var start = 0
        var mask: UInt64 = 0
        for index in 0...text.count {
            if index < text.count, text[index] != 0x20 {
                mask |= text[index] < 0x80 ? characterBit(text[index]) : PackedWord.wide
                continue
            }
            if index > start {
                words.append(PackedWord(start: Int32(start), count: Int32(index - start), mask: mask))
            }
            start = index + 1
            mask = 0
        }
        return words
    }

    /// The mask bit of one byte, or 0 when it is not a letter or a digit.
    private static func characterBit(_ byte: UInt8) -> UInt64 {
        switch byte {
        case 0x61...0x7A: return 1 << UInt64(byte - 0x61)
        case 0x30...0x39: return 1 << UInt64(26 + byte - 0x30)
        default: return 0
        }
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
