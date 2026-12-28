// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchMusicExtrasStrings {
    let lyrics = "Lyrics"
    let lyricsDescription = "Follow the lyrics of the current song in the Dynamic Island."
    let enableLyrics = "Show lyrics"
    let online = "Find lyrics online"
    let onlineHint = "While lyrics are open, send the song title, artist, album and duration to lrclib.net. Imported lyrics stay on this Mac. Song titles, artist names and albums may also be checked with musicbrainz.org."
    let importLyrics = "Import lyrics…"
    let importHint = "Choose timed lyrics for the current recording. They are kept only while this song is open."
    let loading = "Loading lyrics…"
    let unavailable = "No matching lyrics for this recording."
    let failed = "Could not load the lyrics."
    let retry = "Try again"
    let instrumental = "Instrumental"
    let waiting = "Waiting for the first verse"
    let noPosition = "The player does not share its position."
    let offset = "Timing"
    let earlier = "Earlier"
    let later = "Later"
    let reset = "Reset"
    let actionFailed = "The player did not switch to this song."
    let playbackFailed = "Could not change playback."
    let allowPlayback = "Allow playback control"
    let automationPermission = "Playback automation"
    let automationExplanation = "Some music apps require permission for their playback controls. Authorize the selected player from Dynamic Island; access is granted separately for each app."
    let queue = "Up next"
    let queueDescription = "See the actual upcoming songs shared by your player."
    let enableQueue = "Show upcoming songs"
    let queueUnavailable = "This player does not share its upcoming songs."
    let queueEmpty = "No upcoming songs"
    let playNow = "Play now"
    let refresh = "Refresh"
    let openPlayer = "Open player"
    let playbackSource = "Playback source"
    let automaticSource = "Automatic"
    let includeOtherPlayers = "Automatically include videos and other apps"
    let liveEqualizer = "Bars follow the music"
    /// One line for the features hub, where the hint below would not fit.
    let liveEqualizerDescription = "Move the Dynamic Island bars with the sound your player makes."
    let liveEqualizerHint = "Listens to the player’s own audio output to move the bars. macOS asks once to allow system audio recording. Nothing is stored or sent. Without it, the bars keep their usual motion."
    let liveEqualizerUnavailable = "Needs macOS 14.4 or later."
    let shuffle = "Shuffle"
    let showVolume = "Show volume in the player"
    let preferredPlayer = "Open when nothing is playing"
    let preferredPlayerHint = "The cover and the playback buttons open this app. Automatic opens the music app that played last, then Spotify or Apple Music."
    /// "Open Spotify", with the app's name in place of %@.
    let openNamedPlayer = "Open %@"
    let browserCovers = "Find covers for Firefox and Zen"
    let browserCoversHint = "When Firefox, Zen or another Firefox-based browser plays without a sharp cover, read its saved session on this Mac to find the song’s YouTube tab and load its thumbnail from i.ytimg.com. If no tab shows the song but a YouTube Music tab is open, send the song title, artist and region to itunes.apple.com and load the album art from mzstatic.com."
}

extension FeatureStrings {
    static func notchMusicExtras(_ language: AppLanguage) -> NotchMusicExtrasStrings { NotchMusicExtrasStrings() }
}
