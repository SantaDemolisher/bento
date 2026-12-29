// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Words for the launcher's site search.
struct SiteSearchStrings {
    let searchFormat = "Search %@"
    let openFormat = "Open %@"
    let keywordHintFormat = "Type “%@” and a space · %@"
    let settingsTitle = "Site Search"
    let settingsNote = "Type a keyword and a space in the launcher, like “yt lofi girl”, to search that site in your default browser. Any keyword with a colon works too, like “youtube:”. Searches go straight to the site you pick; Bento sends nothing itself."
    let settingsKeyword = "Keyword"
    let settingsCustomNote = "Add any site that has a search page. Search for “test” on it, copy the address, and put {query} where “test” was."
    let settingsAddress = "https://example.com/search?q={query}"
    let settingsTaken = "Another site already uses this keyword"
    let settingsBadAddress = "Needs a web address with {query} in it"
}
