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

    /// Signs that a picture shows a password, a key or a one-time code. Any of
    /// them means no name and no stored words at all: cutting out only the
    /// secret would mean knowing where it is.
    private static let secretSigns = patterns([
        #"(?i)pass[ _-]?(?:word|code|phrase)|passwort|kennwort|contraseña|mot de passe|palavra[- ]passe|\bsenha\b|wachtwoord|lösenord|пароль|パスワード|密码|密碼|비밀번호|كلمة المرور"#,
        #"(?i)\b(?:pass|passwd|pwd|pw)["']?\s*[:=]|[_-](?:pass|passwd|pwd|key)\w*\s*=|(?:token|secret|credential)s?(?:[_-]\w*)?["']?\s*[:=]\s*\S"#,
        #"(?im)(?:api|private|access|secret|licen[sc]e|product|recovery|encryption|security|ssh|signing|client|activation)[ _-]?keys?\b|^\W*(?:\w+ )?(?:token|secret)s?\W*$"#,
        #"(?i)\b(?:token|secret|key|code) is\s*:?\s*(?=\S*\d)\S{4,}|\b(?:recovery|seed|secret) phrase"#,
        #"(?i)\b(?:verification|security|log[- ]?in|sign[- ]?in|confirmation|access|authenti\w+|door|gate|entry|backup|unlock|pairing|activation|reset|sms) codes?\b"#,
        #"(?i)\b(?:otp|2fa|cv[vc]2?|authenticator)\b|\bone[- ]time\b|two[- ](?:factor|step)|bestätigungscode|código de verificación|code de vérification|codice di verifica|認証コード|确认码|验证码|驗證碼|인증번호"#,
        #"\bPINs?\b|(?m)^\W*\d{3}[ \-\u2010-\u2015]\d{3}\W*$"#,
        // Things shaped like a key, wherever they are.
        #"\b(?:sk|pk|rk|ghp|gho|ghs|xox[abp])[-_][-_A-Za-z0-9]{8,}|\b(?:AKIA|AIza|eyJ)[-_A-Za-z0-9]{8,}|\b[0-9a-fA-F]{32,}\b"#,
        #"\b[A-Z0-9]{4,8}(?:-[A-Z0-9]{4,8}){3,}\b|\b(?=[-_+=A-Za-z0-9]{16})(?:[-_+=A-Za-z0-9]*?(?:[A-Za-z][0-9]|[0-9][A-Za-z])){3}"#,
    ])
    /// "Code" and "pin" mean many things, so these count only next to a number.
    private static let codeWord = patterns([#"(?i)(?<!\b(?:qr|zip|postal|bar|area|country|dress|source|error|exit|status|color|colour|promo)[ -]?)\bcodes?\b|\bpin\b"#])
    private static let codeNumber = patterns([#"(?<!\d)\d{4,8}(?!\d)|(?<!\d)\d{3}[ \-\u2010-\u2015]\d{3}(?!\d)"#])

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
        guard !matches(secretSigns, lines.map(\.text).joined(separator: "\n")) else { return true }
        // An authenticator shows its code larger than anything else.
        let digits = lines.filter { $0.text.allSatisfy { $0.isNumber || " -–".contains($0) } && $0.text.filter(\.isNumber).count >= 4 }
        let largest = lines.map(\.box.height).max() ?? 0
        if digits.contains(where: { $0.box.height == largest && (5...8).contains($0.text.filter(\.isNumber).count) }) { return true }
        return lines.contains { line in
            matches(codeWord, line.text)
                && (matches(codeNumber, line.text) || digits.contains {
                    abs($0.box.midY - line.box.midY) < 0.2 || $0.box.height > line.box.height * 1.3
                })
        }
    }

    /// The text without addresses and long numbers.
    static func redacted(_ text: String) -> String {
        var result = text
        for pattern in privatePatterns {
            result = pattern.stringByReplacingMatches(
                in: result, range: NSRange(result.startIndex..., in: result), withTemplate: " ")
        }
        return result.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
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
        let heights = lines.map(\.box.height).sorted()
        // The lower quarter, so a slide that is mostly heading still has one.
        let usual = heights[(heights.count - 1) / 4]
        if let name = codeName(in: lines) { return Pick(title: name, isHeading: true) }
        let ranked = lines.compactMap { block -> (block: Block, pick: Pick, score: Double, isLarge: Bool)? in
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
        if best.isLarge, let whole = joinedHeading(from: best.block, in: lines) {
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
        let signs = [#"(?m)^\s*[$%>] \w+"#, #"\w\(.*\)\s*[{:;]?"#, #"[{};]\s*(\n|$)"#, #"\b(import|return|let|var|const|def|func) \w"#,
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
