// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AVFoundation
import os
import Speech

enum DictationModelState: Equatable {
    case unknown, unsupportedMac, unsupportedLanguage, missing, downloading(Double), downloadFailed, ready(AVAudioFormat)
}

/// One stretch of speech on its way to becoming text.
protocol DictationHearing: AnyObject {
    func hear(_ sample: CMSampleBuffer)
    func finish() async throws -> String
    func cancel()
}

/// Apple's on-device speech model. macOS reports "supported" for a model it has and for one it lacks alike, so only
/// the installed list decides. An analyzer started without its model makes macOS fetch it, hundreds of megabytes nobody
/// clicked for, so none starts before `isInstalled` says yes.
@available(macOS 26.0, *)
enum DictationModel {
    static var runsHere: Bool { SpeechTranscriber.isAvailable }

    static func look(_ language: String) async -> DictationModelState {
        guard runsHere else { return .unsupportedMac }
        guard let locale = await locale(language) else { return .unsupportedLanguage }
        guard await isInstalled(locale) else { return .missing }
        // An app may hold on to a few languages, so the last choice gives its place back.
        for held in await AssetInventory.reservedLocales where held.identifier != locale.identifier {
            await AssetInventory.release(reservedLocale: held)
        }
        _ = try? await AssetInventory.reserve(locale: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module(locale)]) else { return .unsupportedMac }
        return .ready(format)
    }

    static func download(_ language: String, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard let locale = await locale(language),
              let request = try await AssetInventory.assetInstallationRequest(supporting: [module(locale)]) else { return }
        let watch = Task {
            while !Task.isCancelled {
                await progress(request.progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        defer { watch.cancel() }
        try await request.downloadAndInstall()
    }

    static func languages() async -> [String] { await SpeechTranscriber.supportedLocales.map(\.identifier) }

    static func locale(_ language: String) async -> Locale? {
        await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
    }

    static func isInstalled(_ locale: Locale) async -> Bool {
        await SpeechTranscriber.installedLocales.contains { $0.identifier == locale.identifier }
    }

    static func module(_ locale: Locale) -> SpeechTranscriber { SpeechTranscriber(locale: locale, preset: .transcription) }
}

@available(macOS 26.0, *)
final class DictationRecognizer: DictationHearing, @unchecked Sendable {
    private enum Failure: Error { case language, format }
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat
    /// Nil before the first sound, false once some of it came in another format: that would end the whole app.
    private let fits = OSAllocatedUnfairLock<Bool?>(initialState: nil)
    private let work: Task<(SpeechAnalyzer, Task<String, Error>), Error>

    /// Sound heard while the model wakes up waits in the stream, so no word is lost to it.
    init(language: String, format: AVAudioFormat) {
        self.format = format
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        self.feed = feed
        work = Task.detached(priority: .userInitiated) {
            guard let locale = await DictationModel.locale(language), await DictationModel.isInstalled(locale) else { throw Failure.language }
            let module = DictationModel.module(locale), analyzer = SpeechAnalyzer(modules: [module])
            let text = Task {
                var text = ""
                for try await result in module.results where result.isFinal { text += String(result.text.characters) }
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            try await analyzer.start(inputSequence: input)
            return (analyzer, text)
        }
    }

    func hear(_ sample: CMSampleBuffer) {
        guard let description = sample.formatDescription, sample.numSamples > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(cmAudioFormatDescription: description),
                                            frameCapacity: AVAudioFrameCount(sample.numSamples)) else { return }
        buffer.frameLength = buffer.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples),
                                                           into: buffer.mutableAudioBufferList) == noErr else { return }
        let sound = buffer.format, fitting = sound.sampleRate == format.sampleRate && sound.commonFormat == format.commonFormat
            && sound.channelCount == format.channelCount
        fits.withLock { $0 = $0 != false && fitting }
        if fitting { feed.yield(AnalyzerInput(buffer: buffer)) }
    }

    func finish() async throws -> String {
        feed.finish()
        // Without any sound the analyzer never answers.
        guard let fitting = fits.withLock({ $0 }) else { cancel(); return "" }
        guard fitting else { cancel(); throw Failure.format }
        let (analyzer, text) = try await work.value
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await text.value
    }

    func cancel() {
        feed.finish()
        Task { [work] in
            guard let (analyzer, text) = try? await work.value else { return }
            await analyzer.cancelAndFinishNow()
            text.cancel()
        }
    }
}
