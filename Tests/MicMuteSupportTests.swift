// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AudioToolbox
import CoreAudio
import Foundation

/// The microphone mute's decisions without any audio device: what a mute
/// writes and saves, what an unmute puts back, and how saved state is read,
/// including the format Bento 3.6.8 wrote.
enum MicMuteSupportTests {
    typealias Control = MicMuteSupport.Control

    static func run(_ suite: TestSuite) {
        controlKeys(suite)
        silence(suite)
        mutePlans(suite)
        restores(suite)
        callApps(suite)
        savedState(suite)
    }

    static func gain(_ value: Double?, element: UInt32 = 0, writable: Bool = true) -> Control {
        Control(kind: .volume, element: element, value: value, writable: writable)
    }

    static func muteSwitch(_ value: Double?, element: UInt32 = 0, writable: Bool = true) -> Control {
        Control(kind: .muteSwitch, element: element, value: value, writable: writable)
    }

    private static func controlKeys(_ suite: TestSuite) {
        suite.expect(Control.Kind.muteSwitch.rawValue == kAudioDevicePropertyMute
                     && Control.Kind.volume.rawValue == kAudioDevicePropertyVolumeScalar
                     && Control.Kind.virtualMainVolume.rawValue == kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                     "mute controls use Core Audio's own property selectors")
        suite.expect(gain(0.5, element: 2).key == "\(kAudioDevicePropertyVolumeScalar):2"
                     && Control.isValidKey("\(kAudioDevicePropertyMute):0")
                     && !Control.isValidKey("0") && !Control.isValidKey("1234:0"),
                     "saved keys name a known control and its element, as 3.6.8 wrote them")
        suite.expect(MicMuteSupport.elements(channelCount: 4) == [0, 1, 2, 3, 4]
                     && MicMuteSupport.elements(channelCount: 1) == [0, 1, 2]
                     && MicMuteSupport.elements(channelCount: nil) == [0, 1, 2],
                     "every input channel is covered, never fewer than the stereo pair")
    }

    private static func silence(_ suite: TestSuite) {
        suite.expect(!MicMuteSupport.isSilenced([muteSwitch(1), gain(0.75)])
                     && MicMuteSupport.isSilenced([muteSwitch(0), gain(0)])
                     && !MicMuteSupport.isSilenced([gain(0), gain(0.4, element: 1)])
                     && !MicMuteSupport.isSilenced([gain(nil)]),
                     "a live or unreadable level is not silence, even with the switch on")
        suite.expect(MicMuteSupport.isSilenced([muteSwitch(1)])
                     && MicMuteSupport.isSilenced([muteSwitch(0, element: 0), muteSwitch(1, element: 1), muteSwitch(1, element: 2)])
                     && !MicMuteSupport.isSilenced([muteSwitch(1, element: 1), muteSwitch(0, element: 2)])
                     && !MicMuteSupport.isSilenced([]),
                     "a device without levels counts its switches, and one with no controls is not silent")
    }

    private static func mutePlans(_ suite: TestSuite) {
        suite.expect(MicMuteSupport.mutePlan([muteSwitch(1), gain(0)], saved: nil) == nil,
                     "a microphone the user silenced is left alone")
        let plan = MicMuteSupport.mutePlan([gain(0.5), muteSwitch(0), gain(0.3, element: 1, writable: false)], saved: nil)
        suite.expect(plan?.saved == [gain(0.5).key: 0.5, muteSwitch(0).key: 0]
                     && plan?.writes.map(\.key) == [muteSwitch(0).key, gain(0.5).key],
                     "a mute saves every writable control, closes the switch first, then the level")
        let again = MicMuteSupport.mutePlan([gain(0.9), muteSwitch(1)], saved: plan?.saved)
        suite.expect(again?.saved == plan?.saved && again?.writes.map(\.key) == [gain(0.9).key],
                     "re-applying keeps the first saved level, not the one an app raised it to")
        suite.expect(MicMuteSupport.mutePlan([gain(0), muteSwitch(1)], saved: [gain(0).key: 0.5])
                        == .init(saved: [gain(0).key: 0.5, muteSwitch(1).key: 1], writes: []),
                     "a device this app muted stays its own while quiet, and gets nothing written")
        suite.expect(MicMuteSupport.mutePlan([gain(nil), muteSwitch(0, writable: false)], saved: nil)
                        == .init(saved: [:], writes: []),
                     "unreadable or read-only controls are neither saved nor written")
    }

    private static func restores(_ suite: TestSuite) {
        let virtualMain = Control(kind: .virtualMainVolume, element: 0, value: 0, writable: true)
        let saved = [muteSwitch(0).key: 0, gain(0, element: 2).key: 0.8, gain(0, element: 1).key: 0.2, virtualMain.key: 0.5]
        let writes = MicMuteSupport.restoreWrites(saved, controls: [muteSwitch(1), gain(0, element: 1), gain(0, element: 2), virtualMain])
        suite.expect(writes.map(\.control.key) == [virtualMain.key, gain(0, element: 1).key, gain(0, element: 2).key, muteSwitch(0).key]
                     && writes.map(\.value) == [0.5, 0.2, 0.8, 0],
                     "restore sets the main level, then each channel's exact level, and opens the switch last")
        suite.expect(MicMuteSupport.restoreWrites([muteSwitch(0).key: 1, gain(0).key: 0.5],
                                                  controls: [muteSwitch(1), gain(0)]).map(\.control.key) == [gain(0).key],
                     "a switch the user had on stays on")
        suite.expect(MicMuteSupport.outstanding(saved, after: [muteSwitch(0), gain(0.2, element: 1), gain(0.8, element: 2), virtualMain]).keys.sorted()
                        == [virtualMain.key],
                     "a control that didn't take is still owed")
        suite.expect(MicMuteSupport.outstanding([gain(0).key: 0.5, gain(0.5, element: 3).key: 0.5, muteSwitch(0).key: 0],
                                                after: [gain(nil), muteSwitch(1, writable: false)]) == [gain(0).key: 0.5],
                     "an unreadable level stays owed; a vanished or read-only control is dropped")
        suite.expect(MicMuteSupport.outstanding([gain(0.5, element: 3).key: 0.5, muteSwitch(0).key: 0],
                                                after: [muteSwitch(1, writable: false)],
                                                keepingUnavailable: true).count == 2,
                     "a device that only just arrived keeps every saved level owed")
        suite.expect(MicMuteSupport.droppingGains([gain(0).key: 0.5, muteSwitch(0).key: 0, gain(0.4, element: 1).key: 0.4])
                        == [muteSwitch(0).key: 0],
                     "a level the user sets replaces the saved one, and the switch is still owed")
    }

    private static func callApps(_ suite: TestSuite) {
        let closed = [gain(0).key: 0.0, muteSwitch(0).key: 1]
        suite.expect(MicMuteSupport.reopened([gain(0.6), muteSwitch(1)], since: closed)
                     && MicMuteSupport.reopened([gain(0), muteSwitch(0)], since: closed),
                     "raising the level or releasing the switch reopens a muted microphone")
        suite.expect(!MicMuteSupport.reopened([gain(0.005), muteSwitch(1)], since: closed)
                     && !MicMuteSupport.reopened([gain(nil), muteSwitch(1)], since: closed)
                     && !MicMuteSupport.reopened([gain(0.6)], since: [gain(0).key: 0.3]),
                     "a driver's tiny rebound, an unreadable level or one that was never closed is no reopening")
    }

    /// Exactly what Bento 3.6.8 kept for a user muted at upgrade time.
    private static func savedState(_ suite: TestSuite) {
        let master = "\(kAudioDevicePropertyVolumeScalar):0"
        let switchKey = "\(kAudioDevicePropertyMute):0"
        let request = "6B9C1E52-0F0A-4C1B-9E55-3A7D7A1F0C11"
        let controls: [String: Any] = [
            "BuiltInMicrophoneDevice": [master: 0.62, switchKey: 0.0],
            "AppleUSBAudioEngine:Headset": [master: 0.4],
            "Unowned": [master: 0.9],
        ]
        let muted = MicMuteSupport.savedState(active: true, releasePending: request,
                                              mutedDevices: ["BuiltInMicrophoneDevice", "AppleUSBAudioEngine:Headset"],
                                              savedControls: controls)
        suite.expect(muted.muted && muted.devices == ["BuiltInMicrophoneDevice": [master: 0.62, switchKey: 0],
                                                      "AppleUSBAudioEngine:Headset": [master: 0.4]],
                     "a 3.6.8 mute stays on, with each owned microphone's levels to give back")

        var released = controls
        released[""] = request
        suite.expect(!MicMuteSupport.savedState(active: true, releasePending: request, mutedDevices: nil,
                                                savedControls: released).muted
                     && !MicMuteSupport.savedState(active: true, releasePending: true, mutedDevices: nil,
                                                   savedControls: controls).muted,
                     "a 3.6.8 release that was accepted or still underway means unmuted")
        suite.expect(MicMuteSupport.savedState(active: true, releasePending: nil, mutedDevices: nil, savedControls: nil)
                        == .init(muted: true, devices: [:])
                     && !MicMuteSupport.savedState(active: false, releasePending: nil, mutedDevices: nil, savedControls: nil).muted,
                     "without a 3.6.8 request, the mute flag alone decides")

        struct Checkpoint: Encodable {
            let controls: [String: Double]
            let protectedChannels: [UInt32]
            let unverified: Set<String>?
        }
        let checkpoint = try? PropertyListEncoder().encode(
            Checkpoint(controls: [master: 0.62], protectedChannels: [1], unverified: [master]))
        let midRelease = MicMuteSupport.savedState(
            active: false, releasePending: true, mutedDevices: ["BuiltInMicrophoneDevice", "Headset"],
            savedControls: ["BuiltInMicrophoneDevice": checkpoint as Any, "Headset": "changing",
                            "": request])
        suite.expect(!midRelease.muted && midRelease.devices == ["BuiltInMicrophoneDevice": [master: 0.62]],
                     "a 3.6.8 release checkpoint still gives its levels back, and a write of unknown outcome is dropped")
        suite.expect(MicMuteSupport.savedState(active: true, releasePending: nil, mutedDevices: nil,
                                               savedControls: ["mic": ["0": 0.5, master: 2, switchKey: 1]]).devices
                        == ["mic": [switchKey: 1]],
                     "unknown control names and impossible levels are not restored")
    }
}
