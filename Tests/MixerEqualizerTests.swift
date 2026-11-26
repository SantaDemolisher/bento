// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreAudio
import Foundation

enum MixerEqualizerTests {
    static func run(_ suite: TestSuite) {
        for rate in [44_100.0, 48_000.0, 96_000.0] {
            let impulse: [Float] = [0.6, 0] + Array(repeating: 0, count: 126)
            for preset in MixerEqualizerPreset.allCases {
                let equalizer = MixerEqualizer(sampleRate: rate, channels: 2, initialPreset: preset)
                let response = process(impulse, through: equalizer, preset: preset)
                suite.expect(response.count == impulse.count && abs(response[0]) > 0.1,
                             "\(preset.title) at \(rate) Hz emits an impulse in the first frame")
                suite.expect(response.enumerated().allSatisfy { $0.offset.isMultiple(of: 2) || $0.element == 0 },
                             "\(preset.title) at \(rate) Hz keeps the silent channel silent")
                suite.expect(response.allSatisfy(\.isFinite), "\(preset.title) at \(rate) Hz has finite output")
                if preset == .off {
                    suite.expect(response == impulse, "off passes samples through unchanged")
                }
            }
        }

        let bass = toneGain(.bassBoost, frequency: 110)
        let mids = toneGain(.bassBoost, frequency: 1_000)
        suite.expect(bass > 1 && bass > mids * 1.5, "bass boost raises bass relative to mids")
        suite.expect(toneGain(.vocalClarity, frequency: 2_350) > toneGain(.vocalClarity, frequency: 110) * 1.8,
                     "vocal clarity favors the presence band")
        suite.expect(toneGain(.trebleLift, frequency: 7_000) > toneGain(.trebleLift, frequency: 450) * 1.5,
                     "treble lift favors the upper band")

        let eq = MixerEqualizer(sampleRate: 48_000, channels: 2, initialPreset: .off)
        let samples = Array(repeating: Float(0.25), count: 2400)
        let changed = process(samples, through: eq, preset: .bassBoost)
        suite.expect(abs(changed[0] - samples[0]) < 0.001, "preset switch starts continuously")
        let disabled = process(samples, through: eq, preset: .off)
        suite.expect(abs(disabled[0] - changed.last!) < 0.001, "disabling EQ starts from the previous signal")
        suite.expect(disabled.last == samples.last, "preset crossfade ends at exact passthrough")
        eq.reset()
        let reset = process(samples, through: eq, preset: .off)
        suite.expect(reset == samples, "format reset discards prior filter history")
    }

    private static func toneGain(_ preset: MixerEqualizerPreset, frequency: Double) -> Double {
        let rate = 48_000.0
        let eq = MixerEqualizer(sampleRate: rate, channels: 2, initialPreset: preset)
        let samples = (0..<4800).flatMap { frame -> [Float] in
            let value = Float(0.4 * sin(2 * Double.pi * frequency * Double(frame) / rate))
            return [value, value]
        }
        let reference = samples.suffix(4800).reduce(0) { $0 + Double($1 * $1) }
        let output = process(samples, through: eq, preset: preset).suffix(4800)
        return sqrt(output.reduce(0) { $0 + Double($1 * $1) } / reference)
    }

    private static func process(_ input: [Float], through equalizer: MixerEqualizer,
                                preset: MixerEqualizerPreset) -> [Float] {
        var output = input
        let buffers = AudioBufferList.allocate(maximumBuffers: 1)
        defer { free(buffers.unsafeMutablePointer) }
        output.withUnsafeMutableBufferPointer { samples in
            buffers[0] = AudioBuffer(mNumberChannels: 2,
                                     mDataByteSize: UInt32(samples.count * MemoryLayout<Float>.stride),
                                     mData: samples.baseAddress)
            equalizer.process(buffers, frames: samples.count / 2, preset: preset)
        }
        return output
    }
}
