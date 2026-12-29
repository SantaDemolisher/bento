// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreAudio
import Foundation

/// The real watch and the real listeners, asking a made-up sound server.
enum MixerLevelCompensationContract {
    private static let process: AudioObjectID = 41
    private static let processList = AudioProperty(AudioProperty.server, kAudioHardwarePropertyProcessObjectList)

    private static func outputs(_ process: AudioObjectID) -> AudioProperty {
        AudioProperty(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)
    }

    static func run(_ suite: TestSuite) {
        listeners(suite)
        ownedProcesses(suite)
        followedProcesses(suite)
        arrivalWhileStarting(suite)
        level(suite)
    }

    private static func listeners(_ suite: TestSuite) {
        let first = AudioProperty(1, kAudioDevicePropertyMute), second = AudioProperty(2, kAudioDevicePropertyMute)
        let third = AudioProperty(3, kAudioDevicePropertyMute)
        SoundServer.use { server in
            var heard: [AudioObjectID] = []
            var listeners: AudioListeners? = AudioListeners { object, selectors in
                heard.append(object)
                suite.expect(selectors == [kAudioDevicePropertyMute], "a change says what changed")
            }
            suite.expect(listeners?.follow([first, second]) == true && listeners?.follow([second, third]) == true
                && Set(server.listened) == [second, third] && server.removalAttempts == [first],
                "following others touches only the ones that arrived or left")
            server.announce(first)
            server.announce(third)
            suite.expect(heard == [3], "only what is followed is heard")

            // The server refuses one property and will not give back another.
            server.refusesListening = { $0 == first }
            server.removalStatus = { $0 == third ? kAudioHardwareUnspecifiedError : kAudioHardwareBadObjectError }
            suite.expect(listeners?.follow([first]) == false && listeners?.properties == [third],
                "a refused listener is not there, one that would not go still is, and a vanished object took its own")
            listeners?.serverRestarted()
            suite.expect(listeners?.properties.isEmpty == true && server.removalAttempts.count == 3,
                "a restarted server forgot them all, so nothing is asked of it")

            server.refusesListening = { _ in false }
            listeners?.follow([first])
            listeners = nil
            SoundServer.settle()
            server.announce(third)
            suite.expect(heard == [3] && server.listened == [third] && server.removalAttempts.last == first,
                "dropped listeners are taken out, and a call that still comes finds nobody")
        }
    }

    /// The process numbers are past the highest macOS gives out.
    private static func ownedProcesses(_ suite: TestSuite) {
        SoundServer.use { server in
            server.values[processList] = [process, 42, 43, 44, 45] as [AudioObjectID]
            for (object, pid) in [(process, 200_001), (42, 200_002), (43, 200_001), (44, -1)] as [(AudioObjectID, pid_t)] {
                server.values[AudioProperty(object, kAudioProcessPropertyPID)] = pid
            }
            suite.expect(AudioProperty.processes(of: 200_001) == [process, 43] && AudioProperty.processes(of: 200_002) == [42]
                && AudioProperty.processes(of: 200_003).isEmpty && AudioProperty.processes(of: -1).isEmpty,
                "an app's sound comes from its own processes, and one without an owner belongs to nobody")
        }
    }

    private static func followedProcesses(_ suite: TestSuite) {
        let refused = kAudioHardwareUnspecifiedError, vanished = kAudioHardwareBadObjectError
        for (initial, final, name) in [(noErr, noErr, "successful removal"), (vanished, vanished, "vanished process"),
                                       (refused, noErr, "removal that succeeds during stop"),
                                       (refused, refused, "removal still refused during stop")] {
            SoundServer.use { server in
                var status = initial
                server.removalStatus = { $0 == outputs(process) ? status : noErr }
                server.values[processList] = [process, 99]
                var watch: LevelCompensationWatch? = .started(everyProcessExcept: [99]) { _ in }
                watch?.queue.sync {}
                weak let weakWatch = watch
                suite.expect(Set(server.listened) == [processList, outputs(process)], "\(name) starts by following every other process")

                server.values[processList] = nil
                server.announce(processList)
                watch?.queue.sync {}
                suite.expect(server.listened.contains(outputs(process)) == (initial == refused),
                             "\(name) lets go of a process that left")

                status = final
                watch?.stop()
                watch?.queue.sync {}
                SoundServer.settle()
                suite.expect(server.removalAttempts.filter { $0 == outputs(process) }.count == (initial == refused ? 2 : 1),
                             "\(name) retries a refused removal during stop")
                server.values[processList] = [process]
                server.announce(processList)
                watch?.queue.sync {}
                suite.expect(server.listened == (final == refused ? [outputs(process)] : []), "\(name) adds nothing once stopped")
                watch = nil
                suite.expect(weakWatch == nil, "\(name) leaves no watch behind")
                server.announce(outputs(process))
            }
        }
    }

    private static func arrivalWhileStarting(_ suite: TestSuite) {
        SoundServer.use { server in
            server.onListen = { property in
                guard property == processList else { return }
                server.values[processList] = [process]
                server.announce(processList)
                usleep(20_000)
            }
            let watch = LevelCompensationWatch.started(everyProcessExcept: []) { _ in }
            watch.queue.sync {}
            suite.expect(Set(server.listened) == [processList, outputs(process)],
                         "a process that arrives while the watch is still starting is followed")
        }
    }

    /// The gain given back for the outputs a process plays to, as they change.
    private static func level(_ suite: TestSuite) {
        SoundServer.use { server in
            func add(_ device: AudioObjectID, uid: String, channels: [Int], left: UInt32? = nil) {
                server.values[AudioProperty(device, kAudioDevicePropertyDeviceUID)] = uid
                server.values[AudioProperty(device, kAudioDevicePropertyStreamConfiguration,
                                            kAudioDevicePropertyScopeOutput)] = SoundServer.Channels(counts: channels)
                if let left {
                    server.values[AudioProperty(device, kAudioDevicePropertyPreferredChannelsForStereo,
                                                kAudioObjectPropertyScopeOutput)] = [left, left + 1]
                }
            }
            add(7, uid: "speakers", channels: [2])
            add(8, uid: "tv", channels: [8])
            add(9, uid: "interface", channels: [2, 4], left: 3)
            server.values[outputs(process)] = [AudioObjectID(8)]
            var stored: [Float] = []
            let watch = LevelCompensationWatch.started(objects: [process]) { stored.append($0) }
            func settle() -> Float? {
                watch.queue.sync {}
                watch.queue.sync {}
                return stored.last
            }
            func expected(_ channels: [Int?]) -> Float { Float(MixerRoutingSupport.tapLevelCompensation(streamChannels: channels)) }
            watch.waitForFirstRead()
            suite.expect(settle() == expected([8]) && expected([8]) > 1, "a wide output's level is read before the engine starts")
            server.values[outputs(process)] = [AudioObjectID(9)]
            server.announce(outputs(process))
            suite.expect(settle() == expected([4]), "the stream with the output's stereo pair decides")
            server.values[outputs(process)] = [AudioObjectID(7), 8]
            server.announce(outputs(process))
            suite.expect(settle() == expected([2]), "the narrowest of several outputs decides")

            // A paused app has no output of its own. The default counts for
            // it when that is one of the outputs it played to, named by UID.
            server.values[AudioProperty(AudioProperty.server, kAudioHardwarePropertyDefaultOutputDevice)] = AudioObjectID(50)
            add(50, uid: "aggregate", channels: [10])
            server.values[AudioProperty(50, kAudioAggregateDevicePropertyFullSubDeviceList)] = ["speakers", "tv", "gone"]
            server.values[outputs(process)] = [AudioObjectID]()
            let before = stored.count
            server.announce(outputs(process))
            _ = settle()
            suite.expect(stored.count == before, "an app that pauses on the same outputs keeps its level")
            server.values[AudioProperty(50, kAudioAggregateDevicePropertyFullSubDeviceList)] = ["interface"]
            server.announce(outputs(process))
            suite.expect(settle() == 1 && stored.count == before + 1, "and starts at its own level when the default moved elsewhere")
            watch.stop()
        }
    }
}
