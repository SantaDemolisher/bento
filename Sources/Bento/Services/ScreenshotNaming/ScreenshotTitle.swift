// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

/// Turns what a screenshot says into a short name for its file. Pure, so the
/// rules, above all the ones that keep private details out, are tested.
enum ScreenshotTitle {
    /// One line of recognized text and where it sits, bottom-left origin, 0 to 1.
    struct Block: Equatable, Sendable {
        let text: String
        let box: CGRect
    }

    // MARK: - Private details

    /// Words for a password, and for a key or token whose kind is named.
    private static let password = #"(?:pass[ _-]?(?:word|code|phrase)s?|passwort|kennwort|contraseñas?|mot de passe|palavra[- ]passe|\bsenha\b|wachtwoord|lösenord|пароль|パスワード|密码|密碼|비밀번호|암호|كلمة المرور|[şs]ifre\w{0,4}|\bparola\w{0,3}\b|\bhas[łlt]o\b|\bheslo\b)"#
    private static let label = "(?:" + password + #"|(?:api|private|access|secret|licen[sc]e|product|recovery|encryption|security|ssh|signing|client|activation|pre-?shared|network|wi-?fi|wpa\d?|wireless|set-?up)[ _-]?keys?|(?:recovery|seed|secret)[ _]phrase|(?:access|api|auth|bearer|refresh|session)[ _-]?tokens?|client[ _-]?secrets?)"#
    /// "Code" and "pin" mean many things, so these count only next to a value.
    private static let code = #"(?<!\b(?:qr|zip|postal|bar|area|country|dress|source|error|exit|status|color|colour|promo)[ -]?)(?:(?:\b|ungs|heits|gangs|melde|einmal)codes?\b|\bpin\b|\bcombination\b|\botp\b|código|codigo|codice|\bkod\w{0,4}\b|\bкод\w{0,2}\b|コード|[码碼]|코드|인증번호)"#

    /// Strong signs: a label with its value, or something shaped like a key.
    /// Any of them means no name and no stored words at all: cutting out only
    /// the secret would mean knowing where it is.
    private static let secretSigns = patterns([
        // DB_PASS: value, "password": "value", SECRET_KEY=value. Types and calls in code are no values.
        "(?i)(?:" + label + #"|(?<![a-z])(?:pass|passwd|pwd|pw|pin)|(?-i:(?<=[a-z])(?:Pass|Pwd|Pin)))(?:_\w+)?["']?\s*[:=：](?!=)\s*+"# + noValue,
        #"(?i)(?!tokens["']?\s*[:=]\s*\d)(?:(?<!\b(?:primary|foreign|sort|partition|cache|unique|public))_key|tokens?|secrets?|credentials?)(?:_\w+)?["']?\s*[:=](?!=)\s*+"# + noValue,
        #"(?im)^\W*key\s*[:=]\s*[\w-]{5,}$|"# + code + #"["']?\s*[:=：]\s*(?=\S*\d)\S{4,}"#,
        // "The password for guests is value", but not "is incorrect".
        "(?i)" + label + #"(?:\s(?:for|de|del|para|zum|für|do|da)(?:\s\S+){1,3}?)?\s+(?:is|was|ist|lautet|es|è|é|est|(?:(?:is|was)\s)?(?:now|set|changed|reset)\s+to)\b:?\s*+(?!(?:incorrect|wrong|invalid|required|expired|not|too|weak|strong|changed|reset|set|now|no|missing|correct|protected|needed|about|used|stored|saved|encrypted|unknown|empty|case)\b)|(?:パスワードは|密[码碼][是为為]|비밀번호[는은])"#,
        "(?im)" + label + #"(?:['’]s| ?(?:-+>?|–|→)) \S+$|(?<![a-z])(?:pwd?|bearer) +\S{4,}$|^\W*key +(?=\S*\d)(?=\S*[a-z])\S{5}"#,
        #"(?im)(?<![a-z])(?:pass|pwd|pw)\s+is:?\s+(?:\S+\W*$|(?=\S*\d)\S{4})|\b(?:token|secret|key|code|pin) is\s*:?\s*(?=\S*\d)\S{4,}"#,
        // The label alone, as above a field, or with one word beside it.
        #"(?im)^\W*(?!(?:forgot|reset|change|show|hide|update|remember|save)\b)(?:[^\s]+ +){0,2}"# + label + #"[^\w\n]*$|^\W*(?!(?:input|output|total|cached|max)\b)(?:\w+ )?(?:token|secrets?|(?-i:PIN))[^\w\n]*$"#,
        #"(?im)^\W*(?:[^\s]+ +){0,2}"# + label + #" +(?:(?!(?:managers?|reset|policy|settings|options|required|protect\w+|security|changed?|strength|recovery|help|hint|field|incorrect|expired|updated|generator|rules|tips|requirements|features|management|rotation)\b)\S+[^\w\n]*$|(?=\S*\d)(?=\S*[a-z])\S{5})"#,
        #"(?i)\b(?:recovery|backup)[ _-]?codes?\b|\bcv[vc]2?\b|(?m)^[^\w\n$€£¥]*(?:\d{3}[ \-\u2010-\u2015]\d{3}|\d(?: \d){5})[^\w\n$€£¥]*$"#,
        // A four-digit sign-in code can look exactly like a year.
        #"(?i)\b(?:(?:use|enter|your|verification|security|log[- ]?in|sign[- ]?in|one[- ]time)\s+(?:(?:this|the)\s+)?code|pin|otp)\s+(?:19|20)\d\d\b"#,
        // Things shaped like a key, wherever they are.
        #"\b(?:sk|pk|rk|ghp|gho|ghs|xox[abp])[-_][-_A-Za-z0-9]{8,}|\b(?:AKIA|AIza|eyJ)[-_A-Za-z0-9]{8,}|\b[0-9a-fA-F]{32,}\b|BEGIN [A-Z ]*PRIVATE KEY"#,
        #"\b[A-Z0-9]{4,8}(?:-[A-Z0-9]{4,8}){3,}\b|\b(?=[-_+=A-Za-z0-9]{16})(?:[-_+=A-Za-z0-9]*?(?:[A-Za-z][0-9]|[0-9][A-Za-z])){3}"#,
    ])
    private static let noValue = #"(?!(?:string|str|int|bool|boolean|true|false|nil|null|none|optional)\b|\d{1,3}(?:[,;%\s]|$)|[A-Za-z_.]+ ?\([^)\s]*(?:\)|\s|$))"#
    /// Hashes and parcel numbers look like keys but open nothing.
    private static let harmless = patterns([#"(?i)\bcommit\s+[0-9a-f]{7,40}\b|\b1Z[0-9A-Z]{16}\b"#])
    private static let labelAtEnd = patterns(["(?i)(?:" + label + #"|\btoken|\bsecret)(?: for(?: \S+){1,3})?\W*$"#])

    /// Weak signs only mention such a thing: a name of plain words, and no
    /// words kept.
    private static let mentions = patterns(["(?i)" + label + #"|\b(?:tokens?|secrets?|credentials?|2fa|otp|authenticator)\b|(?-i:\bPINs?\b)|\bone-time\b|\bone[- ]time (?:code|pin)|\btwo[- ](?:factor|step)|(?:verification|security|log[- ]?in|sign[- ]?in) codes?\b"#])

    private static let codeWord = patterns(["(?i)" + code])
    /// Neither a year nor a price.
    private static let codeNumber = patterns([
        #"(?<![\d$€£¥]|[$€£¥] )(?!(?:19|20)\d\d(?!\d))(?:\d{4,8}|\d{3}[ \-\u2010-\u2015]\d{3}|\d\d?(?:[ \-]\d\d?){2,3})(?!\d| ?[€£¥])"#])
    /// Capitals with digits, which 4 or more characters make a code.
    private static let codeLetters = patterns([#"\b(?=[A-Z]*\d)(?=\d*[A-Z])[A-Z0-9]{4,}\b"#])
    /// Letters and digits in one word. "1990s" and "1080p" are ordinary.
    private static let mixedWord = patterns([#"(?!\b\d+[a-z]{1,2}\b)\b(?=[^\W_]*\d)(?=[^\W_]*\p{L})[^\W_]{5,}\b"#])
    /// A line that is nothing but a code: digits, or one word with digits in it.
    private static let codeAlone = patterns([
        #"^\W*(?!(?:19|20)\d\d(?:\W+(?:19|20)\d\d|\W\d\d?\W\d\d?)?\W*$)\d(?:[ \-\u2010-\u2015]?\d){3,7}[^\w$€£¥]*$"#,
        #"^\W*(?!\d+[a-z]{1,2}\W*$)(?=\S*\d)(?=\S*[A-Za-z])(?=\S{4})[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*\W*$"#])

    /// Addresses, and card, phone and account numbers by how many digits they
    /// have. Two years joined by a dash are neither.
    private static let privatePatterns = patterns([
        #"(?i)\b(?:[a-z][a-z0-9+.-]*://|www\.)\S+"#,
        #"[^\s<>()@,;:]+@[^\s<>()@,;:]+"#,
        #"\+?\(?(?<![A-Za-z\d])(?!(?:19|20)\d\d ?[-\u2010-\u2015] ?(?:19|20)\d\d\b)\d(?:[\s().\u2022\u00B7\-\u2010-\u2015]*\d){6,}"#,
        #"\d{5,}"#,
    ])

    private static func patterns(_ sources: [String]) -> [NSRegularExpression] {
        sources.map { try! NSRegularExpression(pattern: $0) }
    }

    private static func matches(_ patterns: [NSRegularExpression], _ text: String) -> Bool {
        patterns.contains { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
    }

    static func showsSecret(_ blocks: [Block]) -> Bool {
        let lines = blocks.map { Block(text: $0.text.replacingOccurrences(of: "\u{A0}", with: " "), box: $0.box) }
        let text = lines.map(\.text).joined(separator: "\n")
        guard !matches(secretSigns, removing(harmless, from: text)) else { return true }
        // An authenticator shows its code larger than anything else.
        let largest = lines.map(\.box.height).max() ?? 0
        if lines.contains(where: { $0.box.height == largest && $0.text.allSatisfy(\.isNumber) && $0.text.count == 6 }) { return true }
        let codes = lines.filter { matches(codeAlone, $0.text) }
        return lines.contains { line in
            // One word right under a label, or beside it, is its value.
            matches(labelAtEnd, line.text) && lines.contains {
                $0 != line && (-0.02...0.12).contains(line.box.midY - $0.box.midY) && $0.text.count >= 4
                    && !$0.text.contains(" ") && !isChrome($0.text) && !["email", "username"].contains($0.text.lowercased())
            } || matches(codeWord, line.text)
                && (matches(codeNumber + codeLetters, line.text) || codes.contains {
                    abs($0.box.midY - line.box.midY) < 0.2 || $0.box.height > line.box.height * 1.3
                })
        }
    }

    /// Whether the picture talks about passwords or codes without showing one.
    static func mentionsSecret(_ blocks: [Block]) -> Bool {
        blocks.contains { matches(mentions, $0.text) }
    }

    /// Tells which lines may become a name or be kept, whatever the signs above
    /// missed: none with a code in it, and where secrets are mentioned none of
    /// a single word.
    static func plainLines(in blocks: [Block]) -> (String) -> Bool {
        let isMentioned = mentionsSecret(blocks)
        let isCoded = isMentioned || blocks.contains { matches(codeWord, $0.text) }
        return { line in
            !matches(mixedWord + codeLetters + (isCoded ? codeNumber : []), line) && (!isMentioned || line.contains(" "))
        }
    }

    /// The words to keep for searching: none when secrets are mentioned, no
    /// codes, and no card number read as four pieces in a row.
    static func searchable(_ blocks: [Block]) -> String {
        guard !mentionsSecret(blocks) else { return "" }
        let isPlain = blocks.contains { matches(codeWord, $0.text) } ? plainLines(in: blocks) : { _ in true }
        let groups = blocks.filter { $0.text.count == 4 && $0.text.allSatisfy(\.isNumber) }
        return blocks.filter { block in
            let row = groups.contains(block) ? groups.filter { abs($0.box.midY - block.box.midY) < 0.03 } : []
            return isPlain(block.text) && !(row.count >= 3 && row.contains { matches(codeNumber, $0.text) })
        }.map { redacted($0.text) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The text without addresses and long numbers.
    static func redacted(_ text: String) -> String {
        removing(privatePatterns, from: text).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    private static func removing(_ patterns: [NSRegularExpression], from text: String) -> String {
        patterns.reduce(text) {
            $1.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: " ")
        }
    }

    // MARK: - Shaping

    static let maximumLength = 60

    /// A title fit for a file name, or nil when nothing worth reading is left.
    static func cleaned(_ raw: String) -> String? {
        let line = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var text = String(redacted(line).unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
        })
        // A document's file type says nothing the picture's own does not.
        text = text.replacingOccurrences(of: #"\.(docx?|x[l1i]sx?|pptx?|pdf|txt|pages|numbers|key)\b"#, with: "",
                                         options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"(\d):(\d)"#, with: "$1.$2", options: .regularExpression)
        for (bad, good) in [("/", "-"), (":", " -"), ("\\", "-"), ("|", "-")] {
            text = text.replacingOccurrences(of: bad, with: good)
        }
        text = text.split(separator: " ").joined(separator: " ")
        if text.count > maximumLength {
            let cut = text.prefix(maximumLength + 1)
            // Languages without spaces are cut where the room ends.
            let space = cut.lastIndex(of: " ").flatMap { text.distance(from: text.startIndex, to: $0) > 20 ? $0 : nil }
            text = String(text[..<(space ?? text.index(text.startIndex, offsetBy: maximumLength))])
        }
        while text.utf8.count > 180 { text.removeLast() }
        // After the cut, which can take the closing one, and before the ends
        // are trimmed, which must not leave a dot in front.
        if text.filter({ $0 == "(" }).count != text.filter({ $0 == ")" }).count {
            text = text.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
            text = text.split(separator: " ").joined(separator: " ")
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .,;-–—_•·*#$>=<\"“”'‘’«»`~…+&@{}[]"))
        let letters = text.filter(\.isLetter).count
        let wide = text.contains { ("\u{2E80}"..."\u{9FFF}").contains($0) || ("\u{AC00}"..."\u{D7AF}").contains($0) }
        guard letters >= (wide ? 2 : 3), letters * 4 >= text.filter({ $0 != " " }).count else { return nil }
        return text
    }

    /// "Chem lab grading rubric - Safari 2026-12-28.png"
    static func fileName(title: String, app: String?, date: Date?, fileExtension: String) -> String {
        // Windows and OneDrive refuse these; the title shown in Bento keeps them.
        var name = title.filter { !"?*<>\"".contains($0) }.split(separator: " ").joined(separator: " ")
        name = String(name.drop { $0 == "." || $0 == " " })
        if let app = app.flatMap(cleaned), title.range(of: app, options: .caseInsensitive) == nil {
            name += " - \(app)"
        }
        if let date {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            name += " " + formatter.string(from: date)
        }
        return fileExtension.isEmpty ? name : "\(name).\(fileExtension)"
    }

    // MARK: - The most prominent line

    /// Words every window has. A line made only of these names nothing.
    private static let chrome: Set<String> = Set("""
        file edit view window help format insert tools go history bookmarks profiles tab apple finder \
        ok cancel done save open close back next previous search settings share copy paste delete remove add new \
        home menu more sign in out log up reply send submit continue yes no all today yesterday now edited \
        delivered read message imessage untitled inbox untitled-1 loading total subtotal and or the of to
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// A menu bar read as one line, with the app's name in front.
    private static func isMenu(_ words: [String]) -> Bool {
        let menus = words.filter { ["file", "edit", "view", "window", "help", "format", "go", "history", "insert", "tools"].contains($0) }
        return menus.count >= 3 && words.count - menus.count <= 2
    }

    private static func isChrome(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return isMenu(words) || words.allSatisfy { chrome.contains($0) || $0.allSatisfy(\.isNumber) }
    }

    struct Pick: Equatable, Sendable {
        let title: String
        /// Much larger than the text around it, or a name found in code:
        /// already what the picture is about, so nobody else is asked.
        let isHeading: Bool
    }

    /// The heading if there is one, otherwise the line that says most.
    static func prominent(in blocks: [Block]) -> Pick? {
        let lines = blocks.filter { $0.box.height > 0 && !$0.text.isEmpty }
        guard !lines.isEmpty else { return nil }
        let isPlain = plainLines(in: blocks)
        let heights = lines.map(\.box.height).sorted()
        // The lower quarter, so a slide that is mostly heading still has one.
        let usual = heights[(heights.count - 1) / 4]
        if let name = codeName(in: lines), isPlain(name) { return Pick(title: name, isHeading: true) }
        let plain = lines.filter { isPlain($0.text) }
        let ranked = plain.compactMap { block -> (block: Block, pick: Pick, score: Double, isLarge: Bool)? in
            guard let title = cleaned(block.text), !isChrome(title) else { return nil }
            let words = title.split(separator: " ").count
            let ratio = Double(block.box.height / usual)
            let isLarge = lines.count > 1 && ratio >= 1.35
            // The recognizer's boxes vary a little with the letters in them.
            var score = ratio < 1.2 ? 1 : pow(min(ratio, 4), 1.4)
            // One small word is a label, and a long line is body text.
            if words == 1, !isLarge, title.count < 12 { score *= 0.6 }
            if words > 9 { score *= 0.75 }
            if title.count < block.text.count * 2 / 3 { score *= 0.5 }
            if block.text.range(of: #"\d[:.]\d\d\b"#, options: .regularExpression) != nil { score *= 0.6 }
            score *= 0.7 + 0.3 * Double(block.box.midY)
            return (block, Pick(title: title, isHeading: isLarge && ratio >= 1.6), score, isLarge)
        }
        guard let best = ranked.max(by: { $0.score < $1.score }) else { return nil }
        if best.isLarge, let whole = joinedHeading(from: best.block, in: plain) {
            return Pick(title: whole, isHeading: best.pick.isHeading)
        }
        return best.pick
    }

    /// A heading often wraps; its other lines have its size and its left edge
    /// or its middle.
    private static func joinedHeading(from block: Block, in lines: [Block]) -> String? {
        func follows(_ lower: CGRect, _ upper: CGRect) -> Bool {
            let gap = upper.minY - lower.maxY
            let ratio = lower.height / upper.height, size = min(lower.height, upper.height) / block.box.height
            // A last line without tall letters measures smaller than the rest.
            return size > 0.7 && ratio < 1.45
                && gap < upper.height * 0.35 && gap > -upper.height * 0.5
                && (abs(lower.minX - upper.minX) < 0.03 || abs(lower.midX - upper.midX) < 0.03)
        }
        var heading = [block]
        while let next = lines.first(where: { !heading.contains($0) && follows($0.box, heading.last!.box) }) {
            heading.append(next)
        }
        while let previous = lines.first(where: { !heading.contains($0) && follows(heading[0].box, $0.box) }) {
            heading.insert(previous, at: 0)
        }
        return heading.count > 1 ? cleaned(heading.map(\.text).joined(separator: " ")) : nil
    }

    /// Code and terminals have no headings. They are named after what went
    /// wrong, or after the first thing the code declares.
    private static func codeName(in lines: [Block]) -> String? {
        let text = lines.map(\.text).joined(separator: "\n")
        func matches(_ pattern: String) -> Range<String.Index>? {
            text.range(of: pattern, options: .regularExpression)
        }
        let signs = [#"(?m)^\s*[$%>] \w+"#, #"\w ?\(.*\)\s*[{:;]?"#, #"[{};]\s*(\n|$)"#, #"\b(import|return|let|var|const|def|func) \w"#,
                     #"Traceback|\.(py|js|ts|swift|go|rs|java|c)\b"#].filter { matches($0) != nil }.count
        guard signs >= 2 else { return nil }
        if let line = matches(#"(?m)^\W*(\w*(Error|Exception|ERROR)\b.*|(fatal|FAIL|FAILED|Tests)\b:.*)$"#),
           let title = cleaned(String(text[line])) { return title }
        guard let declared = matches(#"\b(class|struct|enum|protocol|interface|func|def|function|fn)\s+[A-Za-z_]\w{2,}"#),
              let name = text[declared].split(whereSeparator: \.isWhitespace).last else { return nil }
        return cleaned("\(name) code")
    }

    /// The recognizer sometimes answers "API" in Cyrillic letters that look
    /// the same. In a text that is otherwise Latin, those are put back.
    static func restoringLatin(_ blocks: [Block]) -> [Block] {
        let twins = Dictionary(uniqueKeysWithValues: zip("АВЕКМНОРСТХІЅЈаеорсхіѕј", "ABEKMHOPCTXISJaeopcxisj"))
        let scalars = blocks.flatMap(\.text.unicodeScalars)
        let latin = scalars.filter { $0.properties.isAlphabetic && $0.value < 0x250 }.count
        let cyrillic = scalars.filter { (0x400...0x52F).contains($0.value) }.count
        guard cyrillic > 0, latin > cyrillic * 4 else { return blocks }
        return blocks.map { Block(text: String($0.text.map { twins[$0] ?? $0 }), box: $0.box) }
    }

    // MARK: - Checking the model's answer

    /// Small models like to add a place or a person nobody mentioned. A name
    /// from one counts only when most of its longer words are in the picture's
    /// text, and every capitalized one after the first is.
    static func isGrounded(_ title: String, in text: String) -> Bool {
        func fold(_ value: some StringProtocol) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let source = fold(text)
        func isFound(_ word: Substring) -> Bool {
            let word = fold(word)
            return source.contains(word.count > 5 ? String(word.prefix(word.count - 2)) : word)
        }
        let words = title.split { !$0.isLetter && !$0.isNumber }
        guard words.dropFirst().allSatisfy({ $0.first?.isUppercase != true || isFound($0) }) else { return false }
        let longer = words.filter { $0.count > 3 }
        guard !longer.isEmpty else { return source.contains(fold(title)) }
        return longer.filter(isFound).count * 2 >= longer.count
    }
}
