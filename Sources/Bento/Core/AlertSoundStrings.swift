// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Provides the display names used by macOS for built-in alert sounds.
///
/// Apple's `AlertSounds.loctable` renames several of the files shipped in
/// `/System/Library/Sounds`. This table mirrors those names so the sound
/// picker matches macOS rather than exposing the underlying file names.
enum AlertSoundStrings {
    /// Returns the macOS display name for a sound file.
    ///
    /// Sounds that do not have a renamed display name fall back to their
    /// original file name.
    static func displayName(for fileName: String) -> String {
        names[fileName] ?? fileName
    }

    /// Sorts sound file names by their visible display name.
    /// If two display names are identical, the
    /// underlying file names provide a deterministic tie-breaker.
    static func sortedNames(_ fileNames: [String]) -> [String] {
        fileNames.sorted {
            switch displayName(for: $0).compare(displayName(for: $1), options: [.caseInsensitive, .diacriticInsensitive],
                                                range: nil, locale: .english) {
            case .orderedAscending:
                return true
            case .orderedDescending:
                return false
            case .orderedSame:
                return $0.localizedStandardCompare($1) == .orderedAscending
            }
        }
    }

    private static let names: [String: String] = [
        "Basso": "Mezzo",
        "Blow": "Breeze",
        "Bottle": "Pebble",
        "Frog": "Jump",
        "Funk": "Funky",
        "Glass": "Crystal",
        "Hero": "Heroine",
        "Morse": "Pong",
        "Ping": "Sonar",
        "Pop": "Bubble",
        "Purr": "Pluck",
        "Sosumi": "Sonumi",
        "Submarine": "Submerge",
        "Tink": "Boop",
    ]
}
