// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Words for the launcher's site search. English for every language until
/// Bento is translated.
struct SiteSearchStrings {
    let searchFormat: String
    let openFormat: String
    let keywordHintFormat: String
    let searchAction: String
    let settingsTitle: String
    let settingsEnabled: String
    let settingsNote: String
    let settingsKeyword: String
    let settingsCustomTitle: String
    let settingsCustomNote: String
    let settingsAdd: String
    let settingsName: String
    let settingsAddress: String
    let settingsRestore: String
    let settingsTaken: String
    let settingsBadAddress: String
    let commandTitle: String

    static let enUS = SiteSearchStrings(
        searchFormat: "Search %@",
        openFormat: "Open %@",
        keywordHintFormat: "Type “%@” and a space · %@",
        searchAction: "Search",
        settingsTitle: "Site Search",
        settingsEnabled: "Search sites with a keyword",
        settingsNote: "Type a keyword and a space in the launcher, like “yt lofi girl”, to search that site in your default browser. Any keyword with a colon works too, like “youtube:”. Searches go straight to the site you pick; Bento sends nothing itself.",
        settingsKeyword: "Keyword",
        settingsCustomTitle: "Your Sites",
        settingsCustomNote: "Add any site that has a search page. Search for “test” on it, copy the address, and put {query} where “test” was.",
        settingsAdd: "Add Site",
        settingsName: "Name",
        settingsAddress: "https://example.com/search?q={query}",
        settingsRestore: "Restore Defaults",
        settingsTaken: "Another site already uses this keyword",
        settingsBadAddress: "Needs a web address with {query} in it",
        commandTitle: "Site Search Settings")

    static func language(_ language: AppLanguage) -> SiteSearchStrings {
        _ = language
        return .enUS
    }

    static var current: SiteSearchStrings { language(L10n.shared.language) }
}
