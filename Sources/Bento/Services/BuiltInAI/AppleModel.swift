// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's language model on this Mac. Nothing it is given leaves the Mac, and
/// every request is a session of its own, so it remembers nothing.
enum AppleModel {
    /// Why there is no answer, in the words the person reads.
    enum Problem: String, Error {
        case unsupported = "Apple Intelligence isn’t available on this Mac."
        case off = "Apple Intelligence is turned off. Turn it on in System Settings to use Apple’s model."
        case preparing = "Apple’s model is still downloading. Try again in a few minutes."
        case tooLong = "This is more than Apple’s model can take at once. Use less text or another model."
        case busy = "Apple’s model is busy. Try again in a moment."
        case refused = "Apple’s model wouldn’t answer this. Reword it or use another model."
        case language = "Apple’s model doesn’t know this language. Use another model."
        case failed = "Apple’s model couldn’t finish the answer. Try again."
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!

    /// Whether this macOS has the model at all, on or off.
    static var isKnown: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }

    /// What keeps the model from answering right now; nil when it is ready.
    static var problem: Problem? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.appleIntelligenceNotEnabled): return .off
            case .unavailable(.modelNotReady): return .preparing
            default: return .unsupported
            }
        }
        #endif
        return .unsupported
    }

    /// macOS 27 throws error types that the SDK Bento is built with can't
    /// name. The cases are called the same in both, so their names decide.
    static func problem(for error: Error) -> Problem {
        switch Mirror(reflecting: error).children.first?.label {
        case "exceededContextWindowSize", "contextSizeExceeded": return .tooLong
        case "rateLimited", "concurrentRequests": return .busy
        case "guardrailViolation", "refusal": return .refused
        case "unsupportedLanguageOrLocale": return .language
        case "assetsUnavailable": return .preparing
        default: return .failed
        }
    }

    /// Whether the answer has room beside what is sent. An edit gives back a
    /// text as long as the longest one here; running out takes a minute to show.
    static func fits(_ task: LauncherAITask, tokens: Int, messages: [LauncherAIMessage], context: Int) -> Bool {
        let lengths = messages.map(\.text.utf8.count)
        let answer = task.returnsWholeText ? tokens * (lengths.max() ?? 0) / max(lengths.reduce(0, +), 1) : 512
        return tokens + answer <= context
    }

    /// Streams the answer, each time all of it so far. Nil when it is complete.
    static func stream(_ task: LauncherAITask, system: String, messages: [LauncherAIMessage],
                       onText: @escaping (String) -> Void) async -> LauncherAIError? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if let problem { return .apple(problem) }
            guard let prompt = messages.last?.text else { return .noAnswer }
            // The ordinary guardrails refuse to correct a crime report. These
            // are meant for working on text someone already has.
            let model = task == .chat ? .default : SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let earlier = history(system: system, messages: messages)
            var tokens = messages.reduce(system.utf8.count) { $0 + $1.text.utf8.count } / 3
            if #available(macOS 26.4, *),
               let counted = try? await model.tokenCount(for: earlier + [.prompt(.init(segments: [segment(prompt)]))]) {
                tokens = counted
            }
            guard fits(task, tokens: tokens, messages: messages, context: model.contextSize) else { return .apple(.tooLong) }
            do {
                let session = LanguageModelSession(model: model, transcript: Transcript(entries: earlier))
                let options = GenerationOptions(sampling: task == .chat ? nil : .greedy)
                for try await snapshot in session.streamResponse(to: prompt, options: options) {
                    let text = snapshot.content
                    await MainActor.run { onText(text) }
                }
                // A cancelled stream ends as if it were complete.
                return Task.isCancelled ? .cancelled : nil
            } catch {
                return Task.isCancelled ? .cancelled : .apple(Self.problem(for: error))
            }
        }
        #endif
        return .apple(.unsupported)
    }

    /// One short text from the model, or nil when there is none and the caller
    /// uses what it has. The answer fills a named field, so it comes without
    /// "Here is…", and one that is cut off is no answer.
    static func shortAnswer(_ field: String, described: String, to prompt: String, instructions: String, tokens: Int) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), problem == nil {
            let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations),
                                               instructions: instructions)
            let root = DynamicGenerationSchema(name: "Answer", properties: [
                .init(name: field, description: described, schema: .init(type: String.self)),
            ])
            guard let schema = try? GenerationSchema(root: root, dependencies: []) else { return nil }
            let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: tokens)
            return try? await session.respond(to: prompt, schema: schema, options: options)
                .content.value(String.self, forProperty: field)
        }
        #endif
        return nil
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func segment(_ text: String) -> Transcript.Segment { .text(.init(content: text)) }

    /// What came before the last message: every question that got an answer.
    @available(macOS 26.0, *)
    static func history(system: String, messages: [LauncherAIMessage]) -> [Transcript.Entry] {
        let turns = messages.dropLast()
        return [.instructions(.init(segments: [segment(system)], toolDefinitions: []))]
            + zip(turns, turns.dropFirst()).flatMap { question, answer -> [Transcript.Entry] in
                guard question.role == .user, answer.role == .assistant, !answer.text.isEmpty else { return [] }
                return [.prompt(.init(segments: [segment(question.text)])),
                        .response(.init(assetIDs: [], segments: [segment(answer.text)]))]
            }
    }
    #endif
}
