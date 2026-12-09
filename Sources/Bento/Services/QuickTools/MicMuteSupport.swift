// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Bento contributors

import Foundation

/// The decisions behind the microphone mute, kept apart from the audio calls
/// so tests can pin them down: what a device needs written to go quiet, what
/// gets saved, and what an unmute puts back.
enum MicMuteSupport {
    /// The app's own private aggregate devices: the mixer's, the island's
    /// level reader's and the recorder's. Each carries a tapped app's audio,
    /// not a microphone, so every device list skips them by name.
    static let ownDeviceNames: Set<String> = ["Bento Mixer", "Bento AirPlay", "Bento Island Levels",
                                              "Bento Recorder"]

    static func isOwnDevice(name: String) -> Bool {
        ownDeviceNames.contains(name)
    }

    /// A gain at or below this after our zero write is a driver rebound, not
    /// someone opening the microphone again.
    static let residualGainLimit = 0.01
    /// Devices without a readable stream layout still get the stereo pair.
    static let minimumChannelCount = 2

    /// One input control. The raw values are Core Audio's property selectors,
    /// spelled out so this file needs no audio import.
    struct Control: Equatable {
        enum Kind: UInt32 {
            case muteSwitch = 0x6D75_7465        // 'mute', kAudioDevicePropertyMute
            case virtualMainVolume = 0x766D_7663 // 'vmvc', kAudioHardwareServiceDeviceProperty_VirtualMainVolume
            case volume = 0x766F_6C6D            // 'volm', kAudioDevicePropertyVolumeScalar
        }
        let kind: Kind
        let element: UInt32
        /// Nil when the control exists but could not be read.
        var value: Double?
        var writable: Bool

        /// The saved-state key, "selector:element", as Bento 3.6.8 wrote it.
        var key: String { "\(kind.rawValue):\(element)" }
        var isGain: Bool { kind != .muteSwitch }
        /// What the control reads when it silences the input.
        var closedValue: Double { isGain ? 0 : 1 }
        var isClosed: Bool { value == closedValue }

        /// Volumes before switches when restoring, so a switch only opens onto
        /// the level it had. The virtual main volume scales every channel, so
        /// it goes first and the exact channel levels follow it.
        var restoreOrder: (Int, UInt32) {
            switch kind {
            case .virtualMainVolume: (0, element)
            case .volume: (1, element)
            case .muteSwitch: (2, element)
            }
        }

        static func isValidKey(_ key: String) -> Bool {
            let parts = key.split(separator: ":")
            guard parts.count == 2, let selector = UInt32(parts[0]), UInt32(parts[1]) != nil else { return false }
            return Kind(rawValue: selector) != nil
        }
    }

    /// The element numbers to look at: the main element, then every channel
    /// the stream layout names, never fewer than a stereo pair.
    static func elements(channelCount: Int?) -> [UInt32] {
        [0] + (1...UInt32(max(channelCount ?? minimumChannelCount, minimumChannelCount))).map { $0 }
    }

    /// Capture is silent when every level reads zero: the level is what
    /// recording apps actually hear, and on many Macs the switch alone does not
    /// stop it. A device with no level control counts its switch: the main
    /// one, or every channel's.
    static func isSilenced(_ controls: [Control]) -> Bool {
        let gains = controls.filter(\.isGain)
        if !gains.isEmpty { return gains.allSatisfy(\.isClosed) }
        let switches = controls.filter { !$0.isGain }
        if switches.contains(where: { $0.element == 0 && $0.isClosed }) { return true }
        let channels = switches.filter { $0.element != 0 }
        return !channels.isEmpty && channels.allSatisfy(\.isClosed)
    }

    struct MutePlan: Equatable {
        /// The values to put back on unmute. Saved before anything is written.
        var saved: [String: Double]
        var writes: [Control]
    }

    /// What muting one device takes. Nil leaves it alone: a microphone the
    /// user silenced themselves stays theirs, so unmuting never opens
    /// something this app did not close. A device already muted by this app
    /// keeps its first saved values, so an app raising the level while muted
    /// never becomes the level unmute returns to.
    static func mutePlan(_ controls: [Control], saved: [String: Double]?) -> MutePlan? {
        if saved == nil && isSilenced(controls) { return nil }
        var plan = MutePlan(saved: saved ?? [:], writes: [])
        for control in controls where control.writable {
            guard let value = control.value else { continue }
            if plan.saved[control.key] == nil { plan.saved[control.key] = value }
            if !control.isClosed { plan.writes.append(control) }
        }
        // The switch cuts sound at once; the levels follow it.
        plan.writes.sort { !$0.isGain && $1.isGain }
        return plan
    }

    /// The writes that put a device back, in restore order.
    static func restoreWrites(_ saved: [String: Double], controls: [Control]) -> [(control: Control, value: Double)] {
        controls.filter { $0.writable }
            .sorted { $0.restoreOrder < $1.restoreOrder }
            .compactMap { control in
                guard let target = saved[control.key] else { return nil }
                if let value = control.value, valuesMatch(value, target) { return nil }
                return (control, target)
            }
    }

    /// What is still owed after a restore. A control the device no longer has,
    /// or can no longer change, is nothing this app can put back, unless the
    /// device only just arrived and may not list it yet.
    static func outstanding(_ saved: [String: Double], after controls: [Control],
                            keepingUnavailable: Bool = false) -> [String: Double] {
        saved.filter { key, target in
            guard let control = controls.first(where: { $0.key == key }), control.writable else {
                return keepingUnavailable
            }
            return control.value.map { !valuesMatch($0, target) } ?? true
        }
    }

    static func valuesMatch(_ left: Double, _ right: Double) -> Bool {
        abs(left - right) < 0.001
    }

    /// Whether a control this app had closed was opened since `previous`, the
    /// readings after the last mute: a switch released, or a level raised past
    /// a driver's rebound. Used to follow a call app's own unmute button.
    static func reopened(_ controls: [Control], since previous: [String: Double]) -> Bool {
        controls.contains { control in
            guard let before = previous[control.key], let now = control.value else { return false }
            if control.isGain { return before == 0 && now > residualGainLimit }
            return before == 1 && now == 0
        }
    }

    /// Drop the level values from a saved device, keeping its switches: once
    /// the user sets a level themselves, unmute must not put an older one back.
    static func droppingGains(_ saved: [String: Double]) -> [String: Double] {
        saved.filter { key, _ in key.hasPrefix("\(Control.Kind.muteSwitch.rawValue):") }
    }

    // MARK: - Saved state

    /// The state on disk: whether mute is on, and the controls owed back per
    /// device UID, present or not.
    struct SavedState: Equatable {
        var muted: Bool
        var devices: [String: [String: Double]]
    }

    /// Reads the saved state, including what Bento 3.6.8 wrote. That version
    /// kept the mute request in `micMuteReleasePending` (a request id, or
    /// `true` while releasing), marked a finished release by storing that id
    /// under the empty key of `micMuteSavedControls`, listed the devices it
    /// owned in `micMuteMutedDevices`, and could store a device's controls as
    /// an encoded release checkpoint or the word "changing".
    static func savedState(active: Bool, releasePending: Any?, mutedDevices: [String]?,
                           savedControls: [String: Any]?) -> SavedState {
        let muted: Bool
        switch releasePending {
        case let request as String: muted = savedControls?[""] as? String != request
        case let releasing as Bool: muted = !releasing
        default: muted = active
        }
        var devices: [String: [String: Double]] = [:]
        for (uid, value) in savedControls ?? [:] where !uid.isEmpty {
            if let owned = mutedDevices, !owned.contains(uid) { continue }
            let controls = value as? [String: Double]
                ?? (value as? Data).flatMap { try? PropertyListDecoder().decode(Checkpoint.self, from: $0) }?.controls
                ?? [:]
            let valid = controls.filter { Control.isValidKey($0.key) && $0.value.isFinite && (0...1).contains($0.value) }
            if !valid.isEmpty { devices[uid] = valid }
        }
        return SavedState(muted: muted, devices: devices)
    }

    /// The part of a 3.6.8 release checkpoint that matters: what was still owed.
    private struct Checkpoint: Decodable {
        let controls: [String: Double]
    }
}
