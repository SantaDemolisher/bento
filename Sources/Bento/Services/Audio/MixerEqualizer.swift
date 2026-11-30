// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreAudio
import Foundation

enum MixerEqualizerPreset: Int, CaseIterable, Identifiable {
    case off, bassBoost, vocalClarity, trebleLift, lateNight

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .bassBoost: return "Bass Boost"
        case .vocalClarity: return "Vocal Clarity"
        case .trebleLift: return "Treble Lift"
        case .lateNight: return "Late Night"
        }
    }

    // Three broad bands. A small preamp adjustment reserves headroom before
    // the mixer's existing output limiter.
    fileprivate var gains: (bass: Double, presence: Double, treble: Double, preamp: Double) {
        switch self {
        case .off: return (0, 0, 0, 0)
        case .bassBoost: return (5, 0, 0, -4)
        case .vocalClarity: return (-3, 4, 1, -3)
        case .trebleLift: return (0, 0, 5, -4)
        case .lateNight: return (-6, 2, -2, -1)
        }
    }
}

/// Processes the samples already in a tap's output buffer. Each channel has
/// independent state, and changing preset crossfades two filter histories over
/// 12 ms using the same input frame. The filter adds no queued audio frames.
final class MixerEqualizer {
    private struct Coefficients {
        let b0: Float
        let b1: Float
        let b2: Float
        let a1: Float
        let a2: Float

        init(frequency: Double, gain: Double, sampleRate: Double) {
            let omega = 2 * Double.pi * min(frequency, sampleRate * 0.44) / sampleRate
            let cosine = cos(omega)
            let alpha = sin(omega) / (2 * 0.7)
            let amplitude = pow(10, gain / 40)
            let a0 = 1 + alpha / amplitude
            b0 = Float((1 + alpha * amplitude) / a0)
            b1 = Float(-2 * cosine / a0)
            b2 = Float((1 - alpha * amplitude) / a0)
            a1 = b1
            a2 = Float((1 - alpha / amplitude) / a0)
        }

        @inline(__always)
        func filter(_ input: Float, state: inout SIMD2<Float>) -> Float {
            let output = b0 * input + state.x
            state.x = b1 * input - a1 * output + state.y
            state.y = b2 * input - a2 * output
            return output
        }
    }

    private struct Curve {
        let bass: Coefficients
        let presence: Coefficients
        let treble: Coefficients
        let preamp: Float

        init(_ preset: MixerEqualizerPreset, sampleRate: Double) {
            let gains = preset.gains
            bass = Coefficients(frequency: 110, gain: gains.bass, sampleRate: sampleRate)
            presence = Coefficients(frequency: 2_350, gain: gains.presence, sampleRate: sampleRate)
            treble = Coefficients(frequency: 7_000, gain: gains.treble, sampleRate: sampleRate)
            preamp = Float(pow(10, gains.preamp / 20))
        }

        @inline(__always)
        func filter(_ sample: Float, state: inout FilterState) -> Float {
            let low = bass.filter(sample * preamp, state: &state.bass)
            let mid = presence.filter(low, state: &state.presence)
            return treble.filter(mid, state: &state.treble)
        }
    }

    private struct FilterState {
        var bass = SIMD2<Float>.zero
        var presence = SIMD2<Float>.zero
        var treble = SIMD2<Float>.zero
    }

    private let curves: [Curve]
    private let transitionFrames: Int
    private let capacity: Int
    private var current: MixerEqualizerPreset
    private var previous: MixerEqualizerPreset?
    private var transitioned = 0
    private var nextStates: UnsafeMutablePointer<FilterState>
    private var previousStates: UnsafeMutablePointer<FilterState>

    init(sampleRate: Double, channels: Int, initialPreset: MixerEqualizerPreset) {
        capacity = channels
        current = initialPreset
        curves = MixerEqualizerPreset.allCases.map { Curve($0, sampleRate: sampleRate) }
        transitionFrames = max(1, Int(sampleRate * 0.012))
        nextStates = .allocate(capacity: channels)
        nextStates.initialize(repeating: FilterState(), count: channels)
        previousStates = .allocate(capacity: channels)
        previousStates.initialize(repeating: FilterState(), count: channels)
    }

    deinit {
        nextStates.deinitialize(count: capacity)
        previousStates.deinitialize(count: capacity)
        nextStates.deallocate()
        previousStates.deallocate()
    }

    func reset() {
        previous = nil
        transitioned = 0
        nextStates.update(repeating: FilterState(), count: capacity)
    }

    func process(stereo samples: UnsafeMutablePointer<Float>, frames: Int, preset: MixerEqualizerPreset) {
        var buffers = AudioBufferList(mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(frames * 2 * MemoryLayout<Float>.stride),
                                  mData: samples))
        withUnsafeMutablePointer(to: &buffers) {
            process(UnsafeMutableAudioBufferListPointer($0), frames: frames, preset: preset)
        }
    }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, preset: MixerEqualizerPreset) {
        guard frames > 0 else { return }
        if previous == nil, current != preset {
            previous = current
            current = preset
            transitioned = 0
            let reusable = previousStates
            previousStates = nextStates
            nextStates = reusable
            nextStates.update(repeating: FilterState(), count: capacity)
        }
        guard current != .off || previous != nil else { return }
        let nextCurve = curves[current.rawValue]
        let oldCurve = previous.flatMap { $0 == .off ? nil : curves[$0.rawValue] }
        let isTransitioning = previous != nil
        let initialFrame = transitioned
        var firstChannel = 0
        for buffer in buffers {
            let channels = Int(buffer.mNumberChannels)
            defer { firstChannel += channels }
            guard firstChannel + channels <= capacity,
                  let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for frame in 0..<frames {
                let amount = isTransitioning ? min(1, Float(initialFrame + frame + 1) / Float(transitionFrames)) : 1
                for channel in 0..<channels {
                    let index = firstChannel + channel
                    let address = samples.advanced(by: frame * channels + channel)
                    let input = address.pointee
                    let next = current == .off ? input : nextCurve.filter(input, state: &nextStates[index])
                    if amount >= 1 {
                        address.pointee = next
                    } else {
                        let prior = oldCurve?.filter(input, state: &previousStates[index]) ?? input
                        address.pointee = prior + (next - prior) * amount
                    }
                }
            }
        }
        if isTransitioning {
            transitioned += frames
            if transitioned >= transitionFrames { previous = nil }
        }
    }
}
