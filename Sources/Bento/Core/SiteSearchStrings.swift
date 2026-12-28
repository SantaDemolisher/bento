// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Words for the launcher's site search. English for every language until
/// Bento is translated.
struct SiteSearchStrings {
    let searchFormat = "Search %@"
    let openFormat = "Open %@"
    let keywordHintFormat = "Type “%@” and a space · %@"
    let searchAction = "Search"
    let settingsTitle = "Site Search"
    let settingsEnabled = "Search sites with a keyword"
    let settingsNote = "Type a keyword and a space in the launcher, like “yt lofi girl”, to search that site in your default browser. Any keyword with a colon works too, like “youtube:”. Searches go straight to the site you pick; Bento sends nothing itself."
    let settingsKeyword = "Keyword"
    let settingsCustomTitle = "Your Sites"
    let settingsCustomNote = "Add any site that has a search page. Search for “test” on it, copy the address, and put {query} where “test” was."
    let settingsAdd = "Add Site"
    let settingsName = "Name"
    let settingsAddress = "https://example.com/search?q={query}"
    let settingsRestore = "Restore Defaults"
    let settingsTaken = "Another site already uses this keyword"
    let settingsBadAddress = "Needs a web address with {query} in it"
    let commandTitle = "Site Search Settings"

    static let enUS = SiteSearchStrings()

    static func language(_ language: AppLanguage) -> SiteSearchStrings {
        _ = language
        return .enUS
    }

    static var current: SiteSearchStrings { language(L10n.shared.language) }
}
