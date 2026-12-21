// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CryptoKit
import Foundation

enum CommandBarClipboardAccess {
    static func canUseHistory(captureEnabled: Bool, hasSavedItems: Bool) -> Bool {
        captureEnabled || hasSavedItems
    }
}

enum CommandBarMenuPath {
    /// The trail to a menu command, from the app name down. Every Mac app
    /// carries a menu named after itself, which made those rows read
    /// "Notes \u{203A} Notes", so a name is never repeated right after itself.
    static func crumb(appName: String, path: [String]) -> String {
        ([appName] + path).reduce(into: [String]()) { trail, name in
            guard !name.isEmpty, trail.last != name else { return }
            trail.append(name)
        }.joined(separator: " \u{203A} ")
    }
}

/// What an empty field shows. Pure, because the ranking, the panel and the
/// tests all need the same answer.
enum CommandBarHome {
    /// Whether an empty field still draws the browse list and its chips. A
    /// category is an explicit drill-in and always shows its rows; a peek is
    /// the person asking for the list anyway.
    static func showsBrowseList(compact: Bool, hasCategory: Bool, isPeeking: Bool) -> Bool {
        hasCategory || isPeeking || !compact
    }

    /// Whether the panel is the field alone, with no divider, list or footer.
    static func isCollapsed(compact: Bool,
                            query: String,
                            hasCategory: Bool,
                            isPeeking: Bool) -> Bool {
        guard compact, !hasCategory, !isPeeking else { return false }
        return query.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// The bar can be visible before home has finished preparing, but only the
/// presentation that asked for that work may receive it.
struct CommandBarPresentationLifecycle {
    enum Surface: Equatable {
        case hidden
        case loadingHome(UUID)
        case home(UUID)
    }

    private(set) var surface: Surface = .hidden

    var isLoadingHome: Bool { surface.isLoadingHome }

    mutating func beginHome(_ id: UUID) {
        surface = .loadingHome(id)
    }

    mutating func hide() {
        surface = .hidden
    }

    func acceptsHomeHydration(_ id: UUID, isVisible: Bool) -> Bool {
        isVisible && surface == .loadingHome(id)
    }

    func acceptsHomeUpdates(_ id: UUID, isVisible: Bool) -> Bool {
        isVisible && surface == .home(id)
    }

    /// A shared cache is useful to whichever Home is current when its work
    /// finishes, even when another presentation started that work. A hidden
    /// panel still rejects the accompanying UI refresh.
    func acceptsSharedCacheCompletion(startedBy _: UUID,
                                      currentID: UUID,
                                      isVisible: Bool) -> Bool {
        acceptsHomeUpdates(currentID, isVisible: isVisible)
    }

    @discardableResult
    mutating func completeHomeHydration(_ id: UUID, isVisible: Bool) -> Bool {
        guard acceptsHomeHydration(id, isVisible: isVisible) else { return false }
        surface = .home(id)
        return true
    }

}

/// When rows found in the background join the list.
enum CommandBarLandings {
    /// Long enough to mean the person stopped typing for a moment.
    static let pause: Double = 0.15
    /// Nobody types for longer than this without seeing new results.
    static let longestWait: Double = 0.5

    static func areDue(now: Double, firstLanding: Double, lastKey: Double) -> Bool {
        now - lastKey >= pause || now - firstLanding >= longestWait
    }
}

/// A shortcut that needs the panel waits for Home's deferred hydration before
/// it enters confirmation, argument or setup mode. Its presentation id keeps
/// a close or newer opening from running yesterday's request.
struct CommandBarDeferredRowShortcut {
    private var pending: (presentationID: UUID, stableKey: String)?

    mutating func schedule(_ stableKey: String, for presentationID: UUID) {
        pending = (presentationID, stableKey)
    }

    mutating func cancel() {
        pending = nil
    }

    func key(for presentationID: UUID) -> String? {
        pending?.presentationID == presentationID ? pending?.stableKey : nil
    }

    mutating func take(for presentationID: UUID) -> String? {
        guard pending?.presentationID == presentationID else { return nil }
        defer { pending = nil }
        return pending?.stableKey
    }
}

private extension CommandBarPresentationLifecycle.Surface {
    var isLoadingHome: Bool {
        if case .loadingHome = self { return true }
        return false
    }
}

/// One searchable row offered to the command bar's ranking pass. `boost`
/// carries whatever the caller wants to privilege (usage, pinning) so the
/// ranking itself stays a pure function of text.
struct CommandBarCandidate {
    let index: Int
    /// Already folded, so a long list is not re-folded on every keystroke.
    let normalizedTitle: String
    let normalizedKeywords: String
    /// A deliberate preference, such as an alias or learned query choice,
    /// leads ordinary textual matches.
    let priority: Int
    let boost: Int
    /// Bento: launcher — deep sources (history, bookmarks, contacts) only
    /// count literal matches: a typo-rescue across thousands of URLs is noise.
    var requiresLiteralMatch = false
    /// Bento: pinned by the person. A pin only breaks ties in ranking, but the
    /// relative quality cutoff must never hide it.
    var isPinned = false
    /// Bento: launcher — the same title and keywords, measured once per
    /// opening; nil means they are measured on the spot.
    var prepared: CommandBarPreparedText?

    init(index: Int,
         title: String,
         keywords: String = "",
         priority: Int = 0,
         boost: Int = 0) {
        self.init(index: index,
                  normalizedTitle: CommandBarSearch.normalized(title),
                  normalizedKeywords: CommandBarSearch.normalized(keywords),
                  priority: priority,
                  boost: boost)
    }

    init(index: Int,
         normalizedTitle: String,
         normalizedKeywords: String,
         priority: Int = 0,
         boost: Int = 0) {
        self.index = index
        self.normalizedTitle = normalizedTitle
        self.normalizedKeywords = normalizedKeywords
        self.priority = priority
        self.boost = boost
    }
}

/// Bento: launcher — a row's folded text, measured once. The ranking reads
/// these on every keystroke; building them there was most of a keystroke's
/// cost on a pool of thousands.
final class CommandBarPreparedText {
    let title: String
    let keywords: String
    /// The letters and digits the row contains, one bit each.
    let mask: UInt64
    /// The other characters it contains, hashed to a bit each. All ones when
    /// the text is not simple, so it never rules the row out.
    let wideMask: UInt64
    /// Set when comparing bytes gives the same answer as comparing
    /// characters, which is what lets the ranking skip `String` entirely.
    /// The packed fields below are only filled in then.
    let isSimple: Bool
    /// The title, a space and the keywords as UTF-8, or just the title.
    fileprivate let bytes: [UInt8]
    fileprivate let words: [LauncherFuzzy.PackedWord]
    fileprivate let titleLength: Int
    /// The letters and digits that start the title words `wordStartChunks`
    /// reads. Other characters can start one too, and have no bit.
    fileprivate let titleInitials: UInt64
    fileprivate let titleWords: Int
    /// The row's kind, worked out once instead of on every keystroke.
    var source: CommandBarSource?
    /// The row's place among its feature's rows, for the same reason.
    var featureRole: CommandBarSearch.FeatureRole?

    /// The same text as characters, for what bytes cannot answer. Most rows
    /// never need it.
    fileprivate struct Characters {
        let haystack: String
        let words: [Substring]
        let isASCII: Bool
    }
    fileprivate private(set) lazy var characters: Characters = {
        let haystack = Self.joined(title, keywords)
        return Characters(haystack: haystack,
                          words: haystack.split(separator: " "),
                          isASCII: haystack.utf8.allSatisfy { $0 < 0x80 })
    }()

    init(title: String, keywords: String) {
        self.title = title
        self.keywords = keywords
        let haystack = Self.joined(title, keywords)
        let titleWords = title.isEmpty ? 0 : title.utf8.reduce(1) { $1 == 0x20 ? $0 + 1 : $0 }
        let titleLength = title.utf8.count
        let bytes = Array(haystack.utf8)
        let words = bytes.withUnsafeBufferPointer(LauncherFuzzy.packedWords)
        mask = words.reduce(0) { $0 | $1.mask } & ~LauncherFuzzy.PackedWord.wide
        self.titleWords = titleWords
        self.titleLength = titleLength
        // A title with stray spaces counts more words than it has. Folding
        // never leaves one, so it is left to the characters.
        let packedTitleWords = words.reduce(0) { Int($1.start) < titleLength ? $0 + 1 : $0 }
        guard packedTitleWords == titleWords, let wideMask = CommandBarSearch.simpleWideMask(haystack) else {
            isSimple = false
            self.wideMask = .max
            (self.bytes, self.words, titleInitials) = ([], [], 0)
            return
        }
        isSimple = true
        self.wideMask = wideMask
        self.bytes = bytes
        self.words = words
        titleInitials = words.prefix(min(titleWords, LauncherFuzzy.wordLimit))
            .reduce(0) { $0 | CommandBarSearch.initialBit(bytes[Int($1.start)]) }
    }

    private static func joined(_ title: String, _ keywords: String) -> String {
        keywords.isEmpty ? title : title + " " + keywords
    }
}

extension CommandBarPreparedText {
    struct WordHit {
        /// The word's place in the title, or nil when only the keywords have it.
        let titleWord: Int?
        let isWhole: Bool
    }

    /// The best word of this row that starts with `word`: a whole title word,
    /// then the start of one, then a keyword.
    func hit(_ word: [UInt8]) -> WordHit? {
        let bytes = isSimple ? self.bytes : Array(Self.joined(title, keywords).utf8)
        let words = isSimple ? self.words : bytes.withUnsafeBufferPointer(LauncherFuzzy.packedWords)
        let titleEnd = isSimple ? titleLength : title.utf8.count
        var best: WordHit?
        for (index, candidate) in words.enumerated() {
            let start = Int(candidate.start), count = Int(candidate.count)
            let isTitle = start < titleEnd
            // Past the title, one hit there or any keyword settles it.
            if !isTitle, best != nil { break }
            guard count >= word.count, bytes[start] == word[0],
                  bytes[start..<(start + word.count)].elementsEqual(word) else { continue }
            // "display" is the whole of "Displays" too.
            let isWhole = count == word.count || (count == word.count + 1 && bytes[start + word.count] == 0x73)
            if isTitle, isWhole { return WordHit(titleWord: index, isWhole: true) }
            if best == nil { best = WordHit(titleWord: isTitle ? index : nil, isWhole: isWhole) }
        }
        return best
    }
}

/// Bento: launcher — a list of rows laid out for one scan per keystroke. The
/// masks sit together, so most rows are ruled out without being touched.
struct CommandBarSearchRows {
    private struct Masks {
        let letters: UInt64
        let wide: UInt64
    }
    private let masks: [Masks]
    private let texts: [CommandBarPreparedText?]
    private let literal: [Bool]
    /// Rows without a prepared text, which the scan leaves to the caller:
    /// what they answer to changes with every keystroke.
    let unprepared: [Int]

    /// `literalSources` are the kinds of row that only count literal matches.
    init(_ texts: [CommandBarPreparedText?], literalSources: Set<CommandBarSource> = []) {
        self.texts = texts
        masks = texts.map { Masks(letters: $0?.mask ?? 0, wide: $0?.wideMask ?? 0) }
        // Rows of one kind come together, so the set is asked once per run.
        var lastSource: CommandBarSource?
        var lastIsLiteral = false
        literal = texts.map { text in
            let source = text?.source
            if source != lastSource {
                lastSource = source
                lastIsLiteral = source.map(literalSources.contains) ?? false
            }
            return lastIsLiteral
        }
        unprepared = texts.indices.filter { texts[$0] == nil }
    }

    func text(_ row: Int) -> CommandBarPreparedText? { texts[row] }

    /// Every prepared row the query matches, in order. Inside one category
    /// the literal sources allow typos like any other.
    func matches(_ query: CommandBarSearchQuery,
                 allowingTypos: Bool = false) -> [(row: Int, match: CommandBarSearchQuery.Match)] {
        var result: [(row: Int, match: CommandBarSearchQuery.Match)] = []
        masks.withUnsafeBufferPointer { masks in
            for row in masks.indices {
                let literalOnly = !allowingTypos && literal[row]
                guard query.mayMatch(letters: masks[row].letters, wide: masks[row].wide, literalOnly: literalOnly),
                      let text = texts[row],
                      let match = query.match(text, literalOnly: literalOnly) else { continue }
                result.append((row, match))
            }
        }
        return result
    }
}

/// Bento: launcher — what was typed, measured once per keystroke rather than
/// once per row: the ranking asks every row about the same few letters.
struct CommandBarSearchQuery {
    /// What the text alone is worth, before usage or preferences.
    struct Match: Equatable {
        let score: Int
        let tier: Int
        /// Too loose to keep once some other row is a strong match.
        let isWeak: Bool
    }

    /// Measurements only, with the text itself in `tokenTexts`, so reading
    /// one in the scan never touches a reference count.
    private struct Token {
        let start: Int
        let length: Int
        /// Characters, not bytes.
        let count: Int
        let isASCII: Bool
        /// Digit tokens are values, never typos.
        let isFuzzy: Bool
        let mask: UInt64
        let wideMask: UInt64
        let initialBit: UInt64
        /// A row missing a letter of a token cannot match it; a long token
        /// may lose one letter to a typo.
        let allowance: Int
        /// The same for a row that only counts literal matches.
        let literalAllowance: Int
    }

    let text: String
    private let bytes: [UInt8]
    private let tokens: [Token]
    private let tokenTexts: [String]
    private let isASCII: Bool
    private let isSimple: Bool
    /// The bytes compared against word initials.
    private let letters: [UInt8]

    init(_ query: String) {
        self.init(normalized: CommandBarSearch.normalized(query))
    }

    init(normalized text: String) {
        self.text = text
        let bytes = Array(text.utf8)
        self.bytes = bytes
        isASCII = bytes.allSatisfy { $0 < 0x80 }
        let isSimple = CommandBarSearch.simpleWideMask(text) != nil
        self.isSimple = isSimple
        letters = bytes.filter { $0 != 0x20 }
        let parts = text.split(separator: " ")
        tokenTexts = parts.map(String.init)
        tokens = parts.map { part in
            let isFuzzy = !part.allSatisfy(\.isNumber)
            let count = part.count
            let allowance = isFuzzy && count >= 4 ? 1 : 0
            return Token(start: text.utf8.distance(from: text.startIndex, to: part.startIndex),
                         length: part.utf8.count,
                         count: count,
                         isASCII: part.utf8.allSatisfy { $0 < 0x80 },
                         isFuzzy: isFuzzy,
                         mask: LauncherFuzzy.characterMask(part),
                         wideMask: isSimple ? CommandBarSearch.simpleWideMask(part) ?? 0 : 0,
                         initialBit: part.utf8.first.map(CommandBarSearch.initialBit) ?? 0,
                         allowance: allowance,
                         literalAllowance: isSimple ? 0 : allowance)
        }
    }

    /// False only for a row that cannot match, from its masks alone.
    @inline(__always)
    fileprivate func mayMatch(letters: UInt64, wide: UInt64, literalOnly: Bool) -> Bool {
        for token in tokens {
            let missing = (token.mask & ~letters).nonzeroBitCount + (token.wideMask & ~wide).nonzeroBitCount
            if missing > (literalOnly ? token.literalAllowance : token.allowance) { return false }
        }
        return true
    }

    func mayMatch(_ text: CommandBarPreparedText, literalOnly: Bool) -> Bool {
        mayMatch(letters: text.mask, wide: text.wideMask, literalOnly: literalOnly)
    }

    /// Nil when the row does not match. Whole-query hits on the title
    /// dominate, then per-token quality (whole word > word prefix >
    /// substring > subsequence > one typo).
    func match(_ text: CommandBarPreparedText, literalOnly: Bool = false) -> Match? {
        guard !bytes.isEmpty else { return nil }
        guard isSimple, text.isSimple else { return matchCharacters(text, literalOnly: literalOnly) }
        return bytes.withUnsafeBufferPointer { query in
            text.bytes.withUnsafeBufferPointer { row in
                text.words.withUnsafeBufferPointer { words in
                    matchBytes(Packed(text: text, query: query, row: row, words: words), literalOnly: literalOnly)
                }
            }
        }
    }

    // MARK: Bytes

    private struct Packed {
        let text: CommandBarPreparedText
        let query: UnsafeBufferPointer<UInt8>
        let row: UnsafeBufferPointer<UInt8>
        let words: UnsafeBufferPointer<LauncherFuzzy.PackedWord>

        @inline(__always)
        func word(_ word: LauncherFuzzy.PackedWord) -> UnsafeBufferPointer<UInt8> {
            UnsafeBufferPointer(rebasing: row[Int(word.start)..<Int(word.start + word.count)])
        }

        @inline(__always)
        func token(_ token: Token) -> UnsafeBufferPointer<UInt8> {
            UnsafeBufferPointer(rebasing: query[token.start..<(token.start + token.length)])
        }
    }

    private func matchBytes(_ packed: Packed, literalOnly: Bool) -> Match? {
        let text = packed.text, row = packed.row, query = packed.query
        var score = 0
        // The whole query can only appear where every token does, so a row
        // any token reached loosely skips looking for it.
        var isLiteral = true
        for index in tokens.indices {
            let token = tokens[index]
            let literal = Self.literalScore(packed.token(token), in: packed)
            if literal > 0 {
                score += literal
                continue
            }
            isLiteral = false
            let loose = token.isASCII
                ? looseScore(index, in: packed, literalOnly: literalOnly)
                : looseScore(index, in: text, literalOnly: literalOnly)
            guard let loose, !literalOnly || loose >= 44 else { return nil }
            score += loose
        }

        let tier: Int
        if isLiteral, text.titleLength >= query.count, Self.equal(row, 0, query) {
            let isWhole = text.titleLength == query.count
            score += isWhole ? 1200 : 900
            tier = isWhole ? 5 : 4
        } else {
            let initials = titleInitials(packed)
            if initials == .whole {
                score += 850
                tier = 4
            } else if isLiteral, Self.contains(row, 0, text.titleLength, query) {
                score += 700
                tier = initials == .prefix ? 4 : 3
            } else if isLiteral, row.count > text.titleLength,
                      Self.contains(row, text.titleLength + 1, row.count, query) {
                score += 350
                tier = initials == .prefix ? 4 : 2
            } else {
                tier = initials == .prefix ? 4 : 1
            }
        }
        let isWeak = CommandBarSearch.isWeakMatch(tier: tier, textScore: score, tokenCount: tokens.count)
            && !isTitleWordTypo(packed)
        return Match(score: score, tier: tier, isWeak: isWeak)
    }

    /// A whole word, a word prefix, anywhere, or 0 when the row never spells
    /// the token out.
    @inline(__always)
    private static func literalScore(_ token: UnsafeBufferPointer<UInt8>, in packed: Packed) -> Int {
        let row = packed.row
        let last = row.count - token.count
        guard last >= 0 else { return 0 }
        let first = token[0]
        var best = 0
        var start = 0
        while start <= last {
            if row[start] == first, equal(row, start, token) {
                if start == 0 || row[start - 1] == 0x20 {
                    if start == last || row[start + token.count] == 0x20 { return 140 }
                    best = 80
                } else if best == 0 {
                    best = 44
                }
            }
            start += 1
        }
        return best
    }

    @inline(__always)
    private static func equal(_ bytes: UnsafeBufferPointer<UInt8>, _ start: Int,
                              _ other: UnsafeBufferPointer<UInt8>) -> Bool {
        var index = 0
        while index < other.count {
            if bytes[start + index] != other[index] { return false }
            index += 1
        }
        return true
    }

    private static func contains(_ bytes: UnsafeBufferPointer<UInt8>, _ lower: Int, _ upper: Int,
                                 _ other: UnsafeBufferPointer<UInt8>) -> Bool {
        var start = lower
        while start + other.count <= upper {
            if bytes[start] == other[0], equal(bytes, start, other) { return true }
            start += 1
        }
        return false
    }

    /// `looseScore(_:in:literalOnly:)` below, for an ASCII token over bytes.
    private func looseScore(_ index: Int, in packed: Packed, literalOnly: Bool) -> Int? {
        let token = tokens[index]
        guard token.isFuzzy, token.count >= 2 else { return nil }
        let text = packed.text
        let needle = packed.token(token)
        if token.initialBit & ~text.titleInitials == 0 {
            let limit = min(text.titleWords, LauncherFuzzy.wordLimit, packed.words.count)
            if let chunks = LauncherFuzzy.wordStartChunks(
                needle, in: packed.row, words: UnsafeBufferPointer(rebasing: packed.words[..<limit])),
               !literalOnly || chunks.isAcronymFromStart {
                return chunks.isAcronymFromStart ? 100 : (chunks.isAcronym ? 70 : 60)
            }
        }
        guard token.count >= 3, !literalOnly else { return nil }
        var isTypo = false
        for word in packed.words {
            let missing = token.mask & ~word.mask
            if missing == 0, word.count >= token.length, Self.isSubsequence(needle, of: packed.word(word)) {
                return 24
            }
            if !isTypo { isTypo = isTypoOf(index, word, in: packed, transposedOnly: token.count < 4) }
        }
        return isTypo ? 16 : nil
    }

    private static func isSubsequence(_ needle: UnsafeBufferPointer<UInt8>,
                                      of word: UnsafeBufferPointer<UInt8>) -> Bool {
        var next = 0
        for byte in word where byte == needle[next] {
            next += 1
            if next == needle.count { return true }
        }
        return false
    }

    /// Whether an ASCII token is one edit from a word. Short tokens only
    /// count a swap.
    @inline(__always)
    private func isTypoOf(_ index: Int, _ word: LauncherFuzzy.PackedWord, in packed: Packed,
                          transposedOnly: Bool = false) -> Bool {
        let token = tokens[index]
        let missing = token.mask & ~word.mask
        guard missing & (missing &- 1) == 0 else { return false }
        if transposedOnly {
            return missing == 0 && Int(word.count) == token.length
                && CommandBarSearch.adjacentTransposition(packed.token(token), packed.word(word))
        }
        guard word.mask & LauncherFuzzy.PackedWord.wide == 0 else {
            return CommandBarSearch.withinOneEdit(tokenTexts[index],
                                                  String(decoding: packed.word(word), as: UTF8.self))
        }
        return abs(Int(word.count) - token.length) <= 1
            && CommandBarSearch.oneEditApart(packed.token(token), packed.word(word))
    }

    private enum Initials { case none, prefix, whole }

    /// `LauncherFuzzy.isInitials` and `hasInitialsPrefix` in one pass.
    private func titleInitials(_ packed: Packed) -> Initials {
        guard letters.count >= 2 else { return .none }
        let text = packed.text
        guard isASCII else {
            guard LauncherFuzzy.hasInitialsPrefix(self.text, of: text.title) else { return .none }
            return LauncherFuzzy.isInitials(self.text, of: text.title) ? .whole : .prefix
        }
        guard letters.count <= text.titleWords else { return .none }
        for index in letters.indices where packed.row[Int(packed.words[index].start)] != letters[index] {
            return .none
        }
        return letters.count == text.titleWords ? .whole : .prefix
    }

    /// Whether some token is a near miss of a whole title word.
    private func isTitleWordTypo(_ packed: Packed) -> Bool {
        for index in tokens.indices where tokens[index].count >= 3 {
            for word in packed.words.prefix(packed.text.titleWords) {
                let isTypo = tokens[index].isASCII
                    ? isTypoOf(index, word, in: packed)
                    : CommandBarSearch.withinOneEdit(tokenTexts[index],
                                                     String(decoding: packed.word(word), as: UTF8.self))
                if isTypo { return true }
            }
        }
        return false
    }

    // MARK: Characters

    /// The same match for text where one character can be several bytes or
    /// be spelled two ways: combining marks, joined emoji, control characters.
    private func matchCharacters(_ text: CommandBarPreparedText, literalOnly: Bool) -> Match? {
        var score = 0
        for index in tokens.indices {
            guard let tokenScore = literalScore(index, in: text)
                    ?? looseScore(index, in: text, literalOnly: literalOnly) else { return nil }
            if literalOnly, tokenScore < 44 { return nil }
            score += tokenScore
        }

        let title = text.title, keywords = text.keywords, query = self.text
        if title == query {
            score += 1200
        } else if title.hasPrefix(query) {
            score += 900
        } else if LauncherFuzzy.isInitials(query, of: title) {
            // Bento: launcher — initials of the whole title.
            score += 850
        } else if title.contains(query) {
            score += 700
        } else if !keywords.isEmpty, keywords.contains(query) {
            score += 350
        }
        let tier = CommandBarSearch.matchTier(title: title, keywords: keywords, query: query)
        let isWeak = CommandBarSearch.isWeakMatch(tier: tier, textScore: score, tokenCount: tokens.count)
            && !isTitleWordTypo(title)
        return Match(score: score, tier: tier, isWeak: isWeak)
    }

    private func isTitleWordTypo(_ title: String) -> Bool {
        let words = title.split(separator: " ")
        return tokens.indices.contains { index in
            tokens[index].count >= 3
                && words.contains { CommandBarSearch.withinOneEdit(tokenTexts[index], String($0)) }
        }
    }

    private func literalScore(_ index: Int, in text: CommandBarPreparedText) -> Int? {
        let token = tokenTexts[index]
        let characters = text.characters
        // In ASCII one byte is one character, so bytes can be compared and
        // grapheme breaking skipped.
        let ascii = characters.isASCII && tokens[index].isASCII
        var best: Int?
        for word in characters.words {
            if ascii {
                if word.utf8.elementsEqual(token.utf8) { return 140 }
                if word.utf8.starts(with: token.utf8) { best = 80 }
            } else {
                if word == token { return 140 }
                if word.hasPrefix(token) { best = 80 }
            }
        }
        if best == nil, ascii ? Self.containsBytes(characters.haystack, token) : characters.haystack.contains(token) {
            best = 44
        }
        return best
    }

    private static func containsBytes(_ haystack: String, _ needle: String) -> Bool {
        let haystack = Array(haystack.utf8), needle = Array(needle.utf8)
        return haystack.withUnsafeBufferPointer { haystack in
            needle.withUnsafeBufferPointer { contains(haystack, 0, haystack.count, $0) }
        }
    }

    private func looseScore(_ index: Int, in text: CommandBarPreparedText, literalOnly: Bool) -> Int? {
        let measured = tokens[index], token = tokenTexts[index]
        let words = text.characters.words
        // Bento: launcher — initials and word starts. "vsc" is Visual Studio
        // Code and "gchr" Google Chrome: the letters a hand types for a long
        // name, each run starting a word in order, read on the title only.
        // Initials from the first word read as deliberate as a prefix; looser
        // runs sit just under it.
        if measured.isFuzzy, measured.count >= 2,
           let chunks = LauncherFuzzy.wordStartChunks(token, in: words.prefix(text.titleWords)),
           !literalOnly || chunks.isAcronymFromStart {
            return chunks.isAcronymFromStart ? 100 : (chunks.isAcronym ? 70 : 60)
        }
        // Fuzzy passes only rescue typing mistakes, so they need some length
        // to bite on; two letters matching half the catalog helps no one.
        guard measured.isFuzzy, measured.count >= 3, !literalOnly else { return nil }
        // In ASCII a byte is a character, even where `String` joins a return
        // and a line feed into one.
        let ascii = text.characters.isASCII && measured.isASCII
        if ascii {
            let needle = Array(token.utf8), words = words.map { Array($0.utf8) }
            func anyWord(_ isMatch: (UnsafeBufferPointer<UInt8>, UnsafeBufferPointer<UInt8>) -> Bool) -> Bool {
                needle.withUnsafeBufferPointer { needle in
                    words.contains { $0.withUnsafeBufferPointer { isMatch(needle, $0) } }
                }
            }
            if anyWord(Self.isSubsequence) { return 24 }
            if anyWord({ $1.count == measured.count && CommandBarSearch.adjacentTransposition($0, $1) }) { return 16 }
            guard measured.count >= 4 else { return nil }
            return anyWord { abs($1.count - measured.count) <= 1 && CommandBarSearch.oneEditApart($0, $1) } ? 16 : nil
        }
        if words.contains(where: { CommandBarSearch.isSubsequence(token, of: String($0)) }) { return 24 }
        if words.contains(where: { CommandBarSearch.isAdjacentTransposition(token, String($0)) }) { return 16 }
        guard measured.count >= 4 else { return nil }
        return words.contains { CommandBarSearch.withinOneEdit(token, String($0)) } ? 16 : nil
    }
}

/// Pure text matching and ranking for the command bar. The shape follows the
/// clipboard search (fold, tokenize, score, stable ties) so both searches feel
/// like the same app, but typing mistakes must not break this one: a token
/// also matches as an in-order subsequence of a word ("brlho" finds "brilho")
/// and, as a last resort, within one edit of a word ("birlho" too).
enum CommandBarSearch {
    /// A leading colon scopes the global search to emoji. The marker is not
    /// part of the text being matched, so `:fire` finds the same emoji as
    /// `fire` inside the Emoji category.
    static func emojiQuery(from query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(":") else { return nil }
        return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    /// Case, accent and width differences never matter. Folded without a
    /// locale on purpose: Turkish lowercases a capital I to a dotless one, so
    /// a locale-aware fold would stop "insta" from finding a title that begins
    /// with that letter on a Mac set to Turkish.
    static func normalized(_ value: String) -> String {
        if let plain = normalizedASCII(value) { return plain }
        let folded = strippingInvisibles(value)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: nil)
            .lowercased()
        // Splitting on any whitespace — not just the ASCII space — treats the
        // full-width space (U+3000) that some input methods produce the same
        // as the half-width one, so "bd　123" folds like "bd 123".
        return folded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The same fold for printable ASCII, which is most of what is indexed
    /// and typed: lower case and single spaces, without Foundation. Nil for
    /// anything else.
    private static func normalizedASCII(_ value: String) -> String? {
        var value = value
        return value.withUTF8 { bytes -> String? in
            guard bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return nil }
            return String(unsafeUninitializedCapacity: bytes.count) { output in
                var count = 0
                var needsSpace = false
                for byte in bytes {
                    if byte == 0x20 {
                        needsSpace = count > 0
                        continue
                    }
                    if needsSpace {
                        output[count] = 0x20
                        count += 1
                        needsSpace = false
                    }
                    output[count] = byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
                    count += 1
                }
                return count
            }
        }
    }

    /// Drops the characters that take up no space and that nobody can type:
    /// direction marks, zero-width joiners, soft hyphens. At least one widely
    /// installed app carries a left-to-right mark in front of its name, and a
    /// single invisible character was enough to stop the app from being an
    /// exact match for its own name and sink it below everything else.
    static func strippingInvisibles(_ value: String) -> String {
        guard value.unicodeScalars.contains(where: isInvisible) else { return value }
        return String(String.UnicodeScalarView(value.unicodeScalars.filter { !isInvisible($0) }))
    }

    /// Every format character sits above this point, so plain text never pays
    /// for the lookup.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x00AD && scalar.properties.generalCategory == .format
    }

    /// The Latin spellings an ideographic title also answers to. The pinyin
    /// comes back run together, the way it is typed, plus its initials. A
    /// title without a Han character gets nothing because romanizing it would
    /// only repeat the title.
    static func pinyinKeywords(_ title: String) -> String {
        let romanized = NSMutableString(string: title)
        guard CFStringTransform(romanized, nil, kCFStringTransformMandarinLatin, false),
              romanized as String != title else { return "" }
        CFStringTransform(romanized, nil, kCFStringTransformStripDiacritics, false)
        let syllables = (romanized as String)
            .split { !$0.isLetter && !$0.isNumber }
            .map { $0.lowercased() }
        guard !syllables.isEmpty else { return "" }
        let joined = syllables.joined()
        let initials = String(syllables.compactMap(\.first))
        return joined == initials ? joined : joined + " " + initials
    }

    static func applicationKeywords(title: String,
                                    diskName: String,
                                    alternateNames: [String]) -> String {
        var names = alternateNames
        if !diskName.isEmpty, normalized(diskName) != normalized(title) {
            names.append(diskName)
        }
        let pinyin = pinyinKeywords(title)
        if !pinyin.isEmpty { names.append(pinyin) }
        return names.joined(separator: " ")
    }

    /// Whether the query names the verb of a format like "Quit %@". Used to
    /// keep a heavy, rare command out of the list until it is asked for, in
    /// every language: the verb is whatever the format says around the name,
    /// and languages written without spaces match by containment.
    static func matchesVerb(_ query: String, in formats: [String]) -> Bool {
        formats.contains { format in
            if matchesVerb(query, in: format) { return true }
            // Japanese can place the verb directly after the app name. Match
            // the format's fixed ends too, without admitting a name alone.
            let pieces = format.components(separatedBy: "%@")
            guard pieces.count == 2 else { return false }
            let prefix = normalized(pieces[0]), suffix = normalized(pieces[1])
            guard !prefix.isEmpty || !suffix.isEmpty else { return false }
            let text = normalized(query)
            return text.hasPrefix(prefix) && text.hasSuffix(suffix)
        }
    }

    static func matchesVerb(_ query: String, in format: String) -> Bool {
        let verb = normalized(format.replacingOccurrences(of: "%@", with: " "))
            .trimmingCharacters(in: .whitespaces)
        guard !verb.isEmpty else { return false }
        let normalizedQuery = normalized(query)
        guard !normalizedQuery.isEmpty else { return false }
        for token in normalizedQuery.split(separator: " ").map(String.init) where token.count >= 2 {
            for word in verb.split(separator: " ").map(String.init) {
                if word.hasPrefix(token) || token.hasPrefix(word) { return true }
            }
            // Japanese, Chinese and Korean write the verb against the name
            // with no space to split on.
            if verb.contains(token) { return true }
        }
        return false
    }

    /// Where a color typed on its own goes in the list. It leads, unless a row
    /// already there spells what was typed: "#1234" is also an issue number
    /// and "#cafe" a channel someone copied, and Return must still reach
    /// those. The swatch then sits right under the first row.
    static func colorPreviewIndex(rowTitles: [String], query: String) -> Int {
        let typed = normalized(query)
        guard !typed.isEmpty else { return 0 }
        return rowTitles.contains { normalized($0).contains(typed) } ? 1 : 0
    }

    static func matches(title: String, keywords: String = "", query: String) -> Bool {
        score(title: title, keywords: keywords, query: query) != nil
    }

    /// Nil when the query does not match; otherwise a comparable score.
    static func score(title: String, keywords: String = "", query: String) -> Int? {
        score(normalizedTitle: normalized(title),
              normalizedKeywords: normalized(keywords),
              normalizedQuery: normalized(query))
    }

    /// The same score, over text that is already folded.
    static func score(normalizedTitle: String,
                      normalizedKeywords: String,
                      normalizedQuery: String) -> Int? {
        CommandBarSearchQuery(normalized: normalizedQuery)
            .match(CommandBarPreparedText(title: normalizedTitle, keywords: normalizedKeywords))?.score
    }

    /// The bit a word's first byte sets in `titleInitials`, or 0 for one
    /// that is neither a letter nor a digit and so rules nothing out.
    fileprivate static func initialBit(_ byte: UInt8) -> UInt64 {
        switch byte {
        case 0x61...0x7A: return 1 << UInt64(byte - 0x61)
        case 0x30...0x39: return 1 << UInt64(26 + byte - 0x30)
        default: return 0
        }
    }

    /// The hashed non-ASCII characters of a text whose bytes can stand in for
    /// its characters, or nil when they cannot. Every character must be one
    /// scalar with one spelling, so nothing can join on to a neighbour
    /// ("e" + an accent) or equal something written differently. Marks,
    /// format and control characters fail that, as do joined emoji.
    fileprivate static func simpleWideMask<S: StringProtocol>(_ text: S) -> UInt64? {
        var isASCII = true
        for byte in text.utf8 {
            if byte >= 0x80 {
                isASCII = false
            } else if byte < 0x20 || byte == 0x7F {
                return nil
            }
        }
        guard !isASCII else { return 0 }
        var mask: UInt64 = 0
        var scalars = 0
        for scalar in text.unicodeScalars {
            scalars += 1
            guard !scalar.isASCII else { continue }
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark, .format, .control, .surrogate,
                 .privateUse, .unassigned:
                return nil
            default:
                mask |= 1 << UInt64((scalar.value &* 0x9E37_79B1) >> 26)
            }
        }
        guard scalars == text.count,
              text.precomposedStringWithCanonicalMapping.unicodeScalars.elementsEqual(text.unicodeScalars)
        else { return nil }
        return mask
    }

    /// A match with everything the caller privileges added, ready to order.
    struct RankedRow {
        /// Where the caller put the row. Ties keep this order.
        let position: Int
        let priority: Int
        let tier: Int
        let score: Int
        let isWeak: Bool
        let isPinned: Bool

        init(_ match: CommandBarSearchQuery.Match, position: Int, priority: Int, boost: Int, isPinned: Bool) {
            self.position = position
            self.priority = priority
            tier = match.tier
            score = match.score + boost
            isWeak = match.isWeak
            self.isPinned = isPinned
        }
    }

    /// Indexes of the matching candidates, best first. Deliberate preferences
    /// lead match quality; ties keep the caller's order so equally good rows
    /// stay where the catalog put them.
    static func rankedIndexes(candidates: [CommandBarCandidate], matching query: String) -> [Int] {
        let query = CommandBarSearchQuery(query)
        var rows: [RankedRow] = []
        for (position, candidate) in candidates.enumerated() {
            let text: CommandBarPreparedText
            if let prepared = candidate.prepared {
                guard query.mayMatch(prepared, literalOnly: candidate.requiresLiteralMatch) else { continue }
                text = prepared
            } else {
                text = CommandBarPreparedText(title: candidate.normalizedTitle,
                                              keywords: candidate.normalizedKeywords)
            }
            guard let match = query.match(text, literalOnly: candidate.requiresLiteralMatch) else { continue }
            rows.append(RankedRow(match, position: position, priority: candidate.priority,
                                  boost: candidate.boost, isPinned: candidate.isPinned))
        }
        return ranked(rows).map { candidates[rows[$0].position].index }
    }

    /// Indexes into `rows`, best first, without the rows the cutoff drops.
    static func ranked(_ rows: [RankedRow]) -> [Int] {
        // Bento: polish — a relative cutoff. Once some row's title spells the
        // query (exact, prefix, initials or a literal run), rows that matched
        // only loosely (scattered word starts, subsequences, typos) are noise
        // under it: "vsc" is Visual Studio Code, not also "Invert vertical
        // scrolling", Displays and Keyboard. Rows chosen on purpose (a name,
        // a learned habit) are never cut.
        let hasStrongMatch = rows.contains { $0.tier >= strongMatchTier }
        return rows.withUnsafeBufferPointer { rows in
            rows.indices
                .filter { !hasStrongMatch || !rows[$0].isWeak || rows[$0].priority > 0 || rows[$0].isPinned }
                .sorted {
                    let first = rows[$0], second = rows[$1]
                    if first.priority != second.priority { return first.priority > second.priority }
                    if first.tier != second.tier { return first.tier > second.tier }
                    if first.score != second.score { return first.score > second.score }
                    return first.position < second.position
                }
        }
    }

    /// The feature a row belongs to, and its turn among that feature's rows.
    struct FeatureRole {
        let feature: Substring
        let turn: Int
    }

    static func featureRole(ofRowID id: String) -> FeatureRole? {
        if id.hasPrefix("settings.feature.") {
            return FeatureRole(feature: id.dropFirst("settings.feature.".count), turn: 2)
        }
        if id.hasPrefix("settings.") {
            let page = id.dropFirst("settings.".count)
            return page.contains(".") ? nil : FeatureRole(feature: page, turn: 2)
        }
        if id.hasPrefix("toggle.") {
            let name = id.dropFirst("toggle.".count)
            return FeatureRole(feature: name.split(separator: ".", maxSplits: 1).first ?? name, turn: 0)
        }
        guard id.hasPrefix("action.") else { return nil }
        let name = id.dropFirst("action.".count)
        guard let dot = name.firstIndex(of: ".") else { return FeatureRole(feature: name, turn: 0) }
        return FeatureRole(feature: name[..<dot], turn: 1)
    }

    /// A feature's own rows keep one order whatever their titles score: its
    /// main command, then its presets, then its Settings page. Ranked by title
    /// alone, the page named exactly like the feature led, the presets that
    /// start with its name came next, and the switch the person came for was
    /// last. The rows trade places among the slots they already hold, so
    /// nothing else moves, and a row chosen on purpose, by a name or a habit,
    /// keeps its place while the rest still keep their order around it.
    /// A feature's generated switch counts as its main command, and a page
    /// of its own, named as the feature is, as its Settings page.
    /// `id` and `priority` read a candidate by its index.
    static func featureOrdered(_ ranked: [Int], id: (Int) -> String, priority: (Int) -> Int) -> [Int] {
        featureOrdered(ranked, role: { featureRole(ofRowID: id($0)) }, priority: priority)
    }

    /// The same for a caller that already knows each row's role.
    static func featureOrdered(_ ranked: [Int], role: (Int) -> FeatureRole?,
                               priority: (Int) -> Int) -> [Int] {
        var slots: [Substring: [Int]] = [:]
        for (position, index) in ranked.enumerated() where priority(index) == 0 {
            guard let role = role(index) else { continue }
            slots[role.feature, default: []].append(position)
        }
        var result = ranked
        for positions in slots.values where positions.count > 1 {
            let members = positions.map { ranked[$0] }
            // Rows with the same turn keep the order they ranked in.
            let ordered = members.enumerated().sorted {
                let first = role($0.element)?.turn ?? 0, second = role($1.element)?.turn ?? 0
                return first != second ? first < second : $0.offset < $1.offset
            }.map(\.element)
            for (slot, index) in zip(positions, ordered) { result[slot] = index }
        }
        return result
    }

    /// The tier from which a row counts as a strong match: its title holds
    /// the whole query literally, or as its initials.
    static let strongMatchTier = 3

    /// A row is a weak match when nothing but its words' loose spellings
    /// matched: no whole-query hit on the title or keywords (tier 1), and on
    /// average less than a word prefix per typed word. A near-miss of a whole
    /// title word is a typo the person meant, not loose noise ("zne" is Zen),
    /// so the query does not call that weak and the cutoff keeps it.
    static func isWeakMatch(tier: Int, textScore: Int, tokenCount: Int) -> Bool {
        tier <= 1 && textScore < 80 * max(1, tokenCount)
    }

    /// Broad text quality is compared before passive signals such as usage and
    /// source preference. Explicit aliases and learned query choices arrive as
    /// priority instead, because they record what the person actually meant.
    fileprivate static func matchTier(title: String, keywords: String, query: String) -> Int {
        if title == query { return 5 }
        if title.hasPrefix(query) { return 4 }
        // Bento: launcher — initials can finish before the title does ("gc").
        if LauncherFuzzy.hasInitialsPrefix(query, of: title) { return 4 }
        if title.contains(query) { return 3 }
        if !keywords.isEmpty, keywords.contains(query) { return 2 }
        return 1
    }

    /// The positions to keep when ids repeat: the first of each, in order.
    /// Two rows with one id is undefined behaviour in a SwiftUI list, and the
    /// list is stitched together from six providers plus whatever the person
    /// saved, so the last word on it belongs somewhere that tests can reach.
    static func firstOccurrences(of ids: [String]) -> [Int] {
        var seen = Set<String>()
        return ids.indices.filter { seen.insert(ids[$0]).inserted }
    }

    /// Character positions of the title the query literally matched, so the
    /// row can show WHY it is there. Only literal hits are marked: a fuzzy
    /// rescue has no honest range to point at, and highlighting a guess reads
    /// worse than highlighting nothing.
    static func highlightOffsets(title: String, query: String) -> Set<Int> {
        let folded = foldedCharacters(title)
        guard !folded.isEmpty else { return [] }
        var offsets = Set<Int>()
        for token in normalized(query).split(separator: " ").map(Array.init) where !token.isEmpty {
            guard let start = firstIndex(of: token, in: folded) else { continue }
            for position in start..<(start + token.count) { offsets.insert(position) }
        }
        return offsets
    }

    /// Folds each character on its own so the folded array stays aligned with
    /// the original, one position per character.
    private static func foldedCharacters(_ value: String) -> [Character] {
        value.map { character in
            // Bento: launcher — most titles are plain letters, and folding each
            // through Foundation was most of marking a row.
            if let ascii = character.asciiValue, ascii != 0x0D, ascii != 0x0A {
                return ascii >= 0x41 && ascii <= 0x5A ? Character(UnicodeScalar(ascii | 0x20)) : character
            }
            let folded = String(character).folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: nil)
            return folded.first ?? character
        }
    }

    private static func firstIndex(of token: [Character], in haystack: [Character]) -> Int? {
        guard token.count <= haystack.count else { return nil }
        // Word starts first: highlighting "set" inside "Reset" when the title
        // also begins with "Settings" would point at the wrong place.
        for start in 0...(haystack.count - token.count) {
            let isWordStart = start == 0 || haystack[start - 1] == " "
            guard isWordStart else { continue }
            if Array(haystack[start..<(start + token.count)]) == token { return start }
        }
        for start in 0...(haystack.count - token.count)
        where Array(haystack[start..<(start + token.count)]) == token {
            return start
        }
        return nil
    }

    static func isSubsequence(_ needle: String, of word: String) -> Bool {
        guard needle.count <= word.count else { return false }
        var position = word.startIndex
        for character in needle {
            guard let found = word[position...].firstIndex(of: character) else { return false }
            position = word.index(after: found)
        }
        return true
    }

    /// True only when one neighboring pair was typed in reverse order.
    static func isAdjacentTransposition(_ first: String, _ second: String) -> Bool {
        adjacentTransposition(Array(first), Array(second))
    }

    fileprivate static func adjacentTransposition<A: RandomAccessCollection, B: RandomAccessCollection>(_ a: A, _ b: B) -> Bool
    where A.Element == B.Element, A.Element: Equatable, A.Index == Int, B.Index == Int {
        guard a.count == b.count else { return false }
        var firstMismatch: Int?
        var swapped = false
        for index in a.indices where a[index] != b[index] {
            guard !swapped else { return false }
            guard let previous = firstMismatch else {
                firstMismatch = index
                continue
            }
            guard index == previous + 1,
                  a[previous] == b[index], a[index] == b[previous] else { return false }
            swapped = true
        }
        return swapped
    }

    /// True when the strings are at most one substitution, insertion,
    /// deletion or adjacent swap apart.
    static func withinOneEdit(_ first: String, _ second: String) -> Bool {
        oneEditApart(Array(first), Array(second))
    }

    fileprivate static func oneEditApart<A: RandomAccessCollection, B: RandomAccessCollection>(_ a: A, _ b: B) -> Bool
    where A.Element == B.Element, A.Element: Equatable, A.Index == Int, B.Index == Int {
        if abs(a.count - b.count) > 1 { return false }
        if a.elementsEqual(b) { return true }
        var i = 0, j = 0
        var edited = false
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                i += 1
                j += 1
                continue
            }
            if edited { return false }
            edited = true
            if a.count == b.count {
                if i + 1 < a.count, j + 1 < b.count, a[i] == b[j + 1], a[i + 1] == b[j] {
                    i += 2
                    j += 2
                } else {
                    i += 1
                    j += 1
                }
            } else if a.count > b.count {
                i += 1
            } else {
                j += 1
            }
        }
        return true
    }
}

/// The small text jobs the bar offers for whatever is selected. Pure, so what
/// a word is and where a preview cuts are pinned by tests instead of being
/// decided again in each caller.
enum CommandBarText {
    /// Words the way a person counts them: runs of anything that is not a
    /// space. Scripts written without spaces (Chinese, Japanese) have no word
    /// gaps to count, so there the character count is the honest answer.
    static func wordCount(_ text: String) -> Int {
        let words = text.split(whereSeparator: \.isWhitespace).count
        return words
    }

    static func characterCount(_ text: String) -> Int {
        text.count
    }

    /// A one-line stand-in for the selection, for the heading that says what
    /// the bar is about to act on. Newlines become spaces so a paragraph does
    /// not take the heading apart.
    static func preview(_ text: String, limit: Int = 44) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > limit else { return flat }
        return String(flat.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Whether changing the case of this text would change anything at all.
    /// A row that visibly does nothing is worse than no row.
    static func changesCase(_ text: String, to transform: (String) -> String) -> Bool {
        transform(text) != text
    }
}

/// The split of "brilho 40" into the verb and its value. Only a trailing bare
/// number counts, and only after some text: a number alone is a search, not a
/// command.
struct CommandBarNumberSplit: Equatable {
    let text: String
    let number: Int?
}

extension CommandBarSearch {
    static func splitTrailingNumber(_ query: String) -> CommandBarNumberSplit {
        let tokens = query.split(separator: " ").map(String.init)
        guard tokens.count >= 2, let last = tokens.last else {
            return CommandBarNumberSplit(text: query.trimmingCharacters(in: .whitespaces), number: nil)
        }
        var digits = last
        if digits.hasSuffix("%") { digits = String(digits.dropLast()) }
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let value = Int(digits) else {
            return CommandBarNumberSplit(text: query.trimmingCharacters(in: .whitespaces), number: nil)
        }
        return CommandBarNumberSplit(text: tokens.dropLast().joined(separator: " "), number: value)
    }

    /// The value typed while the bar asks for a number in place. Accepts an
    /// optional %, rejects everything else, clamps into the command's range.
    static func argumentValue(_ text: String, in range: ClosedRange<Int>) -> Int? {
        var digits = text.trimmingCharacters(in: .whitespaces)
        if digits.hasSuffix("%") { digits = String(digits.dropLast()) }
        guard !digits.isEmpty, digits.count <= 4, digits.allSatisfy(\.isNumber),
              let value = Int(digits) else { return nil }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// How often and how recently one command ran. Query habits reuse it behind
/// keyed digests; the typed query itself is never written anywhere.
struct CommandBarUse: Codable, Equatable {
    var count: Int
    var lastUsed: Double
}

/// Usage bookkeeping behind "the order privileges what the person uses most".
enum CommandBarUsage {
    static let storedIDLimit = 200

    static func decode(_ raw: String?) -> [String: CommandBarUse] {
        guard let raw, let data = raw.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: CommandBarUse].self, from: data)
        else { return [:] }
        return map
    }

    static func encode(_ usage: [String: CommandBarUse]) -> String? {
        guard let data = try? JSONEncoder().encode(usage) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The map after one more run of `id`. Oldest ids fall off past the cap so
    /// the store never grows with the years.
    static func recording(_ usage: [String: CommandBarUse], id: String, now: Double) -> [String: CommandBarUse] {
        var next = usage
        var use = next[id] ?? CommandBarUse(count: 0, lastUsed: now)
        use.count = min(max(use.count, 0), 998) + 1
        use.lastUsed = now
        next[id] = use
        if next.count > storedIDLimit {
            let surplus = next.sorted { $0.value.lastUsed < $1.value.lastUsed }
                .prefix(next.count - storedIDLimit)
            for entry in surplus { next.removeValue(forKey: entry.key) }
        }
        return next
    }

    /// The ranking boost habit earns. Capped well below a literal text hit so
    /// what the person actually typed always beats what they usually run.
    static func boost(for use: CommandBarUse?, now: Double) -> Int {
        guard let use, use.count > 0 else { return 0 }
        let age = max(0, now - use.lastUsed)
        let weight: Int
        switch age {
        case ..<(2 * 3600): weight = 12
        case ..<(48 * 3600): weight = 8
        case ..<(14 * 86400): weight = 5
        default: weight = 2
        }
        return min(use.count, 40) * weight
    }

    /// What an empty bar offers: the most used commands first, then a few
    /// curated ones worth discovering, never more than `limit`.
    static func suggestionIDs(usage: [String: CommandBarUse],
                              available: [String],
                              curated: [String],
                              limit: Int) -> [String] {
        let availableSet = Set(available)
        var picked: [String] = []
        let used = usage
            .filter { availableSet.contains($0.key) && $0.value.count > 0 }
            .sorted {
                $0.value.count != $1.value.count
                    ? $0.value.count > $1.value.count
                    : $0.value.lastUsed > $1.value.lastUsed
            }
            .map(\.key)
        picked.append(contentsOf: used.prefix(limit))
        for id in curated where picked.count < limit {
            if availableSet.contains(id), !picked.contains(id) {
                picked.append(id)
            }
        }
        return picked
    }

    /// Empty category browsers keep their useful catalog order until the
    /// person chooses something. Used rows then lead by frequency and recency,
    /// while unseen rows retain their original relative order.
    static func categoryIDs(usage: [String: CommandBarUse],
                            available: [String]) -> [String] {
        available.enumerated().sorted { left, right in
            let leftUse = usage[left.element].flatMap { $0.count > 0 ? $0 : nil }
            let rightUse = usage[right.element].flatMap { $0.count > 0 ? $0 : nil }
            switch (leftUse, rightUse) {
            case let (leftUse?, rightUse?):
                if leftUse.count != rightUse.count { return leftUse.count > rightUse.count }
                if leftUse.lastUsed != rightUse.lastUsed {
                    return leftUse.lastUsed > rightUse.lastUsed
                }
                return left.offset < right.offset
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return left.offset < right.offset
            }
        }.map(\.element)
    }
}

/// Which result won after a typed query. Only bounded, keyed query digests and
/// row identities are saved locally; the typed query is never stored verbatim.
enum CommandBarQueryHabits {
    typealias Store = [String: [String: CommandBarUse]]

    struct PreparedQuery {
        fileprivate let keys: [(digest: String, specificity: Int)]
        var keyCount: Int { keys.count }
        var isEmpty: Bool { keys.isEmpty }
    }

    /// The active field's keyed prefixes. Typing one more character should
    /// hash that character's prefix, not every prefix the field already had.
    struct PreparationCache {
        fileprivate var normalizedQuery = ""
        fileprivate var key: Data?
        fileprivate var prepared = PreparedQuery(keys: [])

        mutating func reset() {
            normalizedQuery = ""
            key = nil
            prepared = PreparedQuery(keys: [])
        }
    }

    static let storedQueryLimit = 320
    private static let resultLimit = 4

    static func decode(_ raw: String?) -> Store {
        guard let raw, let data = raw.data(using: .utf8),
              let store = try? JSONDecoder().decode(Store.self, from: data)
        else { return [:] }
        return store
    }

    static func encode(_ store: Store) -> String? {
        guard let data = try? JSONEncoder().encode(store) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func recording(_ store: Store,
                          preparedQuery: PreparedQuery,
                          resultID: String,
                          now: Double) -> Store {
        var next = store
        for queryKey in preparedQuery.keys {
            var choices = next[queryKey.digest] ?? [:]
            var use = choices[resultID] ?? CommandBarUse(count: 0, lastUsed: now)
            use.count = min(max(use.count, 0), 998) + 1
            use.lastUsed = now
            choices[resultID] = use
            if choices.count > resultLimit {
                for choice in choices.sorted(by: { $0.value.lastUsed < $1.value.lastUsed })
                    .prefix(choices.count - resultLimit) {
                    choices.removeValue(forKey: choice.key)
                }
            }
            next[queryKey.digest] = choices
        }
        if next.count > storedQueryLimit {
            let surplus = next.sorted { latestUse(in: $0.value) < latestUse(in: $1.value) }
                .prefix(next.count - storedQueryLimit)
            for entry in surplus { next.removeValue(forKey: entry.key) }
        }
        return next
    }

    static func boost(for resultID: String,
                      preparedQuery: PreparedQuery,
                      store: Store,
                      now: Double) -> Int {
        preparedQuery.keys.reduce(0) { best, queryKey in
            guard let use = store[queryKey.digest]?[resultID] else { return best }
            return max(best, learned(use, specificity: queryKey.specificity, now: now))
        }
    }

    /// `boost(for:)` for every row these prefixes have learned, so ranking a
    /// pool looks each prefix up once instead of once per row. A row that is
    /// not listed has no boost.
    static func boosts(preparedQuery: PreparedQuery, store: Store, now: Double) -> [String: Int] {
        var boosts: [String: Int] = [:]
        for queryKey in preparedQuery.keys {
            for (resultID, use) in store[queryKey.digest] ?? [:] {
                boosts[resultID] = max(boosts[resultID] ?? 0,
                                       learned(use, specificity: queryKey.specificity, now: now))
            }
        }
        return boosts
    }

    private static func learned(_ use: CommandBarUse, specificity: Int, now: Double) -> Int {
        min(CommandBarUsage.boost(for: use, now: now) * 5 + specificity * 6, 720)
    }

    static func removing(resultID: String, from store: Store) -> Store {
        store.reduce(into: Store()) { result, entry in
            var choices = entry.value
            choices.removeValue(forKey: resultID)
            if !choices.isEmpty { result[entry.key] = choices }
        }
    }

    /// Injectable so storage and ranking stay deterministic in tests without
    /// touching the person's preferences.
    static func prepare(_ query: String, key: Data) -> PreparedQuery {
        var cache = PreparationCache()
        return prepare(query, key: key, cache: &cache)
    }

    /// Injectable digest work gives the tests a stable operation count instead
    /// of asking shared CI hardware to meet a wall-clock threshold.
    static func prepare(_ query: String,
                        key: Data?,
                        cache: inout PreparationCache,
                        digest: (String, Data) -> String = digest) -> PreparedQuery {
        let normalized = String(CommandBarSearch.normalized(query).prefix(24))
        guard let key, key.count == 32 else {
            cache.normalizedQuery = normalized
            cache.key = nil
            cache.prepared = PreparedQuery(keys: [])
            return cache.prepared
        }

        let characters = Array(normalized)
        guard cache.key == key else {
            cache.normalizedQuery = normalized
            cache.key = key
            cache.prepared = PreparedQuery(keys: preparedKeys(characters, key: key, digest: digest))
            return cache.prepared
        }
        if normalized == cache.normalizedQuery { return cache.prepared }

        let old = cache.normalizedQuery
        if normalized.hasPrefix(old) {
            var keys = cache.prepared.keys
            let firstNewLength = Array(old).count + 1
            if firstNewLength <= characters.count {
                for length in firstNewLength...characters.count {
                    let prefix = String(characters.prefix(length))
                    keys.append((digest(prefix, key), length))
                }
            }
            cache.prepared = PreparedQuery(keys: keys)
        } else if old.hasPrefix(normalized) {
            cache.prepared = PreparedQuery(
                keys: cache.prepared.keys.filter { $0.specificity <= characters.count })
        } else {
            cache.prepared = PreparedQuery(keys: preparedKeys(characters, key: key, digest: digest))
        }
        cache.normalizedQuery = normalized
        return cache.prepared
    }

    private static func preparedKeys(_ characters: [Character],
                                     key: Data,
                                     digest: (String, Data) -> String) -> [(String, Int)] {
        guard !characters.isEmpty else { return [] }
        return (1...characters.count).map { length in
            (digest(String(characters.prefix(length)), key), length)
        }
    }

    private static func digest(_ prefix: String, key: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        let hex = HMAC<SHA256>.authenticationCode(
            for: Data(prefix.utf8), using: SymmetricKey(data: key))
            .prefix(12)
            .flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }
        return String(decoding: hex, as: UTF8.self)
    }

    private static func latestUse(in choices: [String: CommandBarUse]) -> Double {
        choices.values.map(\.lastUsed).max() ?? 0
    }

}

/// Decoded query choices, kept in memory while ranking and saved on changes.
struct CommandBarQueryHabitStoreCache {
    private(set) var store: CommandBarQueryHabits.Store = [:]

    mutating func reload(_ raw: String?,
                         decode: (String?) -> CommandBarQueryHabits.Store =
                            CommandBarQueryHabits.decode) {
        store = decode(raw)
    }

    mutating func record(preparedQuery: CommandBarQueryHabits.PreparedQuery,
                         resultID: String,
                         now: Double) {
        store = CommandBarQueryHabits.recording(
            store, preparedQuery: preparedQuery, resultID: resultID, now: now)
    }

    mutating func remove(resultID: String) {
        store = CommandBarQueryHabits.removing(resultID: resultID, from: store)
    }

    mutating func forgetAll() {
        store = [:]
    }
}

enum CommandBarLearning {
    /// Keep one random key on this Mac so saved query digests mean the same
    /// thing after a relaunch. A missing or damaged key invalidates old digests.
    static func installationKey(in defaults: UserDefaults = .standard) -> Data {
        if let raw = defaults.string(forKey: DefaultsKey.commandBarQueryHabitKey),
           let key = Data(base64Encoded: raw), key.count == 32 {
            return key
        }
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        defaults.removeObject(forKey: DefaultsKey.commandBarQueryHabits)
        defaults.set(key.base64EncodedString(), forKey: DefaultsKey.commandBarQueryHabitKey)
        return key
    }

    static func forgetAll(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: DefaultsKey.commandBarUsage)
        defaults.removeObject(forKey: DefaultsKey.commandBarQueryHabits)
    }
}

enum CommandBarCompletion {
    static func completedQuery(current: String, title: String, matchTitle: String?) -> String {
        CommandBarSearch.emojiQuery(from: current) != nil
            ? ":" + (matchTitle ?? title)
            : (matchTitle ?? title)
    }

    static func queryForLearning(current: String, beforeCompletion: String?) -> String {
        beforeCompletion ?? current
    }

    static func retainedOriginal(_ original: String?,
                                 completedValue: String?,
                                 afterChangingTo value: String) -> String? {
        value == completedValue ? original : nil
    }
}

enum CommandBarAppSort {
    enum Column { case name, alias, shortcut, pinned }

    static func sorted<Item>(_ items: [Item], by column: Column, ascending: Bool,
                             title: (Item) -> String, key: (Item) -> String,
                             aliases: [String: String], shortcuts: [String: GlobalShortcut],
                             pins: Set<String>) -> [Item] {
        func text(_ item: Item) -> String? {
            switch column {
            case .name: return title(item)
            case .alias: return aliases[key(item)].flatMap { $0.isEmpty ? nil : $0 }
            case .shortcut: return shortcuts[key(item)]?.displayString
            case .pinned: return nil
            }
        }
        func byTitle(_ lhs: Item, _ rhs: Item) -> Bool {
            title(lhs).localizedStandardCompare(title(rhs)) == .orderedAscending
        }
        return items.sorted { lhs, rhs in
            if column == .pinned {
                let left = pins.contains(key(lhs)), right = pins.contains(key(rhs))
                if left != right { return ascending ? left : right }
                return byTitle(lhs, rhs)
            }
            switch (text(lhs), text(rhs)) {
            case (nil, nil): return byTitle(lhs, rhs)
            case (nil, _): return false
            case (_, nil): return true
            case let (left?, right?):
                let order = left.localizedStandardCompare(right)
                if order == .orderedSame { return byTitle(lhs, rhs) }
                return ascending ? order == .orderedAscending : order == .orderedDescending
            }
        }
    }
}
