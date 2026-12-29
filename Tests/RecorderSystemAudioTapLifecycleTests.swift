// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreAudio
import Foundation

/// Exercises the production stop and its teardown with only HAL destruction replaced.
/// Startup cancellation and finalization can both stop the same tap.
enum RecorderSystemAudioTapLifecycleTests {
    final class Watch {
        var stops = 0
        func stop() { stops += 1 }
    }

    class Fixture: @unchecked Sendable {
        let queue = DispatchQueue(label: "test.recorder.system-audio-lifecycle")
        let tapID = AudioObjectID(91)
        var stopped = false
        var aggregateID = AudioObjectID(92)
        var ioProc: AudioDeviceIOProcID?
        var hostDeviceUID: String? = "speakers"
        let pipelineStarted = RecorderAudioHostTime()
        var systemListeners: AudioListeners? = AudioListeners { _, _ in }
        var rateListeners: AudioListeners? = AudioListeners { _, _ in }
        var levelWatch: Watch? = Watch()

        private static let traceLock = NSLock()
        private static var destroyed: [AudioObjectID] = []

        static func reset() { traceLock.withLock { destroyed = [] } }
        static var trace: [AudioObjectID] { traceLock.withLock { destroyed } }

        static func destroy(aggregateID: AudioObjectID, ioProc: AudioDeviceIOProcID?, tapID: AudioObjectID) {
            traceLock.withLock { destroyed += [aggregateID, tapID].filter { $0 != 0 } }
        }
    }

    static func run(_ suite: TestSuite) {
        SoundServer.use { check(suite, on: $0) }
    }

    private static func check(_ suite: TestSuite, on server: SoundServer) {
        Fixture.reset()
        defer { Fixture.reset() }
        let tap = Tap()
        tap.systemListeners?.follow([AudioProperty(AudioProperty.server, kAudioHardwarePropertyDefaultOutputDevice),
                                     AudioProperty(AudioProperty.server, kAudioHardwarePropertyProcessObjectList)])
        tap.rateListeners?.follow([AudioProperty(92, kAudioDevicePropertyNominalSampleRate)])
        tap.pipelineStarted.value = 1
        let watch = tap.levelWatch!
        func stop(_ count: Int) -> Bool {
            let done = DispatchGroup()
            for _ in 0..<count {
                done.enter()
                Task.detached { await tap.stop(); done.leave() }
            }
            let completed = done.wait(timeout: .now() + 5) == .success
            suite.expect(completed, "every stop caller receives completion")
            SoundServer.settle()
            return completed
        }

        guard stop(1) else { return }
        suite.expect(tap.stopped && tap.systemListeners == nil && server.listened.isEmpty
                        && tap.levelWatch == nil && watch.stops == 1 && tap.pipelineStarted.value == 0
                        && server.removalAttempts.count == 3 && Fixture.trace == [92, 91],
                     "the first stop releases the listeners, the rate's too, the level watch, device and tap once")
        guard stop(1) else { return }
        suite.expect(Fixture.trace == [92, 91] && watch.stops == 1,
                     "finalization after cancelled startup never destroys a potentially reused tap ID")
        guard stop(8) else { return }
        suite.expect(Fixture.trace == [92, 91] && server.removalAttempts.count == 3 && watch.stops == 1,
                     "concurrent repeated stops complete without releasing the same resources again")
    }
}
