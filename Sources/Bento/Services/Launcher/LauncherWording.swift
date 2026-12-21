// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// What a typed request asks for, once the ways people say the same thing are
/// folded together: "start a one hour timer" and "set a timer for 60 minutes"
/// read the same. Plain rules over the words, all on this Mac.
struct LauncherRequest: Equatable {
    enum Direction { case on, off }

    /// The words that say what is wanted, without filler.
    var words: [String] = []
    /// An amount of time, in seconds.
    var seconds: Int?
    /// A bare number or a percentage.
    var number: Int?
    /// The number the way it was typed: "left two thirds" names a row.
    var numberText = ""
    /// Turning something on or off, when the request says which.
    var direction: Direction?
    /// It says both, so doing either could be the opposite of what was meant.
    var contradicts = false
    /// "show" and "open" lean towards on, without asking for a switch.
    var opens = false
    /// The number says how far to go, not where to: "down by 20%".
    var isChange = false
    /// "turn off" and "disable" are about a switch. "stop" is not.
    var namesSwitch = false
    /// "bluetooth settings" is after a page, not an action.
    var asksForSettings = false
    /// How many words were typed.
    var length = 0

    init(_ text: String) {
        var tokens = LauncherWording.tokens(text)
        length = tokens.count
        guard length > 0 else { return }
        seconds = LauncherWording.takeDuration(from: &tokens)
        if seconds == nil, let taken = LauncherWording.takeNumber(from: &tokens) {
            (number, numberText) = (taken.value, taken.text)
            isChange = LauncherWording.isChange(tokens, before: taken.before)
        }
        LauncherWording.dropPlace(&tokens)
        LauncherWording.rewritePhrases(&tokens)
        for token in tokens {
            if let sense = LauncherWording.directions[token] {
                if let direction, direction != sense { contradicts = true }
                direction = sense
                if LauncherWording.switchWords.contains(token) { namesSwitch = true }
            } else if LauncherWording.openers.contains(token) {
                opens = true
            } else if !LauncherWording.filler.contains(token) { words.append(token) }
        }
        // "keep slack from quitting" asks for it not to happen.
        if let keep = tokens.firstIndex(of: "keep"), tokens[keep...].contains("from") { contradicts = true }
        // "move the window up" names a side too.
        if words.contains("window") { words += tokens.compactMap { ["up": "top", "down": "bottom"][$0] } }
        // "how much battery is left", but not "left half".
        if tokens.contains("much") || tokens.contains("long") { words.removeAll { $0 == "left" } }
        if words.count > 1, words.contains(where: LauncherWording.meansSettings) {
            words.removeAll(where: LauncherWording.meansSettings)
            asksForSettings = true
        }
        // "turn off my mac" has no other word left.
        if words.isEmpty, direction == .off, tokens.contains("off"), tokens.contains(where: LauncherWording.macs.contains) {
            (words, direction) = (["shut"], nil)
        }
        // "keep my mac awake" is asking for on.
        if direction == nil, words.contains("awake") { direction = .on }
        // "full volume" is a number too.
        if number == nil, seconds == nil, words.count > 1, words.contains(where: LauncherWording.hasLevel),
           let index = words.firstIndex(where: { LauncherWording.levels[$0] != nil }) {
            let level = words.remove(at: index)
            number = LauncherWording.levels[level]
            if level == "half", let place = tokens.firstIndex(of: level) {
                isChange = LauncherWording.isChange(tokens, before: place > 0 ? tokens[place - 1] : nil)
            }
        }
    }

    /// The length of the timer this asks for, or nil when it is about
    /// something else. "12 minutes timer article" is a search.
    var timerSeconds: Int? {
        guard direction != .off, !contradicts, !words.isEmpty, words.allSatisfy(LauncherWording.timerWords.contains) else { return nil }
        // "remind me at 5" and "timer 5" both carry a bare number, but only a
        // timer counts it in minutes.
        guard let value = seconds ?? (words.contains("timer") || words.contains("countdown") ? number.map { $0 * 60 } : nil),
              LauncherWording.timerRange.contains(value) else { return nil }
        return value
    }
}

enum LauncherWording {
    static let timerRange = 1...Int(NotchTimerSupport.timerLimit)
    static let timerWords: Set<String> = ["timer", "countdown", "alarm", "remind", "wake"]

    /// Words that carry politeness, grammar or "do it", never what to do.
    static let filler: Set<String> = [
        "a", "an", "the", "my", "me", "this", "that", "it", "its", "your", "some", "of", "for", "to", "in", "at", "by",
        "with", "and", "is", "are", "be", "please", "pls", "can", "could", "would", "will", "you", "i", "id", "im", "have",
        "want", "need", "like", "lets", "let", "hey", "bento", "just", "now", "quickly", "go", "do", "make",
        "get", "give", "take", "put", "set", "keep", "use", "run", "bring", "pull", "up",
        "down", "back", "switch", "change", "adjust", "turn", "mac", "macbook", "computer", "laptop", "percent",
        "level", "from", "after", "whats", "what", "how", "much", "long", "check", "see", "find", "view", "increase",
        "decrease", "raise", "lower", "reduce", "more", "less", "move", "snap", "place", "session",
    ]

    /// Words that say which way a switch should go.
    static let directions: [String: LauncherRequest.Direction] = [
        "on": .on, "enable": .on, "activate": .on, "start": .on, "begin": .on, "unhide": .on, "hide": .off,
        "off": .off, "disable": .off, "deactivate": .off, "stop": .off, "end": .off, "cancel": .off, "unpin": .off,
    ]
    /// Words in a row's name that say which way it goes.
    static let turnsOn: Set<String> = ["on", "enable", "show", "start", "resume", "unmute"]
    static let turnsOff: Set<String> = ["off", "out", "disable", "hide", "stop", "mute", "pause", "unlink", "dismiss", "remove"]

    static let macs: Set<String> = ["mac", "macbook", "computer", "laptop"]

    /// Takes "on my mac" out of "turn off wifi on my mac", where it says where
    /// and not which way. It stays when nothing else says which way, and in
    /// "off and back on my mac".
    static func dropPlace(_ tokens: inout [String]) {
        for start in tokens.indices where tokens[start] == "on" {
            var end = start + 1
            while end < tokens.count, ["my", "the", "this", "your"].contains(tokens[end]) { end += 1 }
            guard end < tokens.count, macs.contains(tokens[end]),
                  start == 0 || !["and", "back"].contains(tokens[start - 1]) else { continue }
            let rest = Array(tokens[..<start] + tokens[(end + 1)...])
            guard rest.contains(where: { directions[$0] != nil || turnsOn.contains($0) || turnsOff.contains($0) }) else { return }
            return tokens = rest
        }
    }

    static let openers: Set<String> = ["show", "open", "launch"]

    /// Words that ask for more or less of something.
    private static let changes: Set<String> = [
        "up", "down", "increase", "decrease", "raise", "lower", "reduce", "more", "less", "louder", "quieter", "brighter",
        "dimmer", "darker",
    ]

    /// "down by 20%" and "up 20%" go that far. "down to 20%" goes there.
    static func isChange(_ tokens: [String], before: String?) -> Bool {
        before == "by" || (before != "to" && before != "at" && tokens.contains(where: changes.contains))
    }

    static let switchWords: Set<String> = ["on", "off", "enable", "disable", "activate", "deactivate"]

    /// Amounts people name instead of counting.
    static let levels = ["max": 100, "maximum": 100, "full": 100, "half": 50, "minimum": 0, "lowest": 0]
    static func meansQuit(_ word: String) -> Bool { family[word].map { families[$0][0] == "quit" } ?? false }
    static func meansSettings(_ word: String) -> Bool { family[word].map { families[$0][0] == "settings" } ?? false }
    static func hasLevel(_ word: String) -> Bool {
        family[word].map { families[$0][0] == "volume" || families[$0][0] == "brightness" } ?? false
    }

    /// Different names for one thing. The first is the word Bento's own rows
    /// use; a request may use any of them.
    private static let families: [[String]] = [
        ["screenshot", "capture", "picture", "snapshot", "photo", "screencap", "snip", "grab"],
        ["recorder", "record", "recording", "video", "film"],
        ["display", "screen", "monitor"],
        ["brightness", "bright", "brighter", "dim", "dimmer", "darker"],
        ["volume", "sound", "audio", "loud", "louder", "quiet", "quieter", "loudness"],
        ["mute", "silence", "silent"],
        ["microphone", "mic"],
        ["trash", "bin", "garbage", "rubbish"],
        ["quit", "close", "exit", "kill"],
        ["apps", "app", "applications", "application", "programs", "program", "everything"],
        ["restart", "reboot"],
        ["lock", "secure"],
        ["wifi", "wi-fi", "internet", "wireless"],
        ["bluetooth", "airpods"],
        ["folder", "directory"],
        ["settings", "preferences", "options", "config", "configuration", "page", "pane"],
        ["awake", "caffeinate", "caffeine"],
        ["clipboard", "copied", "pasteboard"],
        ["uninstall", "remove", "delete"],
        ["eject", "unmount"],
        ["disks", "disk", "drive", "drives", "usb"],
        ["convert", "transcode", "transform"],
        ["archives", "zip", "unzip", "compress", "extract"],
        ["emoji", "emojis", "smiley"],
        ["color", "colour"],
        ["notes", "note", "scratchpad", "notepad", "memo"],
        ["battery", "charge", "charging", "power"],
        ["calendar", "schedule", "agenda", "meetings", "events"],
        ["music", "song", "songs", "playlist", "spotify"],
        ["lights", "light", "lamp", "lamps", "hue"],
        ["fans", "fan", "cooling"],
        ["update", "updates", "upgrade"],
        ["window", "windows"],
        ["text", "ocr", "words"],
        ["empty", "clear", "erase"],
        ["maximize", "fullscreen", "bigger"],
        ["hotspot", "tether"],
        ["resolution", "scaling"],
        ["weather", "forecast", "temperature"],
    ]

    private static let family: [String: Int] = {
        var result: [String: Int] = [:]
        for (index, words) in families.enumerated() { for word in words { result[word] = index } }
        return result
    }()

    /// Whole phrases that mean something their words do not.
    private static let phrases: [(from: [String], to: [String])] = [
        (["dont", "sleep"], ["on", "awake"]), (["stop", "sleep"], ["on", "awake"]), (["prevent", "sleep"], ["on", "awake"]),
        (["never", "sleep"], ["on", "awake"]), (["no", "sleep"], ["on", "awake"]), (["stay", "awake"], ["awake"]),
        (["keep", "from", "sleep"], ["on", "awake"]), (["stop", "turn", "off"], ["on", "awake"]),
        (["dont", "turn", "off"], ["on", "awake"]), (["never", "turn", "off"], ["on", "awake"]),
        (["prevent", "turn", "off"], ["on", "awake"]), (["keep", "from", "turn", "off"], ["on", "awake"]),
        (["stay", "on"], ["on", "awake"]), (["keep", "on"], ["on", "awake"]),
        (["shutdown"], ["shut"]), (["power", "off"], ["shut"]), (["log", "off"], ["log", "out"]),
        (["logout"], ["log", "out"]), (["sign", "out"], ["log", "out"]), (["signout"], ["log", "out"]),
        (["wi", "fi"], ["wifi"]), (["new", "note"], ["scratchpad"]), (["take", "note"], ["scratchpad"]),
        (["write", "note"], ["scratchpad"]), (["full", "screen"], ["fullscreen"]), (["night", "mode"], ["dark", "mode"]),
        (["day", "mode"], ["light", "mode"]), (["right", "now"], []), (["right", "away"], []), (["log", "in"], ["login"]),
        (["sign", "in"], ["login"]), (["count", "down"], ["countdown"]),
    ]

    /// What the two words of a phrase may have between them.
    private static let phraseGaps: Set<String> = ["a", "some", "my", "the", "it", "this", "mac", "macbook", "computer", "laptop", "to",
                                                  "go", "going", "let", "from", "me", "your", "screen", "display", "back"]

    // MARK: Words

    static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        for part in CommandBarSearch.normalized(text).split(whereSeparator: { " ,;!?\"“”()".contains($0) }) {
            // "-5" is less than nothing, and nothing here takes that.
            if part.first == "-", part.dropFirst().first?.isNumber == true {
                tokens.append(String(part))
                continue
            }
            // "15-minute", "one-hour" and "half-hour" are two words. "wi-fi" is one.
            let pieces = part == "wi-fi" ? ["wifi"] : part.split(separator: "-").map(String.init)
            for piece in pieces {
                let word = piece.filter { $0 != "'" && $0 != "’" }
                let trimmed = word.hasSuffix(".") ? String(word.dropLast()) : word
                if !trimmed.isEmpty { tokens.append(contentsOf: splitUnits(trimmed)) }
            }
        }
        return tokens
    }

    /// "1h30m" and "90min" as their numbers and units, "40%" as 40 percent.
    /// Names with a number in them ("mp4", "1password") stay whole.
    private static func splitUnits(_ word: String) -> [String] {
        guard let first = word.first, first.isASCII, first.isNumber else { return [word] }
        var pieces: [String] = []
        var piece = ""
        var isDigits = true
        for character in word {
            let digit = character.isASCII && (character.isNumber || character == ".")
            if digit != isDigits, !piece.isEmpty {
                pieces.append(piece)
                piece = ""
            }
            isDigits = digit
            piece.append(character)
        }
        pieces.append(piece)
        let units = pieces.indices.filter { !$0.isMultiple(of: 2) }.map { pieces[$0] }
        guard units.allSatisfy({ $0 == "%" || unitSeconds($0) != nil }) else { return [word] }
        return pieces.map { $0 == "%" ? "percent" : $0 }
    }

    /// The word without the ending that only grammar put there.
    static func stem(_ word: String) -> String {
        for ending in ["ing", "s"] where word.count - ending.count >= 4 && word.hasSuffix(ending) && !word.hasSuffix("ss") {
            return String(word.dropLast(ending.count))
        }
        return word
    }

    /// The words a row may use for `word`: the word itself, then its family's.
    static func alternatives(for word: String) -> (own: [String], family: [String]) {
        let base = stem(word)
        let own = base == word ? [word] : [word, base]
        let others = (family[word] ?? family[base]).map { families[$0] } ?? []
        return (own, others.filter { !$0.hasPrefix(base) })
    }

    static func rewritePhrases(_ tokens: inout [String]) {
        for phrase in phrases {
            guard let start = tokens.firstIndex(of: phrase.from[0]) else { continue }
            var index = start + 1
            var matched = 1
            while index < tokens.count, matched < phrase.from.count {
                if stem(tokens[index]) == phrase.from[matched] { matched += 1 }
                else if !phraseGaps.contains(tokens[index]) { break }
                // Keeping the screen on keeps the Mac awake. "Power my screen off" is about the screen.
                else if phrase.to.last != "awake", ["screen", "display"].contains(tokens[index]) { break }
                index += 1
            }
            guard matched == phrase.from.count else { continue }
            tokens.replaceSubrange(start..<index, with: phrase.to)
        }
    }

    // MARK: Numbers and times

    private static let small: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80,
        "ninety": 90,
    ]

    private static func unitSeconds(_ word: String) -> Int? {
        switch word {
        case "h", "hr", "hrs", "hour", "hours": return 3600
        case "m", "min", "mins", "minute", "minutes": return 60
        case "s", "sec", "secs", "second", "seconds": return 1
        default: return nil
        }
    }

    /// The number starting at `index` and where it ends.
    private static func number(in tokens: [String], at index: Int) -> (value: Double, end: Int)? {
        guard tokens.indices.contains(index) else { return nil }
        let word = tokens[index]
        if word.first?.isNumber == true { return Double(word).map { ($0, index + 1) } }
        var value: Int
        var end = index + 1
        if let ten = tens[word] {
            value = ten
            if end < tokens.count, let one = small[tokens[end]], (1...9).contains(one) {
                value += one
                end += 1
            }
        } else if let one = small[word] {
            value = one
        } else { return nil }
        if end < tokens.count, tokens[end] == "hundred" {
            value *= 100
            end += 1
        }
        return (Double(value), end)
    }

    /// Takes "one hour", "an hour and a half", "half an hour", "1h30m" or
    /// "an hour and 15 minutes" out of the words, in seconds.
    static func takeDuration(from tokens: inout [String]) -> Int? {
        for start in tokens.indices {
            var index = start
            var total = 0.0
            var found = false
            while let part = durationPart(in: tokens, at: index) {
                total += part.seconds
                index = part.end
                found = true
                // "an hour and 15 minutes" goes on; "an hour and lock it" does not.
                if index < tokens.count, tokens[index] == "and" {
                    if tokens.indices.contains(index + 2), tokens[index + 1] == "a", tokens[index + 2] == "half" {
                        total += part.unit / 2
                        index += 3
                    } else if tokens.indices.contains(index + 1), tokens[index + 1] == "half" {
                        total += part.unit / 2
                        index += 2
                    } else if durationPart(in: tokens, at: index + 1) != nil {
                        index += 1
                    }
                }
            }
            guard found, total >= 1, total < 1_000_000 else { continue }
            tokens.removeSubrange(start..<index)
            return Int(total.rounded())
        }
        return nil
    }

    private static func durationPart(in tokens: [String], at index: Int) -> (seconds: Double, unit: Double, end: Int)? {
        func unit(_ position: Int) -> Double? {
            tokens.indices.contains(position) ? unitSeconds(tokens[position]).map(Double.init) : nil
        }
        guard tokens.indices.contains(index) else { return nil }
        // "half an hour", "half hour", "a half hour", "quarter of an hour".
        var start = index
        if tokens[start] == "a", tokens.indices.contains(start + 1), ["half", "quarter"].contains(tokens[start + 1]) { start += 1 }
        if let share = ["half": 0.5, "quarter": 0.25][tokens[start]] {
            var next = start + 1
            while next < tokens.count, ["a", "an", "of"].contains(tokens[next]) { next += 1 }
            if let size = unit(next), size > 1 { return (share * size, size, next + 1) }
        }
        // "an hour", "a minute". "a second" is how people say "wait".
        if ["a", "an"].contains(tokens[index]), let size = unit(index + 1), size > 1 { return (size, size, index + 2) }
        guard let amount = number(in: tokens, at: index) else { return nil }
        if let size = unit(amount.end) { return (amount.value * size, size, amount.end + 1) }
        // "one and a half hours", "2 and a half minutes".
        let tail = Array(tokens[amount.end...].prefix(3))
        if tail == ["and", "a", "half"], let size = unit(amount.end + 3) {
            return ((amount.value + 0.5) * size, size, amount.end + 4)
        }
        return nil
    }

    /// Takes the one number out of the words. Two numbers, or a word such as
    /// "mp4", are left alone.
    static func takeNumber(from tokens: inout [String]) -> (value: Int, text: String, before: String?)? {
        var found: (value: Int, range: Range<Int>)?
        var index = tokens.startIndex
        while index < tokens.count {
            if let match = number(in: tokens, at: index) {
                guard found == nil, match.value == match.value.rounded(), match.value < 100_000 else { return nil }
                found = (Int(match.value), index..<match.end)
                index = match.end
            } else { index += 1 }
        }
        guard let found else { return nil }
        let text = tokens[found.range].joined(separator: " ")
        let before = found.range.lowerBound > 0 ? tokens[found.range.lowerBound - 1] : nil
        tokens.removeSubrange(found.range)
        return (found.value, text, before)
    }
}

/// Finds the command a request means when no row says it in the same words.
struct LauncherIntentMatcher {
    /// What running a row does.
    enum Kind { case action, toggle, navigation }

    /// One word of the request, as every word a row may use for it.
    private struct Need {
        let texts: [[UInt8]]
        let masks: [UInt64]
        /// How many of them are the word itself.
        let own: Int
    }

    let request: LauncherRequest
    private let needs: [Need]

    /// Nil when there is nothing to go on. One word is what ordinary search
    /// is for, and a long sentence is a question for the web or AI.
    init?(_ text: String) {
        let request = LauncherRequest(text)
        guard (2...12).contains(request.length), (1...4).contains(request.words.count), !request.contradicts else { return nil }
        self.request = request
        needs = request.words.map { word in
            let words = LauncherWording.alternatives(for: word)
            let texts = words.own + words.family
            return Need(texts: texts.map { Array($0.utf8) }, masks: texts.map { LauncherFuzzy.characterMask($0) },
                        own: words.own.count)
        }
    }

    var asksToQuit: Bool { request.words.contains(where: LauncherWording.meansQuit) }

    /// False only for a row that cannot answer, from its letters alone.
    func mayMatch(_ text: CommandBarPreparedText) -> Bool {
        needs.allSatisfy { need in need.masks.contains { $0 & ~text.mask == 0 } }
    }

    /// Whether a row takes the number as part of its name ("left two thirds").
    func namesNumber(_ text: CommandBarPreparedText) -> Bool {
        !request.numberText.isEmpty && text.hit(Array(request.numberText.utf8)) != nil
    }

    /// How well a row answers, or nil when any word of the request is missing
    /// from it, or it would do the opposite.
    func score(_ text: CommandBarPreparedText, kind: Kind = .action, asksFirst: Bool = false) -> Int? {
        // Turning a whole feature on or off is only for someone who said so.
        if kind == .toggle, !request.namesSwitch { return nil }
        var score = 0
        var used = Set<Int>()
        var allInTitle = true
        for need in needs {
            var best = 0
            var bestTitle: Int?
            for (rank, word) in need.texts.enumerated() where need.masks[rank] & ~text.mask == 0 {
                guard let hit = text.hit(word) else { continue }
                let value = (hit.titleWord == nil ? 50 : hit.isWhole ? 100 : 80) - (rank < need.own ? 0 : 12)
                if value > best { (best, bestTitle) = (value, hit.titleWord) }
            }
            guard best > 0 else { return nil }
            if let bestTitle { used.insert(bestTitle) } else { allInTitle = false }
            score += best
        }
        // A page whose long list of contents has the words says little, and
        // what someone wants opened has them in its name.
        if kind == .navigation || request.opens, used.isEmpty { return nil }
        let title = text.title.split(separator: " ")
        // "the lights" are lamps. How the Mac looks is "light mode".
        if let light = title.firstIndex(of: "light"), used.contains(light), title[(light + 1)...].first == "mode",
           !request.words.contains(where: ["mode", "theme", "appearance"].contains) { return nil }
        // A row that asks before it runs, or takes something away, has a verb
        // worth naming: "open the trash" must not offer to empty it.
        if asksFirst || (title.first == "remove" && request.direction != .off), let verb = title.firstIndex(where: { !LauncherWording.filler.contains(String($0)) }),
           !used.contains(verb) { return nil }
        // A word the request named is what it is about, not the way it goes:
        // "start lights out", but not "turn on the lights". The keywords only
        // speak for what they name themselves: "Switch to light mode" has
        // "turn off dark mode" there, which is not about turning off the light.
        // Turning on what a row switches to is the only way it goes.
        let named = title.starts(with: ["switch", "to"]) && used.contains(2) ? .on
            : Self.direction(of: title.indices.filter { !used.contains($0) }.map { title[$0] })
        if kind != .navigation, request.direction == nil, request.opens, named == .off { return nil }
        if let wanted = request.direction, kind != .navigation {
            let offered = named ?? (allInTitle ? nil : Self.direction(of: text.keywords.split(separator: " ")))
            if wanted == .off, offered != .off { return nil }
            if wanted == .on, offered == .off { return nil }
            if wanted == offered { score += 30 }
        }
        // The row that says little else is the closest answer.
        // "system settings" is the app of that name before any page about the system.
        let settings = request.asksForSettings ? title.firstIndex { LauncherWording.meansSettings(String($0)) } : nil
        if let settings { used.insert(settings) }
        let spare = title.indices.filter {
            !used.contains($0) && (title[$0] == "bento" || !LauncherWording.filler.contains(String(title[$0])))
        }
        let fit = settings != nil ? 30 : kind == .navigation ? (request.asksForSettings ? 15 : -15) : (request.asksForSettings ? -15 : 0)
        return score / needs.count - min(spare.count, 5) * 6 + fit
    }

    /// Which way a row's own words say it goes.
    private static func direction(of words: [Substring]) -> LauncherRequest.Direction? {
        for word in words {
            if LauncherWording.turnsOff.contains(String(word)) { return .off }
            if LauncherWording.turnsOn.contains(String(word)) { return .on }
        }
        return nil
    }
}

/// Rows that take the amount a request named, so Return sets it at once.
enum LauncherIntentValue {
    /// Rows whose number counts minutes. The others take a percentage.
    private static let minuteRows: Set<String> = ["action.launcher.timer", "focus.start"]
    private static let awakePrefix = "action.keepAwake."
    private static let awakeMinutes = [15, 30, 60, 120, 240, 480]

    enum Answer: Equatable {
        /// The row as it is.
        case plain
        /// The row with this number already given.
        case value(Int, label: String)
        /// The request named an amount this row cannot take.
        case none
    }

    static func answer(id: String, range: ClosedRange<Int>?, to request: LauncherRequest) -> Answer {
        guard let amount = request.seconds ?? request.number else { return .plain }
        if let seconds = request.seconds {
            let minutes = max(1, (seconds + 59) / 60)
            if id.hasPrefix(awakePrefix) {
                // Keep Awake only runs for set lengths, so the next one up.
                let closest = awakeMinutes.first { $0 >= minutes } ?? awakeMinutes[awakeMinutes.count - 1]
                return id == awakePrefix + "\(closest)" ? .plain : .none
            }
            guard minuteRows.contains(id), let range, range.contains(minutes) else { return .none }
            return .value(minutes, label: LauncherTimerQuery.label(minutes * 60))
        }
        guard let range, range.contains(amount) else { return .none }
        if minuteRows.contains(id) { return .value(amount, label: LauncherTimerQuery.label(amount * 60)) }
        // The rows set a level. "Down by 80%" must not turn it up to 80%.
        return request.isChange ? .none : .value(amount, label: "\(amount)%")
    }
}
