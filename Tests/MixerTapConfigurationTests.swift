// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreAudio
import CoreAudioTapCompat
import Foundation

/// The real watch over what one IO callback was built for, asking a made-up
/// sound server.
enum MixerTapConfigurationTests {
    final class Counter { var value = 0 }

    final class Recovery {
        final class Engine {
            let requiresRebuild: Bool
            var stops = 0
            init(requiresRebuild: Bool) { self.requiresRebuild = requiresRebuild }
            func stop() { stops += 1 }
        }

        struct App {
            let id: String
            let audioObjects: [AudioObjectID]
            let effectiveOutputDeviceUID: String?
            let needsEngine: Bool
        }

        var configurationRepairs: [String: CFAbsoluteTime] = [:]
        var engines: [String: Engine] = [:]
        var engineRenderProgress: [String: MixerRoutingSupport.EngineRenderObservation] = [:]
        var apps: [App] = []
        var routingApps: [App] { apps }
        var engineRecovery = MixerEngineRecovery()
        var scheduledDelays: [Double] = []

        func engineOutputDeviceUID(for app: App) -> String? { app.needsEngine ? app.effectiveOutputDeviceUID : nil }
        func scheduleEngineReconcile(after delay: Double) { scheduledDelays.append(delay) }
    }

    static let tap: AudioObjectID = 10
    static let aggregate: AudioObjectID = 20
    static let outputStream: AudioObjectID = 21
    static let device: AudioObjectID = 30
    static let stream: AudioObjectID = 31
    static let process: AudioObjectID = 40

    private static let tapFormat = AudioProperty(tap, kAudioTapPropertyFormat)
    private static let rate = AudioProperty(aggregate, kAudioDevicePropertyNominalSampleRate)
    private static let layout = AudioProperty(aggregate, kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
    private static let streams = AudioProperty(aggregate, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
    private static let outputFormat = AudioProperty(outputStream, kAudioStreamPropertyVirtualFormat)
    private static let sourceFormat = AudioProperty(stream, kAudioStreamPropertyVirtualFormat)
    private static let outputs = AudioProperty(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)

    /// A server on which an engine for an 8-channel app was just built.
    private static func serve(_ body: (SoundServer) -> Void) {
        SoundServer.use { server in
            server.values = [tapFormat: asbd(), outputFormat: asbd(), sourceFormat: asbd(), rate: Double(48_000),
                             layout: SoundServer.Channels(counts: [8]), streams: [outputStream], outputs: [device]]
            body(server)
        }
    }

    private static func asbd(channels: UInt32 = 8, rate: Double = 48_000) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                   mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
                                        | kAudioFormatFlagsNativeEndian,
                                   mBytesPerPacket: channels * 4, mFramesPerPacket: 1,
                                   mBytesPerFrame: channels * 4, mChannelsPerFrame: channels,
                                   mBitsPerChannel: 32, mReserved: 0)
    }

    static func run(_ suite: TestSuite) {
        guard #available(macOS 14.4, *) else { return }
        checkAll(suite)
    }
}

@available(macOS 14.4, *)
extension MixerTapConfigurationTests {
    /// One validation can ask for another.
    private static func settle(_ watch: MixerTapConfiguration?) { for _ in 0..<3 { watch?.queue.sync {} } }

    private static func tapDescriptions(_ suite: TestSuite) {
        let objects: [NSNumber] = [41, 42]
        let mix = BentoPrivateTapDescription(.stereoMixdown, objects, nil, "Levels", .unmuted)
        // Read the ObjC properties. The Swift processes and stream accessors
        // come from the same optional overlay as the convenience initializers.
        suite.expect(mix?.isMixdown == true && mix?.isMono == false && mix?.isExclusive == false
                        && (mix?.value(forKey: "processes") as? [NSNumber]) == objects
                        && mix?.isPrivate == true && mix?.name == "Levels" && mix?.muteBehavior == .unmuted,
                     "a private stereo tap includes only the requested processes and leaves them audible")
        let global = BentoPrivateTapDescription(.stereoGlobalExcluding, objects, nil, "Recorder", .unmuted)
        suite.expect(global?.isMixdown == true && global?.isExclusive == true
                        && (global?.value(forKey: "processes") as? [NSNumber]) == objects,
                     "whole-system recording excludes the supplied processes")
        let device = BentoPrivateTapDescription(.deviceStream, objects, "test-output", nil, .mutedWhenTapped)
        suite.expect(device?.deviceUID == "test-output" && (device?.value(forKey: "stream") as? NSNumber)?.intValue == 0
                        && (device?.value(forKey: "processes") as? [NSNumber]) == objects
                        && device?.isPrivate == true && device?.muteBehavior == .mutedWhenTapped,
                     "the mixer targets stream zero of its output and mutes only while tapped")
        suite.expect(BentoPrivateTapDescription(.deviceStream, objects, nil, nil, .mutedWhenTapped) == nil,
                     "a missing output UID cannot become a device tap")
    }

    private static func checkAll(_ suite: TestSuite) {
        tapDescriptions(suite)
        formats(suite)
        selection(suite)
        recovery(suite)
        // The lifecycle fixtures need one supported production format.
        guard let format = MixerTapFormat(asbd()) else {
            suite.expect(false, "the watch fixture has a supported Float32 stream")
            return
        }
        notifications(suite, format: format)
        changes(suite, format: format)
        fallbackOutputFormat(suite, format: format)
        pollDuringValidation(suite, format: format)
        notificationDuringRead(suite, format: format)
        for status in [noErr, kAudioHardwareBadObjectError, kAudioHardwareUnspecifiedError] {
            removal(suite, format: format, status: status)
        }
        failedRegistration(suite, format: format)
        sharedStreamRegistration(suite, format: format)
    }

    private static func formats(_ suite: TestSuite) {
        for channels: UInt32 in [2, 8, 32] {
            for rate: Double in [44_100, 48_000, 96_000] {
                let format = MixerTapFormat(asbd(channels: channels, rate: rate))
                suite.expect(format?.channels == Int(channels) && format?.sampleRate == rate,
                             "packed Float32 validates every sample and channel at \(rate) Hz / \(channels) channels")
                var planar = asbd(channels: channels, rate: rate)
                planar.mFormatFlags |= kAudioFormatFlagIsNonInterleaved
                planar.mBytesPerFrame = 4
                planar.mBytesPerPacket = 4
                let outputFormat = MixerTapFormat(planar, allowNonInterleaved: true)
                suite.expect(outputFormat?.channels == Int(channels) && outputFormat?.sampleRate == rate
                                && MixerTapFormat(planar) == nil,
                             "planar Float32 is permitted for output validation only at \(rate) Hz / \(channels) channels")
                planar.mBytesPerFrame = channels * 4
                planar.mBytesPerPacket = channels * 4
                suite.expect(MixerTapFormat(planar, allowNonInterleaved: true) == nil,
                             "a planar format cannot claim interleaved frame sizes")
            }
        }
        let invalid: [(String, (inout AudioStreamBasicDescription) -> Void)] = [
            ("Int16", { $0.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
                $0.mBitsPerChannel = 16; $0.mBytesPerFrame = 16; $0.mBytesPerPacket = 16 }),
            ("Int24", { $0.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
                $0.mBitsPerChannel = 24; $0.mBytesPerFrame = 24; $0.mBytesPerPacket = 24 }),
            ("Float64", { $0.mBitsPerChannel = 64; $0.mBytesPerFrame = 64; $0.mBytesPerPacket = 64 }),
            ("planar Float32", { $0.mFormatFlags |= kAudioFormatFlagIsNonInterleaved
                $0.mBytesPerFrame = 4; $0.mBytesPerPacket = 4 }),
            ("opposite endian", { $0.mFormatFlags ^= kAudioFormatFlagIsBigEndian }),
            ("unpacked", { $0.mFormatFlags &= ~kAudioFormatFlagIsPacked }),
            ("compressed", { $0.mFormatID = kAudioFormatMPEG4AAC }),
            ("no channels", { $0.mChannelsPerFrame = 0 }),
            ("short frame", { $0.mBytesPerFrame = 28 }),
            ("short packet", { $0.mBytesPerPacket = 28 }),
            ("multiple frames per packet", { $0.mFramesPerPacket = 2 }),
            ("zero rate", { $0.mSampleRate = 0 }),
            ("negative rate", { $0.mSampleRate = -48_000 }),
            ("infinite rate", { $0.mSampleRate = .infinity }),
            ("NaN rate", { $0.mSampleRate = .nan }),
        ]
        for (name, mutate) in invalid {
            var candidate = asbd()
            mutate(&candidate)
            suite.expect(MixerTapFormat(candidate) == nil,
                         "\(name) cannot be interpreted by the interleaved Float32 renderer")
        }
    }

    private static func selection(_ suite: TestSuite) {
        let wide = MixerTapFormat(asbd())
        let cases: [(String, [[AudioObjectID]], AudioObjectID, Int, UInt32, MixerTapFormat?, Bool)] = [
            ("one wide native stream", [[device]], device, 1, 1, wide, true),
            ("32-channel native stream", [[device]], device, 1, 1, MixerTapFormat(asbd(channels: 32)), true),
            ("helpers on the same output", [[device], [device], []], device, 1, 1, wide, true),
            ("ordinary stereo", [[device]], device, 1, 1, MixerTapFormat(asbd(channels: 2)), false),
            ("multiple streams", [[device]], device, 2, 1, wide, false),
            ("missing streams", [[device]], device, 0, 1, wide, false),
            ("shifted channel range", [[device]], device, 1, 3, wide, false),
            ("unknown format", [[device]], device, 1, 1, nil, false),
            ("app routed to another output", [[device]], device + 1, 1, 1, wide, false),
            ("process spans outputs", [[device, device + 1]], device, 1, 1, wide, false),
            ("helpers span outputs", [[device], [device + 1]], device, 1, 1, wide, false),
            ("silent process", [[]], device, 1, 1, wide, false),
            ("missing process", [], device, 1, 1, wide, false),
            ("unknown output", [[0]], 0, 1, 1, wide, false),
        ]
        for (name, devices, output, count, start, format, expected) in cases {
            suite.expect(MixerTapFormat.usesDeviceStream(processDevices: devices, outputDevice: output,
                                                        streamCount: count, startingChannel: start,
                                                        format: format) == expected,
                         "\(name) selects a direct stream only when every captured channel keeps its destination")
        }
    }

    private static func makeWatch(format: MixerTapFormat, direct: Bool = true, source: AudioObjectID = stream,
                                  output: MixerTapFormat? = nil, counter: Counter) -> MixerTapConfiguration {
        MixerTapConfiguration(tap: tap, aggregate: aggregate, objects: [process],
                              source: direct ? .init(device: device, stream: source, format: format) : nil,
                              format: format, sampleRate: 48_000, outputChannels: [8],
                              outputFormats: [outputStream: output ?? format]) { counter.value += 1 }
    }

    private static func finish(_ watch: MixerTapConfiguration, _ server: SoundServer, _ suite: TestSuite) {
        watch.stop()
        settle(watch)
        SoundServer.settle()
        suite.expect(server.listened.isEmpty, "a stopped watch leaves no listener behind")
    }

    private static func notifications(_ suite: TestSuite, format: MixerTapFormat) {
        serve { server in
            let counter = Counter()
            let watch = makeWatch(format: format, counter: counter)
            watch.queue.suspend()
            suite.expect(watch.start() && !watch.canRender && server.readCount() == 0,
                         "registration suspends audio before the first asynchronous validation")
            watch.queue.resume()
            settle(watch)
            suite.expect(watch.canRender && !watch.requiresRebuild && counter.value == 0,
                         "an unchanged initial configuration enables the callback")
            for property in [tapFormat, rate, layout, streams, outputFormat, sourceFormat, outputs] {
                let reads = server.readCount(tapFormat)
                watch.queue.suspend()
                server.announce(property)
                server.announce(property)
                suite.expect(!watch.canRender && server.readCount(tapFormat) == reads,
                             "notification \(property.selector) suspends immediately and reads nothing on its callback")
                watch.queue.resume()
                settle(watch)
                suite.expect(watch.canRender && !watch.requiresRebuild && counter.value == 0
                    && server.readCount(tapFormat) == reads + 1,
                    "unchanged notifications \(property.selector) share one validation and resume only after it")
            }
            server.values[outputs] = [AudioObjectID]()
            server.announce(outputs)
            settle(watch)
            suite.expect(watch.canRender && counter.value == 0, "silence alone does not invalidate a stream's source device")
            finish(watch, server, suite)
        }
    }

    private static func changes(_ suite: TestSuite, format: MixerTapFormat) {
        let cases: [(String, AudioProperty, Any?)] = [
            ("tap sample rate", tapFormat, asbd(rate: 96_000)),
            ("tap channel count", tapFormat, asbd(channels: 32)),
            ("unreadable tap", tapFormat, nil),
            ("output sample rate", rate, Double(44_100)),
            ("output stream shape", layout, SoundServer.Channels(counts: [2, 6])),
            ("output stream identity", streams, [outputStream + 1]),
            ("output stream format", outputFormat, asbd(rate: 96_000)),
            ("unreadable output stream", outputFormat, nil),
            ("source format", sourceFormat, asbd(rate: 44_100)),
            ("source device", outputs, [device + 1]),
            ("additional source device", outputs, [device, device + 1]),
        ]
        for (name, property, value) in cases {
            serve { server in
                let counter = Counter()
                let watch = makeWatch(format: format, counter: counter)
                watch.start()
                settle(watch)
                server.values[property] = value
                server.announce(tapFormat)
                settle(watch)
                suite.expect(!watch.canRender && watch.requiresRebuild && counter.value == 1,
                             "a changed \(name) leaves the old callback silent and requests one replacement")
                server.announce(tapFormat)
                watch.refresh(immediately: true)
                settle(watch)
                suite.expect(!watch.canRender && counter.value == 1,
                             "an invalid \(name) cannot resume or request duplicate replacements")
                finish(watch, server, suite)
            }
        }
    }

    private static func pollDuringValidation(_ suite: TestSuite, format: MixerTapFormat) {
        serve { server in
            let counter = Counter()
            let watch = makeWatch(format: format, counter: counter)
            let renderer = MixerRenderContinuityTests.Renderer(tapChannels: format.channels)
            renderer.box.value = MixerRoutingSupport.gain(forVolume: 0)
            let samples = Array(repeating: Float(0.25), count: 512 * format.channels)

            func checkMutedCapture(_ validate: () -> Void) {
                var polled = false
                server.onRead = { _ in
                    if !polled { watch.refresh(immediately: false) }
                    polled = true
                }
                validate()
                settle(watch)
                server.onRead = nil
                suite.expect(polled && watch.canRender && !watch.requiresRebuild && counter.value == 0,
                             "a routine poll that arrives during a validation does not keep a valid format suspended")
                let cycles = renderer.cycles.value
                renderer.configuration.canRender = watch.canRender
                let output = renderer.render(samples, frames: 512, layout: [UInt32(format.channels)])
                suite.expect(output.allSatisfy { $0 == 0 } && renderer.cycles.value == cycles + 1,
                             "a playing app at zero gain stays silent and its tap still makes render progress")
            }

            checkMutedCapture { watch.start() }
            checkMutedCapture { server.announce(tapFormat) }
            finish(watch, server, suite)
        }
    }

    private static func notificationDuringRead(_ suite: TestSuite, format: MixerTapFormat) {
        serve { server in
            let counter = Counter()
            let watch = makeWatch(format: format, counter: counter)
            watch.start()
            settle(watch)
            var readings = 0, suspendedBetween = false
            server.onRead = { property in
                guard property == tapFormat else { return }
                readings += 1
                if readings == 1 {
                    // The read already captured the old value. The notification owns
                    // a newer pass, so this result must not re-enable the callback.
                    server.values[tapFormat] = asbd(rate: 96_000)
                    watch.refresh(immediately: false)
                    server.announce(tapFormat)
                } else {
                    suspendedBetween = !watch.canRender && !watch.requiresRebuild && counter.value == 0
                }
            }
            server.announce(tapFormat)
            settle(watch)
            suite.expect(suspendedBetween, "a notification during a read keeps its older snapshot suspended")
            suite.expect(readings == 2 && !watch.canRender && watch.requiresRebuild && counter.value == 1,
                         "the subsequent read invalidates the new sample rate exactly once")
            finish(watch, server, suite)
        }
    }

    private static func fallbackOutputFormat(_ suite: TestSuite, format: MixerTapFormat) {
        serve { server in
            var planar = asbd()
            planar.mFormatFlags |= kAudioFormatFlagIsNonInterleaved
            planar.mBytesPerFrame = 4
            planar.mBytesPerPacket = 4
            guard let planarFormat = MixerTapFormat(planar, allowNonInterleaved: true) else {
                suite.expect(false, "a planar output fixture has a supported Float32 format")
                return
            }
            server.values[outputFormat] = planar
            let counter = Counter()
            let watch = makeWatch(format: format, direct: false, output: planarFormat, counter: counter)
            watch.start()
            settle(watch)
            suite.expect(watch.canRender && !watch.requiresRebuild,
                         "the mixdown fallback also validates planar Float32 output streams")
            var integer = asbd()
            integer.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
            integer.mBitsPerChannel = 16
            integer.mBytesPerFrame = 16
            integer.mBytesPerPacket = 16
            server.values[outputFormat] = integer
            server.announce(outputFormat)
            suite.expect(!watch.canRender, "a fallback output format notification suspends before any sample interpretation")
            settle(watch)
            suite.expect(!watch.canRender && watch.requiresRebuild && counter.value == 1,
                         "an integer output format invalidates the mixdown fallback even without a direct source")
            finish(watch, server, suite)
        }
    }

    private static func removal(_ suite: TestSuite, format: MixerTapFormat, status: OSStatus) {
        serve { server in
            let counter = Counter()
            var watch: MixerTapConfiguration? = makeWatch(format: format, counter: counter)
            weak let weakWatch = watch
            watch?.start()
            settle(watch)
            let installed = server.listened
            let reads = server.readCount()
            server.removalStatus = { _ in status }
            watch?.queue.suspend()
            server.announce(tapFormat)
            watch?.stop()
            watch?.stop()
            watch?.queue.resume()
            settle(watch)
            SoundServer.settle()
            suite.expect(watch?.canRender == false && server.readCount() == reads && counter.value == 0,
                         "stop prevents a pending read from resuming or replacing the configuration")
            suite.expect(Set(server.removalAttempts) == Set(installed) && server.removalAttempts.count == installed.count,
                         "repeated stop removes each registration only once")
            watch = nil
            suite.expect(weakWatch == nil, "a listener the server will not give back does not keep the watch")
            server.announce(tapFormat)
            suite.expect(server.readCount() == reads && counter.value == 0, "a callback after refused removal finds nobody")
        }
    }

    private static func failedRegistration(_ suite: TestSuite, format: MixerTapFormat) {
        for partial in [false, true] {
            serve { server in
                server.refusesListening = { !partial || $0 == streams }
                let counter = Counter()
                var watch: MixerTapConfiguration? = makeWatch(format: format, direct: false, counter: counter)
                weak let weakWatch = watch
                suite.expect(watch?.start() == false && watch?.canRender == false && server.readCount() == 0,
                             "\(partial ? "partial" : "total") registration failure refuses to render without every format listener")
                server.announce(tapFormat)
                watch?.refresh(immediately: true)
                settle(watch)
                watch?.stop()
                SoundServer.settle()
                suite.expect(server.readCount() == 0 && counter.value == 0, "a refused configuration remains inert")
                suite.expect(server.listened.isEmpty && server.removalAttempts.count == (partial ? 4 : 0),
                             "failed startup removes every listener it managed to install exactly once")
                watch = nil
                suite.expect(weakWatch == nil, "failed registration leaves no watch behind")
            }
        }
    }

    private static func sharedStreamRegistration(_ suite: TestSuite, format: MixerTapFormat) {
        serve { server in
            let watch = makeWatch(format: format, source: outputStream, counter: Counter())
            suite.expect(watch.start(), "an engine whose capture and output share a stream starts")
            settle(watch)
            suite.expect(watch.canRender && server.listened.filter { $0 == outputFormat }.count == 1,
                         "a shared capture/output stream has one format listener and remains valid")
            finish(watch, server, suite)
        }
    }

    private static func recovery(_ suite: TestSuite) {
        let id = "app"
        let original = MixerEngineRecovery.Configuration(objects: [process], outputDeviceUID: "original-output")
        let recovery = Recovery()
        recovery.apps = [Recovery.App(id: id, audioObjects: original.objects,
                                      effectiveOutputDeviceUID: original.outputDeviceUID, needsEngine: true)]
        let invalid = Recovery.Engine(requiresRebuild: true)
        recovery.engines[id] = invalid
        recovery.engineRenderProgress[id] = MixerRoutingSupport.EngineRenderObservation(cycles: 12, at: 1)
        suite.expect(recovery.retryInvalidatedEngine(for: id),
                     "a failed replacement of an invalid format is handled as configuration recovery")
        suite.expect(invalid.stops == 1 && recovery.engines[id] == nil && recovery.engineRenderProgress[id] == nil,
                     "failed format repair stops and removes the silent engine to restore the original audio")
        suite.expect(recovery.configurationRepairs[id] != nil && recovery.scheduledDelays == [0.5]
                        && recovery.engineRecovery.allowsBuild(id, configuration: original),
                     "the first format repair failure permits one delayed retry")

        suite.expect(recovery.retryInvalidatedEngine(for: id),
                     "a second repair failure is recognized after the old engine was already removed")
        suite.expect(recovery.configurationRepairs[id] == nil && recovery.scheduledDelays == [0.5]
                        && !recovery.engineRecovery.allowsBuild(id, configuration: original),
                     "the second failure counts against the same configuration and cannot schedule an endless retry")
        suite.expect(!recovery.retryInvalidatedEngine(for: id) && recovery.scheduledDelays == [0.5],
                     "a completed repair failure sequence adds no further scheduled work")

        let changed = MixerEngineRecovery.Configuration(objects: [process + 1], outputDeviceUID: "new-output")
        suite.expect(recovery.engineRecovery.allowsBuild(id, configuration: changed),
                     "a new process/output configuration is allowed after the old configuration failed twice")
        recovery.apps = [Recovery.App(id: id, audioObjects: changed.objects,
                                      effectiveOutputDeviceUID: changed.outputDeviceUID, needsEngine: true)]
        recovery.engines[id] = Recovery.Engine(requiresRebuild: true)
        suite.expect(recovery.retryInvalidatedEngine(for: id)
                        && recovery.configurationRepairs[id] != nil
                        && recovery.scheduledDelays == [0.5, 0.5]
                        && recovery.engineRecovery.allowsBuild(id, configuration: changed),
                     "the new configuration receives its own bounded repair attempt")

        let cancellations: [(String, [Recovery.App])] = [
            ("row disappeared", []),
            ("adjustment cancelled", [Recovery.App(id: id, audioObjects: [process],
                                                   effectiveOutputDeviceUID: "original-output", needsEngine: false)]),
            ("output unavailable", [Recovery.App(id: id, audioObjects: [process],
                                                 effectiveOutputDeviceUID: nil, needsEngine: true)]),
        ]
        for (name, apps) in cancellations {
            let cancelled = Recovery()
            cancelled.apps = apps
            cancelled.configurationRepairs[id] = 20
            cancelled.engineRenderProgress[id] = MixerRoutingSupport.EngineRenderObservation(cycles: 2, at: 1)
            suite.expect(cancelled.retryInvalidatedEngine(for: id)
                            && cancelled.configurationRepairs[id] == nil
                            && cancelled.engineRenderProgress[id] == nil
                            && cancelled.scheduledDelays.isEmpty,
                         "\(name) clears a pending repair without creating another engine")
        }

        let ordinary = Recovery()
        let valid = Recovery.Engine(requiresRebuild: false)
        ordinary.engines[id] = valid
        let observation = MixerRoutingSupport.EngineRenderObservation(cycles: 21, at: 2)
        ordinary.engineRenderProgress[id] = observation
        suite.expect(!ordinary.retryInvalidatedEngine(for: id) && ordinary.engines[id] === valid
                        && valid.stops == 0 && ordinary.engineRenderProgress[id] == observation
                        && ordinary.configurationRepairs.isEmpty && ordinary.scheduledDelays.isEmpty,
                     "an ordinary failed build leaves a valid running engine to the existing failure handler")

        let settling = Recovery()
        settling.configurationRepairs[id] = 20
        suite.expect(settling.configurationRepairDelay(for: id, now: 19.75) == 0.25,
                     "an unrelated event before the repair deadline waits out the remaining settling time")
        suite.expect(settling.configurationRepairDelay(for: id, now: 20) == nil
                        && settling.configurationRepairDelay(for: id, now: 21) == nil,
                     "a retry is allowed at or after its settling deadline")
        suite.expect(settling.configurationRepairDelay(for: "other-app", now: 19.75) == nil,
                     "one app's settling interval never delays another app")
        suite.expect(settling.configurationRepairs[id] == 20,
                     "checking the deadline keeps repair identity until the subsequent build succeeds or fails")
    }
}
