// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The emoji the command bar can type at the cursor, and the words that find them.
enum CommandBarEmoji {
    /// Names come from Unicode itself, so there is no list to maintain.
    struct Emoji {
        let character: String
        let identity: String
        let name: String
        let keywords: String
    }

    /// The five skin tones variants Unicode offers, and the yellow default.
    /// Raw values are the stored preference, so they never change.
    enum SkinTone: String, CaseIterable, Identifiable {
        case none = ""
        case light
        case mediumLight
        case medium
        case mediumDark
        case dark

        var id: String { rawValue }

        /// The modifier that carries this tone, or nothing for the default.
        var modifier: Unicode.Scalar? {
            switch self {
            case .none: return nil
            case .light: return Unicode.Scalar(0x1F3FB)
            case .mediumLight: return Unicode.Scalar(0x1F3FC)
            case .medium: return Unicode.Scalar(0x1F3FD)
            case .mediumDark: return Unicode.Scalar(0x1F3FE)
            case .dark: return Unicode.Scalar(0x1F3FF)
            }
        }

        /// The raised hand in this tone, for the picker.
        var swatch: String { CommandBarEmoji.applying(self, to: "✋") }
    }

    /// The emoji people reach for most. They lead browsing and break search ties.
    private static let popularEmojiCharacters = [
        "😀", "😃", "😄", "😁", "😆", "😅", "🤣", "😂", "🙂", "🙃", "😉", "😊",
        "😍", "🥰", "😘", "😗", "😜", "🤪", "🤔", "🤗", "🤩", "🥳", "😎", "🤓",
        "😐", "😑", "😶", "🙄", "😏", "😥", "😮", "😴", "😌", "😔", "😪", "🤤",
        "😭", "😢", "😤", "😠", "😡", "🤬", "🤯", "😳", "🥺", "😱", "😨", "😰", "💀", "☠️",
        "🙏", "👍", "👎", "👌", "🤌", "✌️", "🤞", "🤟", "🤘", "👏", "🙌", "👐",
        "💪", "🫶", "👋", "🤝", "✍️", "💅", "👀", "🧠", "🫀", "🦾", "🦿", "👣",
        "❤️", "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "💔", "❣️", "💕", "💞",
        "🔥", "✨", "⭐️", "🌟", "💫", "⚡️", "☀️", "🌤", "☁️", "🌧", "⛈", "❄️",
        "🎉", "🎊", "🎁", "🎂", "🍰", "🍕", "🍔", "🍟", "🌮", "🍣", "🍎", "🍌",
        "☕️", "🍺", "🍻", "🥂", "🍷", "🧉", "🥤", "🍫", "🍪", "🍩", "🥐", "🧀",
        "🚀", "✈️", "🚗", "🚕", "🚲", "🛴", "🏠", "🏢", "🌍", "🌎", "🌏", "🗺",
        "💻", "🖥", "⌨️", "🖱", "📱", "⌚️", "🎧", "📷", "🔋", "💾", "🖨", "📡",
        "📁", "📂", "📄", "📌", "📎", "🔖", "🔍", "🔒", "🔓", "🔑", "🛠", "⚙️",
        "✅", "❌", "⚠️", "❓", "❗️", "💡", "🔔", "🔕", "♻️", "🆗", "🆕", "🔝",
        "🐶", "🐱", "🐭", "🐰", "🦊", "🐻", "🐼", "🐨", "🦁", "🐮", "🐷", "🐸",
        "🌱", "🌲", "🌳", "🌴", "🌵", "🌷", "🌸", "🌹", "🌺", "🌻", "🍀", "🍁",
        "⏰", "⏳", "📅", "📈", "📉", "📊", "💰", "💳", "🏆", "🥇", "🎯", "🧩",
    ]

    /// Everyday search words that Unicode's formal names lack.
    private static let aliases: [String: String] = [
        "😂": "haha lol roflmao laugh laughing tears funny",
        "🤣": "haha lol rofl roflmao laugh laughing funny",
        "😊": "happy smile blush",
        "🥰": "love affection hearts",
        "😘": "kiss love",
        "😎": "cool sunglasses",
        "🤔": "think thinking hmm",
        "🙄": "eyeroll whatever",
        "😭": "cry crying sad sob",
        "🥺": "please pleading puppy eyes",
        "😡": "angry mad rage",
        "🤬": "swear cursing angry",
        "🤷": "idk shrug whatever",
        "💀": "dead death dying skeleton halloween",
        "☠️": "dead death danger poison pirate",
        "🙏": "appreciate please thanks thank thx you pray prayer high five",
        "👍": "yes good approve like okay",
        "👎": "no bad disapprove dislike",
        "👌": "okay perfect good",
        "👏": "clap applause congrats congratulations",
        "🙌": "hooray celebrate praise",
        "🫶": "love heart hands",
        "👀": "look looking eyes see",
        "❤️": "love heart red",
        "💔": "heartbreak broken heart sad",
        "🔥": "fire hot lit trending",
        "✨": "sparkle sparkles magic clean",
        "🎉": "party celebrate celebration congrats congratulations",
        "✅": "check done yes complete success",
        "❌": "cross no wrong error fail",
        "⚠️": "warning caution alert",
        "💡": "idea lightbulb tip",
        "🚀": "launch ship rocket fast",
    ]

    /// Popular emoji first, then every single-scalar emoji sorted by name. Built once.
    static let emoji: [Emoji] = {
        var seen: Set<String> = []
        func makeEmoji(_ character: String, aliasCharacter: String? = nil) -> Emoji? {
            let canonical = canonicalCharacter(character)
            guard seen.insert(canonical).inserted else { return nil }
            guard let name = unicodeName(of: character) else { return nil }
            return Emoji(character: character,
                         identity: aliasCharacter ?? character,
                         name: name,
                         keywords: aliases[aliasCharacter ?? character] ?? "")
        }

        let popular = popularEmojiCharacters.compactMap { character in
            makeEmoji(emojiPresentation(of: character), aliasCharacter: character)
        }
        let longTail = (0...0x1FAFF).compactMap(Unicode.Scalar.init)
            .compactMap { scalar -> String? in
                let isKeycapBase = scalar.value == 0x23
                    || scalar.value == 0x2A
                    || (0x30...0x39).contains(scalar.value)
                guard scalar.properties.isEmoji,
                      !scalar.properties.isEmojiModifier,
                      !(0x1F1E6...0x1F1FF).contains(scalar.value),
                      !(0x1F9B0...0x1F9B3).contains(scalar.value),
                      !isKeycapBase else { return nil }
                // Text-default emoji need the selector to display as emoji.
                return String(scalar)
                    + (scalar.properties.isEmojiPresentation ? "" : "\u{FE0F}")
            }
            .compactMap { makeEmoji($0) }
            .sorted { $0.name < $1.name }
        return popular + longTail
    }()

    /// Adds the emoji selector to a single text-default scalar; sequences stay as they are.
    private static func emojiPresentation(of character: String) -> String {
        let scalars = character.unicodeScalars
        guard scalars.count == 1,
              let scalar = scalars.first,
              scalar.properties.isEmoji,
              !scalar.properties.isEmojiPresentation else { return character }
        return character + "\u{FE0F}"
    }

    /// Single-scalar modifier bases take a tone, except the legacy family emoji,
    /// which has no RGI toned sequences.
    static func acceptsSkinTone(_ character: String) -> Bool {
        let base = canonicalCharacter(character).unicodeScalars
        guard base.count == 1, let scalar = base.first else { return false }
        return scalar.value != 0x1F46A && scalar.properties.isEmojiModifierBase
    }

    /// The emoji wearing a tone, without the variation selector (as the Mac's pickers write it).
    static func applying(_ tone: SkinTone, to character: String) -> String {
        guard let modifier = tone.modifier, acceptsSkinTone(character) else { return character }
        return canonicalCharacter(character) + String(modifier)
    }

    /// Without variation selectors, which change presentation, not identity.
    private static func canonicalCharacter(_ character: String) -> String {
        String(character.unicodeScalars.filter { $0.value != 0xFE0F && $0.value != 0xFE0E })
    }

    /// "❤️" becomes "heavy black heart".
    private static func unicodeName(of character: String) -> String? {
        guard let raw = canonicalCharacter(character).applyingTransform(StringTransform("Any-Name"), reverse: false)
        else { return nil }
        // The transform yields "\N{HEAVY BLACK HEART}" per scalar.
        let names = raw.components(separatedBy: "\\N{")
            .dropFirst()
            .map { $0.components(separatedBy: "}").first ?? "" }
            .filter { !$0.isEmpty && !$0.hasPrefix("ZERO WIDTH") }
        guard !names.isEmpty else { return nil }
        return names.joined(separator: " ").lowercased()
    }
}
