// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import CoreWLAN

/// Types into the app with the caret, once the summoning chord is released
/// so characters don't land as shortcuts.
enum CommandBarTyping {
    static func post(text: String, targetPID: pid_t, attempt: Int) {
        let held = CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskAlternate, .maskShift, .maskControl])
        if attempt >= 100 {
            NSSound.beep()
            return
        }
        guard held.isEmpty else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) {
                post(text: text, targetPID: targetPID, attempt: attempt + 1)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            let canPost = {
                !IsSecureEventInputEnabled() && AXIsProcessTrusted()
                    && NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID
                    && MainActor.assumeIsolated { NSApp.keyWindow == nil }
            }
            guard canPost() else {
                NSSound.beep()
                return
            }
            TextSnippetService.postExpansion(deleteCount: 0,
                                             typedTrigger: "",
                                             text: text,
                                             trailingKeyCode: nil,
                                             trailingFlags: [],
                                             canPost: canPost)
        }
    }
}

/// Power, Wi-Fi and standard folder rows. Nothing here runs while the bar is closed.
enum CommandBarExtras {
    // MARK: - Power

    enum PowerAction: String, CaseIterable {
        case sleep, restart, shutDown, logOut

        var symbolName: String {
            switch self {
            case .sleep: return "moon.zzz"
            case .restart: return "arrow.clockwise.circle"
            case .shutDown: return "power"
            case .logOut: return "rectangle.portrait.and.arrow.right"
            }
        }

        /// Everything but sleep closes apps, so the row confirms first.
        var needsConfirmation: Bool { self != .sleep }

        fileprivate var appleScript: String? {
            switch self {
            case .sleep: return nil
            case .restart: return "tell application \"System Events\" to restart"
            case .shutDown: return "tell application \"System Events\" to shut down"
            case .logOut: return "tell application \"System Events\" to log out"
            }
        }
    }

    /// Sleep uses pmset (no permission needed); the rest send the Apple menu's
    /// own Apple Event.
    static func run(_ action: PowerAction) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let script = action.appleScript else {
                _ = Shell.run("/usr/bin/pmset", ["sleepnow"])
                return
            }
            let result = AppleScriptRunner.runDetailed(script)
            if !result.ok {
                DispatchQueue.main.async { NSSound.beep() }
            }
        }
    }

    // MARK: - Wi-Fi

    /// The last known Wi-Fi state, read in the background to keep CoreWLAN
    /// off the open path.
    static var cachedWiFiPower: Bool?

    /// Nil without a Wi-Fi interface. Blocking: call it off the main thread.
    static func readWiFiPowerState() -> Bool? {
        guard let interface = CWWiFiClient.shared().interface() else { return nil }
        return interface.powerOn()
    }

    /// Turns the radio on or off in the background; a failure beeps.
    static func setWiFiPower(_ on: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let interface = CWWiFiClient.shared().interface() else {
                DispatchQueue.main.async { NSSound.beep() }
                return
            }
            do {
                try interface.setPower(on)
            } catch {
                DispatchQueue.main.async { NSSound.beep() }
            }
        }
    }

    // MARK: - Folders people live in

    /// The folders every Mac has. Read once: display names ask Launch Services.
    static let standardFolders: [(name: String, url: URL)] = {
        let manager = FileManager.default
        let directories: [(FileManager.SearchPathDirectory, String)] = [
            (.downloadsDirectory, "Downloads"),
            (.documentDirectory, "Documents"),
            (.desktopDirectory, "Desktop"),
            (.moviesDirectory, "Movies"),
            (.picturesDirectory, "Pictures"),
            (.musicDirectory, "Music"),
        ]
        var folders: [(name: String, url: URL)] = []
        for (directory, fallbackName) in directories {
            guard let url = manager.urls(for: directory, in: .userDomainMask).first else { continue }
            let name = manager.displayName(atPath: url.path)
            folders.append((name.isEmpty ? fallbackName : name, url))
        }
        let home = manager.homeDirectoryForCurrentUser
        folders.append((manager.displayName(atPath: home.path), home))
        folders.append((manager.displayName(atPath: "/Applications"),
                        URL(fileURLWithPath: "/Applications")))
        return folders
    }()
}
