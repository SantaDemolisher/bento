// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// What happens to the words between the speech model and the text field. Plain rules only, and
/// each leaves the text alone when it isn't sure: nothing here may change what was meant.
enum DictationText {
    static func finished(_ raw: String, language: String, removesFillers: Bool, words: [String]) -> String {
        let english = Locale(identifier: language).language.languageCode == .english
        // Fillers first, so "Um, npm install" ends with the list's own spelling of its first word.
        return DictationWordList(words).apply(to: removesFillers && english ? withoutFillers(raw) : raw)
    }

    /// The text as it is typed: with a space behind it where sentences have one between them, so the next dictation
    /// doesn't run into this one.
    static func typed(_ said: String, language: String, into bundleID: String?) -> String {
        let code = Locale(identifier: language).language.languageCode
        return isLiteral(bundleID) || [.chinese, .japanese, .cantonese].contains(code) ? said : said + " "
    }

    /// Code editors and terminals get the words exactly as spoken.
    static func isLiteral(_ bundleID: String?) -> Bool {
        guard let id = bundleID else { return false }
        return ReviewApps.editors.contains(id) || ReviewApps.terminals.contains(id) || id.hasPrefix("com.jetbrains.")
            || ["com.apple.dt.Xcode", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm"].contains(id)
    }

    private static let fillers: Set = ["um", "umm", "uhm", "uh", "uhh", "erm"]
    private static let titles: Set = ["Dr.", "Mr.", "Mrs.", "Ms.", "Prof."]

    /// A filler's punctuation moves to the word before it, so a list stays a list and a sentence still ends.
    private static func withoutFillers(_ text: String) -> String {
        var kept: [String] = [], capitalize = false
        for word in text.components(separatedBy: " ") {
            let core = word.trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:…"))
            let startsSentence = kept.last.map { !titles.contains($0) && ".!?…".contains($0.last ?? " ") } ?? true
            // "UM" is a name and "5 um" a length. So is "Dr. Um" or "to Um Hong Gil": a capital that no sentence start explains.
            guard fillers.contains(core.lowercased()), core != core.uppercased(), word.hasPrefix(core),
                  kept.last?.last?.isNumber != true, startsSentence || core.first?.isLowercase == true else {
                let plain = word.allSatisfy { $0.isLowercase || $0.isPunctuation }
                kept.append(capitalize && plain ? word.prefix(1).uppercased() + word.dropFirst() : word)
                capitalize = false
                continue
            }
            if core.first?.isUppercase == true { capitalize = true }
            guard let mark = word.dropFirst(core.count).last, let before = kept.last, let end = before.last else { continue }
            if end == ",", mark != "," { kept[kept.count - 1] = before.dropLast() + String(mark) }
            else if !",.!?;:…".contains(end) { kept[kept.count - 1] = before + String(mark) }
        }
        return kept.joined(separator: " ")
    }
}

/// The person's own names and terms, one per line. "useState" also catches "use state"; "super base = Supabase"
/// names what the speech model writes instead.
struct DictationWordList {
    /// `lead` has to stand before the word. `seams` are the places in `key` where the spoken words may break.
    private struct Term { let written: String, lead: String, key: [Character], seams: Set<Int> }
    private var terms: [Term] = []
    /// What people say for a symbol. An apostrophe is silent.
    private static let names: [Character: String] = [".": "dot", "-": "dash", "_": "underscore", "/": "slash", "&": "and", "'": ""]

    /// The others can come and go, but "I'd" is not "ID" and "Rd." not "R&D".
    private static func isInWord(_ character: Character) -> Bool { character.isLetter || character.isNumber || "'’&".contains(character) }

    init(_ lines: [String]) {
        for line in lines {
            let sides = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let written = sides.last, !written.isEmpty else { continue }
            if sides.count == 2 { add(written, heard: sides[0], aloud: false) }
            // Without its symbols "C++" would be every "C".
            guard !Self.parts(written).key.isEmpty, written.allSatisfy({ $0 == " " || Self.isInWord($0) || Self.names[$0] != nil }) else { continue }
            for aloud in [false, true] { add(written, heard: written, aloud: aloud) }
        }
        terms.sort { $0.key.count > $1.key.count }
    }

    /// `aloud` spells the symbols out, as in "Claude dot MD".
    private mutating func add(_ written: String, heard: String, aloud: Bool) {
        var key: [Character] = [], seams: Set<Int> = []
        let heard = heard.replacingOccurrences(of: "’", with: "'")
        for (index, part) in heard.split(omittingEmptySubsequences: false, whereSeparator: { !$0.isLetter && !$0.isNumber }).enumerated() {
            if index > 0 {
                let symbol = heard[heard.index(before: part.startIndex)]
                seams.insert(key.count)
                key += aloud ? Self.names[symbol] ?? "" : Self.isInWord(symbol) ? String(symbol) : ""
                seams.insert(key.count)
            }
            // A word all in capitals has no seams: "read me" is not README. Spelled letters still join.
            let humps = part.contains(where: \.isLowercase)
            for (place, character) in part.enumerated() {
                if place > 0, (humps && character.isUppercase) || character.isNumber != part[part.index(part.startIndex, offsetBy: place - 1)].isNumber {
                    seams.insert(key.count)
                }
                key += character.lowercased()
            }
        }
        if !key.isEmpty { terms.append(Term(written: written, lead: aloud ? "" : Self.parts(heard).lead, key: key, seams: seams)) }
    }

    func apply(to text: String) -> String {
        guard !terms.isEmpty else { return text }
        let words = text.components(separatedBy: " ").map(Self.parts)
        var result: [String] = [], index = 0
        while index < words.count {
            if let (term, end) = match(words, at: index) {
                // The term brings its own symbols: "Jr." at the end of a sentence has one dot.
                let own = Self.parts(term.written), lead = words[index].lead, tail = words[end].tail
                result.append(lead.dropLast(lead.hasSuffix(own.lead) ? own.lead.count : 0) + term.written
                    + tail.dropFirst(tail.hasPrefix(own.tail) ? own.tail.count : 0))
                index = end + 1
            } else {
                result.append(words[index].lead + words[index].body + words[index].tail)
                index += 1
            }
        }
        return result.joined(separator: " ")
    }

    private typealias Parts = (lead: String, body: String, tail: String, key: [Character])

    private static func parts(_ word: String) -> Parts {
        let lead = word.prefix { !isInWord($0) }
        var body = word.dropFirst(lead.count)
        while let last = body.last, !isInWord(last) { body.removeLast() }
        return (String(lead), String(body), String(word.dropFirst(lead.count + body.count)),
                body.lowercased().filter(isInWord).map { $0 == "’" ? "'" : $0 })
    }

    private func match(_ words: [Parts], at start: Int) -> (Term, Int)? {
        for term in terms where term.key.starts(with: words[start].key) && !words[start].key.isEmpty && words[start].lead.hasSuffix(term.lead) {
            var length = words[start].key.count, end = start
            while length < term.key.count, words[end].tail.isEmpty, end + 1 < words.count {
                let next = words[end + 1]
                guard next.lead.isEmpty, !next.key.isEmpty, term.key.dropFirst(length).starts(with: next.key),
                      term.seams.contains(length) || (next.key.count == 1 && words[end].key.count == 1) else { break }
                length += next.key.count
                end += 1
            }
            if length == term.key.count { return (term, end) }
        }
        return nil
    }
}

/// Hold to talk, or press twice to keep listening until the next press.
struct DictationGesture {
    enum Action { case none, start, finish, tapped }
    static let longestTap = 0.25, longestPause = 0.4
    /// A second press held longer than this was hold-to-talk after a fumbled first one, so letting go ends it.
    private static let longestLock = 0.6

    private(set) var isOn = false, locked = false
    private var heldSince: TimeInterval?, tappedAt: TimeInterval?

    mutating func press(at now: TimeInterval) -> Action {
        guard heldSince == nil else { return .none }
        heldSince = now
        if isOn { stop(); return .finish }
        locked = tappedAt.map { now - $0 <= Self.longestPause } ?? false
        tappedAt = nil
        isOn = true
        return .start
    }

    mutating func release(at now: TimeInterval) -> Action {
        guard let down = heldSince else { return .none }
        heldSince = nil
        guard isOn, !locked || now - down > Self.longestLock else { return .none }
        isOn = false
        guard now - down < Self.longestTap else { return .finish }
        tappedAt = now
        return .tapped
    }

    mutating func lockOn() { isOn = true; locked = true }
    /// Forgets the key too: its release may never come.
    mutating func stop() { self = DictationGesture() }
}
