// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Dictation's words. English only, like every feature Bento adds.
struct DictationStrings {
    static let current = DictationStrings()

    let title = "Dictation"
    let hub = "Hold a shortcut, talk, and the text appears where your cursor is. Nothing leaves this Mac."
    let start = "Start Dictation"
    let finish = "Finish Dictation"
    let copyLast = "Copy Last Dictation"
    let commandHint = "Talk, and Bento types it"
    let caption = "Hold the shortcut while you talk, or press it twice to keep listening for up to ten minutes. Esc cancels. Speech becomes text on this Mac, and only the last result is kept, until Bento quits."
    let shortcut = "Dictation Shortcut"

    let listening = "Listening"
    func locked(_ shortcut: String) -> String { "\(shortcut) to finish" }
    let writing = "Writing"
    let inserted = "Inserted"
    let unsure = "Typed. If it isn’t there, copy it."
    let nothing = "Didn’t catch that"
    let holdHint = "Hold the shortcut while you talk, or press it twice to keep listening."

    let copied = "Copied"
    let copiedMoved = "Copied, because you moved to another window."
    let copiedNoField = "Copied, because no text field was selected."
    let copiedNoAccess = "Copied. To have Bento type it, allow Accessibility in System Settings."
    let copiedAgain = "Copied, because you started again before it was typed."
    let copiedNoPaste = "Copied, because it couldn’t be typed here."

    let stoppedSecure = "Dictation stopped, because macOS is protecting what is typed."
    let stoppedSession = "Dictation stopped with the screen."
    let stoppedMicrophone = "Dictation stopped, because the microphone went away."
    let stoppedMuted = "Dictation stopped, because the microphone was muted."
    let stoppedKeyboard = "Dictation stopped, because Bento is using the keyboard for something else."
    let stoppedLong = "Dictation stopped after ten minutes."
    let copyText = "Copy Text"

    let secure = "macOS is protecting what is typed right now, often for a password, so dictation can’t start."
    let microphoneDenied = "Bento isn’t allowed to use the microphone."
    let microphoneMuted = "The microphone is muted in Bento."
    let modelMissing = "Apple’s speech model for this language isn’t on this Mac yet."
    let modelDownloading = "Apple’s speech model is still downloading."
    let modelUnknown = "Dictation is getting ready. Try again in a moment."
    let languageUnsupported = "Apple has no speech model for this language."
    let macUnsupported = "This Mac can’t run Apple’s speech model."
    let systemUnsupported = "Needs macOS 26 or later."
    let failed = "That couldn’t be turned into text. Try again."
    let downloadFailed = "The download didn’t finish."
    let openSettings = "Open Settings"
    let download = "Download"

    let model = "Speech Model"
    let modelReady = "On this Mac"
    let modelDownloadHint = "It downloads once, from Apple. After that dictation works offline."
    let language = "Language"
    let systemLanguage = "Same as macOS"
    let microphone = "Microphone"
    let systemMicrophone = "Same as macOS"
    let missingMicrophone = "Not connected"
    let removeFillers = "Leave out “um” and “uh”"
    let removeFillersHint = "In English only. Code editors and terminals get every word."
    let words = "Names and Terms"
    let wordsHint = "One per line, spelled as you want it: useState also catches “use state”. If Apple writes something else, or a term has a symbol like + or #, put what Apple writes first: super base = Supabase."
}
