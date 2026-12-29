// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreAudio
import Foundation

/// The real headphone disconnect lowering and its restore run against an
/// in-memory pair of outputs. No device volume or mute switch is touched.
enum MixerHeadphonesDisconnectContract {
    struct MixerOutputDevice: Sendable {
        let uid: String
        let isHeadphones: Bool
        let audioObjectID: AudioObjectID
    }

    final class Mixer {
        typealias MixerOutputDevice = MixerHeadphonesDisconnectContract.MixerOutputDevice
        /// Volume per device; a device missing here cannot be lowered.
        static var volumes: [AudioObjectID: Float32] = [:]
        /// Mute per device; a device missing here has no mute switch.
        static var mutes: [AudioObjectID: Bool] = [:]
        static var muteSettable = true
        static var muteWrites: [Bool] = []

        let halQueue = DispatchQueue(label: "test.disconnect.hal")
        let outputRestoration = DispatchGroup()
        var loweredOutputState = LoweredOutputState()

        static func outputVolume(for device: AudioObjectID) -> Float32? { volumes[device] }
        static func setOutputVolume(_ volume: Float32, for device: AudioObjectID) -> Bool {
            guard volumes[device] != nil else { return false }
            volumes[device] = volume
            return true
        }
        static func outputMuted(for device: AudioObjectID) -> Bool? { mutes[device] }
        @discardableResult
        static func setOutputMuted(_ muted: Bool, for device: AudioObjectID) -> Bool {
            guard mutes[device] != nil, muteSettable else { return false }
            muteWrites.append(muted)
            mutes[device] = muted
            return true
        }
    }

    static func run(_ suite: TestSuite) {
        SoundServer.use { server in
            server.values[AudioProperty(2, kAudioDevicePropertyDeviceUID)] = "speakers"
            checks(suite)
        }
    }

    private static func checks(_ suite: TestSuite) {
        let headphones = MixerOutputDevice(uid: "headphones", isHeadphones: true, audioObjectID: 1)
        let speakers = MixerOutputDevice(uid: "speakers", isHeadphones: false, audioObjectID: 2)
        func reset(speakerVolume: Float32 = 0.6, speakerMuted: Bool? = false) {
            Mixer.volumes = [1: 0.5, 2: speakerVolume]
            Mixer.mutes = [1: false]
            Mixer.mutes[2] = speakerMuted
            Mixer.muteSettable = true
            Mixer.muteWrites = []
        }
        @Sendable func disconnect(percent: Int) -> Mixer.LoweredOutputState {
            Mixer.loweringOutputVolumeIfHeadphonesDisconnected(
                state: Mixer.LoweredOutputState(),
                previousDefaultUID: "headphones", previousOutputDevices: [headphones, speakers],
                nextDefaultUID: "speakers", nextOutputDevices: [speakers],
                lowerOnDisconnect: true, lowerToPercent: percent)
        }
        func reconnect(_ state: Mixer.LoweredOutputState) -> Mixer.LoweredOutputState {
            Mixer.loweringOutputVolumeIfHeadphonesDisconnected(
                state: state,
                previousDefaultUID: "speakers", previousOutputDevices: [speakers],
                nextDefaultUID: "headphones", nextOutputDevices: [headphones, speakers],
                lowerOnDisconnect: true, lowerToPercent: 0)
        }

        reset()
        var state = disconnect(percent: 0)
        suite.expect(Mixer.volumes[2] == 0 && Mixer.mutes[2] == true
                     && state.loweredOutput?.mutedByLowering == true,
                     "a headphone disconnect lowered to silence also mutes the speakers")
        state = reconnect(state)
        suite.expect(Mixer.volumes[2] == 0.6 && Mixer.mutes[2] == false && state.loweredOutput == nil,
                     "headphones coming back unmute the speakers the disconnect muted and restore their volume")

        reset()
        _ = disconnect(percent: 5)
        suite.expect(Mixer.mutes[2] == false && Mixer.muteWrites.isEmpty,
                     "a low but audible disconnect volume never touches the speakers' mute")

        reset(speakerVolume: 0.04)
        state = disconnect(percent: 25)
        suite.expect(Mixer.volumes[2] == 0.04 && state.loweredOutput == nil,
                     "disconnecting headphones never turns quiet speakers up to the lowering threshold")

        reset(speakerMuted: true)
        state = disconnect(percent: 0)
        suite.expect(state.loweredOutput?.mutedByLowering == false && Mixer.muteWrites.isEmpty,
                     "speakers muted before the disconnect are not recorded as muted by it")
        state = reconnect(state)
        suite.expect(Mixer.mutes[2] == true && Mixer.muteWrites.isEmpty,
                     "speakers muted before the disconnect stay muted when the headphones come back")

        reset()
        state = disconnect(percent: 0)
        Mixer.mutes[2] = false
        Mixer.muteWrites = []
        state = reconnect(state)
        suite.expect(Mixer.muteWrites.isEmpty && Mixer.mutes[2] == false,
                     "a mute switched off after the disconnect is not written again when the headphones come back")

        reset()
        state = disconnect(percent: 0)
        Mixer.volumes[2] = 0.3
        Mixer.muteWrites = []
        state = reconnect(state)
        suite.expect(Mixer.volumes[2] == 0.3 && Mixer.mutes[2] == true
                     && Mixer.muteWrites.isEmpty && state.loweredOutput == nil,
                     "speakers changed after the disconnect keep their volume and their mute when the headphones come back")

        reset()
        Mixer.muteSettable = false
        state = disconnect(percent: 0)
        suite.expect(Mixer.volumes[2] == 0 && state.loweredOutput?.mutedByLowering == false,
                     "a mute switch that cannot be set is not recorded as muted by the disconnect")

        reset()
        state = disconnect(percent: 0)
        Mixer.volumes[2] = nil
        state = reconnect(state)
        suite.expect(state.loweredOutput != nil, "a transient HAL read failure retains the speaker restore")
        Mixer.volumes[2] = 0
        Mixer.muteSettable = false
        state = reconnect(state)
        suite.expect(Mixer.volumes[2] == 0.6 && state.loweredOutput != nil,
                     "a failed unmute retains the outstanding mute after the volume is restored")
        Mixer.muteSettable = true
        state = reconnect(state)
        suite.expect(Mixer.mutes[2] == false && state.loweredOutput == nil,
                     "the next HAL refresh completes the remaining mute restore")

        for changedByUser in [false, true] {
            reset()
            let mixer = Mixer()
            let refreshStarted = DispatchSemaphore(value: 0)
            let allowLowering = DispatchSemaphore(value: 0)
            mixer.halQueue.async {
                refreshStarted.signal()
                guard allowLowering.wait(timeout: .now() + 2) == .success else { return }
                mixer.loweredOutputState = disconnect(percent: 0)
                if changedByUser { Mixer.volumes[2] = 0.3 }
            }
            suite.expect(refreshStarted.wait(timeout: .now() + 2) == .success,
                         "the fake HAL refresh is in flight")
            mixer.restoreLoweredOutputVolume()
            allowLowering.signal()
            mixer.finishOutputRestorationBeforeTermination()
            suite.expect(mixer.outputRestoration.wait(timeout: .now()) == .success,
                         "quitting waits for the restore to finish")
            // Join the fake HAL work before reading any fake device state.
            mixer.halQueue.sync {
                let expected: Float32 = changedByUser ? 0.3 : 0.6
                suite.expect(Mixer.volumes[2] == expected && Mixer.mutes[2] == changedByUser
                             && mixer.loweredOutputState.loweredOutput == nil,
                             changedByUser ? "a late stop restore preserves an intervening volume change"
                                           : "a late stop restore reverses both automatic writes without main publication")
            }
        }

        reset(speakerVolume: 0)
        state = disconnect(percent: 0)
        suite.expect(Mixer.mutes[2] == true && state.loweredOutput?.mutedByLowering == true,
                     "speakers already at zero are still remembered as muted by the disconnect")
        state = reconnect(state)
        suite.expect(Mixer.mutes[2] == false && state.loweredOutput == nil,
                     "speakers already at zero are unmuted again when the headphones come back")
    }
}
