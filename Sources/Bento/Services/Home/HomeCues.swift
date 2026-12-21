// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreAudio
import AudioToolbox
import Foundation

/// Bento: cues — what the Play a playlist step understands: a Spotify link, an
/// Apple Music link, the name of a playlist in the Music app, or any other link.
enum HomeMusic {
    enum App: Equatable { case spotify, music, other }

    struct Target: Equatable {
        let app: App
        /// Opened first, so the playlist is on screen; nil for a playlist named in Music.
        let url: URL?
        /// What osascript needs to start it playing; nil when it can only be opened.
        let playArguments: [String]?
    }

    static let timeout: TimeInterval = 30
    private static let spotifyKinds: Set<String> = ["playlist", "album", "track", "artist", "show", "episode"]

    static func target(from text: String) throws -> Target {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw HomeAutomationError("Paste a link to a playlist.") }
        if text.lowercased().hasPrefix("spotify:") { return try spotify(text.split(separator: ":").map(String.init)) }
        let hosts = ["open.spotify.com/", "music.apple.com/"]
        let address = hosts.contains { text.lowercased().hasPrefix($0) } ? "https://" + text : text
        guard let parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(), !scheme.isEmpty else {
            return Target(app: .music, url: nil, playArguments: musicScript + [text])
        }
        switch parts.host?.lowercased() {
        case "open.spotify.com", "play.spotify.com":
            return try spotify(parts.path.split(separator: "/").map(String.init))
        case "spotify.link", "spotify.app.link":
            throw HomeAutomationError("Use the playlist's own link: in Spotify, Share › Copy link to playlist.")
        case "music.apple.com":
            var music = parts
            music.scheme = "music"
            return Target(app: .music, url: music.url, playArguments: nil)
        default:
            guard let url = try? HomeLink.url(from: address) else {
                throw HomeAutomationError("This link isn't complete. Copy it again and paste it here.")
            }
            return Target(app: .other, url: url, playArguments: nil)
        }
    }

    /// The kind and id from a link's path or a Spotify URI, wherever they sit
    /// ("intl-de/playlist/…", "user:name:playlist:…").
    private static func spotify(_ parts: [String]) throws -> Target {
        guard let index = parts.lastIndex(where: { spotifyKinds.contains($0) }), index + 1 < parts.count,
              parts[index + 1].range(of: #"^[A-Za-z0-9]{22}$"#, options: .regularExpression) != nil else {
            throw HomeAutomationError("This isn't a link to a Spotify playlist, album, song or show.")
        }
        let uri = "spotify:\(parts[index]):\(parts[index + 1])"
        return Target(app: .spotify, url: URL(string: uri), playArguments: spotifyScript + [uri])
    }

    // Both scripts take what to play as an argument, never as script text.

    /// Spotify can take a few seconds to open before it answers.
    private static let spotifyScript = ["-e", """
    on run argv
      repeat 15 times
        try
          tell application id "com.spotify.client"
            play track (item 1 of argv)
            delay 0.6
            if player state is playing then return
          end tell
        on error message number code
          if code is -1743 then error message number code
        end try
        delay 0.6
      end repeat
      error "not playing"
    end run
    """]
    private static let musicScript = ["-e", """
    on run argv
      tell application id "com.apple.Music" to play playlist (item 1 of argv)
    end run
    """]

    /// Nil when it is playing; otherwise the step's failure message.
    static func failure(status: Int32, timedOut: Bool, output: Data, app: App) -> String? {
        guard timedOut || status != 0 else { return nil }
        let name = app == .spotify ? "Spotify" : "Music"
        let reply = String(decoding: output, as: UTF8.self)
        if reply.contains("-1743") {
            return "Bento isn't allowed to start music in \(name) yet. Turn it on in System Settings › Privacy & Security › Automation."
        }
        if app == .music, reply.contains("-1728") { return "Music has no playlist with that name." }
        return "\(name) opened but didn't start playing."
    }
}

/// Bento: cues — the Ask Alexa step says the request out loud, so any Echo
/// that can hear the Mac answers it: no account, no skill, no network.
enum HomeAlexa {
    static let tool = "/usr/bin/say"
    static let timeout: TimeInterval = 20

    static func phrase(for request: String) throws -> String {
        // "[[" starts a command for the voice, such as one that silences it.
        let words = request.replacingOccurrences(of: "[[", with: " ").replacingOccurrences(of: "]]", with: " ")
            .split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { throw HomeAutomationError("Type what to ask Alexa, such as “play rain sounds”.") }
        let text = String(words.joined(separator: " ").prefix(200))
        let named = words.prefix(2).contains { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) == "alexa" }
        // An Echo can be set to answer to another name, written "Computer, …".
        let renamed = ["echo,", "computer,", "amazon,", "ziggy,"].contains(words[0].lowercased())
        return named || renamed ? text : "Alexa, " + text
    }

    static func arguments(phrase: String, device: AudioObjectID?) -> [String] {
        (device.map { ["-a", String($0)] } ?? []) + [phrase]
    }

    /// Loud enough to be heard across a room, never quieter than it already is.
    static func spokenVolume(current: Float) -> Float { max(current, 0.6) }
}

/// Speaks through the Mac's own speakers even while sound goes to headphones
/// or is muted, and puts the volume back afterwards.
enum HomeAlexaSpeaker {
    static func say(_ phrase: String, run: ([String]) async throws -> Void) async throws {
        // Only the Mac's own speakers are turned up. Anything else may be on
        // someone's ears, so it speaks there as loud as it already is.
        guard let device = speakers() else { return try await run(HomeAlexa.arguments(phrase: phrase, device: nil)) }
        let muted = read(device, kAudioDevicePropertyMute, UInt32(0))
        let volume = read(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float(0))
        if muted == 1 { write(device, kAudioDevicePropertyMute, UInt32(0)) }
        if let volume {
            write(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, HomeAlexa.spokenVolume(current: volume))
        }
        var failure: Error?
        do { try await run(HomeAlexa.arguments(phrase: phrase, device: device)) } catch { failure = error }
        let restored = [
            volume.map { write(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, $0) } ?? true,
            muted == 1 ? write(device, kAudioDevicePropertyMute, UInt32(1)) : true,
        ]
        if restored.contains(false) {
            throw HomeAutomationError("Bento couldn't put your speakers back to the volume they had.")
        }
        if let failure { throw failure }
    }

    /// The built-in speakers, on a Mac that has them.
    private static func speakers() -> AudioObjectID? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var uid = "BuiltInSpeakerDevice" as CFString
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<Value: BitwiseCopyable>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                                     _ initial: Value) -> Value? {
        var address = address(selector), value = initial, size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    @discardableResult
    private static func write<Value: BitwiseCopyable>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                                      _ value: Value) -> Bool {
        var address = address(selector), value = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value) == noErr
    }
}
