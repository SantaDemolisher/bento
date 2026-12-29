// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
@testable import Bento

/// Which model answers, and what it is and isn't given. No model is asked.
enum BuiltInAITests {
    private typealias Provider = LauncherAIProvider

    static func run(_ suite: TestSuite) {
        choices(suite)
        backups(suite)
        problems(suite)
        room(suite)
        prompts(suite)
        wrapping(suite)
        clipboard(suite)
        cutOff(suite)
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { history(suite) }
        #endif
    }

    private static let keys = [DefaultsKey.launcherAIProvider, DefaultsKey.launcherAIWritingProvider, DefaultsKey.launcherOllamaModel]

    /// Settings with Bento's registered values, as after a launch, and nothing saved.
    private static func settings(_ body: (UserDefaults) -> Void) {
        let domain = "com.sachinmitra.bento.tests.built-in-ai"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defaults.register(defaults: Defaults.registeredDefaults.filter { keys.contains($0.key) })
        body(defaults)
        defaults.removePersistentDomain(forName: domain)
    }

    private static func choices(_ suite: TestSuite) {
        // What 3.7.1 may have left behind, and what must come of it.
        let earlier: [(what: String, provider: String?, model: String?, chat: Provider, chatBefore26: Provider)] = [
            ("nobody chose", nil, nil, .automatic, .ollama),
            ("the model picker was set back to Automatic", nil, "", .automatic, .ollama),
            ("an Ollama model was chosen", nil, "gemma3:4b", .ollama, .ollama),
            ("Ollama was chosen", "ollama", nil, .ollama, .ollama),
            ("Claude was chosen", "anthropic", nil, .anthropic, .anthropic),
            ("Claude was chosen after an Ollama model", "anthropic", "gemma3:4b", .anthropic, .anthropic),
            ("something unknown was saved", "future", nil, .automatic, .ollama),
        ]
        for old in earlier {
            settings { defaults in
                defaults.set(old.provider, forKey: DefaultsKey.launcherAIProvider)
                defaults.set(old.model, forKey: DefaultsKey.launcherOllamaModel)
                suite.expect(Provider.saved(for: .chat, in: defaults, knowsApple: true) == old.chat
                             && Provider.saved(for: .chat, in: defaults, knowsApple: false) == old.chatBefore26,
                             "Ask AI after an update when \(old.what)")
                suite.expect([LauncherAITask.edit, .digest, .rewrite].allSatisfy { task in
                    [nil, .preparing].allSatisfy {
                        Provider.saved(for: task, in: defaults, knowsApple: true, appleProblem: $0) == .automatic
                    }
                }, "Fix, Summarize and Rewrite start on this Mac when \(old.what)")
                for problem in [AppleModel.Problem.off, .unsupported] {
                    suite.expect([LauncherAITask.edit, .digest].allSatisfy {
                        Provider.saved(for: $0, in: defaults, knowsApple: true, appleProblem: problem)
                            == (old.chat == .anthropic ? .anthropic : .automatic)
                    }, "without Apple's model, only commands that already went to Claude still do (\(problem), \(old.what))")
                    suite.expect(Provider.saved(for: .rewrite, in: defaults, knowsApple: true, appleProblem: problem) == .automatic
                                 && Provider.saved(for: .rewrite, in: defaults, knowsApple: false, appleProblem: problem) == .ollama,
                                 "Rewrite, always on this Mac before, is never moved to Claude (\(problem), \(old.what))")
                }
                suite.expect([LauncherAITask.edit, .digest].allSatisfy {
                    Provider.saved(for: $0, in: defaults, knowsApple: false, appleProblem: .unsupported)
                        == (old.chat == .anthropic ? .anthropic : .ollama)
                }, "macOS 14 and 15 keep what the commands used when \(old.what)")
            }
        }
        settings { defaults in
            defaults.set("gemma3:4b", forKey: DefaultsKey.launcherOllamaModel)
            for choice in Provider.allCases {
                Provider.save(choice, in: defaults)
                suite.expect([LauncherAITask.chat, .digest, .edit, .rewrite].allSatisfy {
                    Provider.saved(for: $0, in: defaults, knowsApple: true) == choice
                }, "choosing \(choice) in Settings holds for everything, whatever model Ollama had")
                suite.expect((Provider.saved(for: .edit, in: defaults, knowsApple: false) == .anthropic) == (choice == .anthropic),
                             "before macOS 26 only Claude itself becomes Claude (\(choice))")
            }
        }
        suite.expect(Provider.choices(knowsApple: false) == [.ollama, .anthropic]
                     && Provider.choices(knowsApple: true) == [.automatic, .apple, .ollama, .anthropic],
                     "macOS 14 and 15 offer Ollama and Claude only")

        for problem in [nil, .off, .preparing, .unsupported] as [AppleModel.Problem?] {
            suite.expect(Provider.automatic.resolved(appleProblem: problem) == (problem == nil ? .apple : .ollama),
                         "Automatic is Apple, then Ollama (\(String(describing: problem)))")
            suite.expect([Provider.apple, .ollama, .anthropic].allSatisfy { $0.resolved(appleProblem: problem) == $0 },
                         "a model chosen by name is never swapped (\(String(describing: problem)))")
        }
        suite.expect(Provider.apple.label == "Apple, on this Mac" && Provider.ollama.label == "Ollama, on this Mac"
                     && Provider.anthropic.label == "Claude, sent to Anthropic", "a label says where the text goes")
    }

    private static func backups(_ suite: TestSuite) {
        func restored(_ provider: String, model: String = "", writing: String? = nil) -> String? {
            var values: [String: Any] = [DefaultsKey.launcherAIProvider: provider, DefaultsKey.launcherOllamaModel: model]
            values[DefaultsKey.launcherAIWritingProvider] = writing
            let file = SettingsBackupSupport.payload(appVersion: "test") { values[$0] }
            return SettingsBackupSupport.sanitizedSettings(from: file, rejectingInvalid: true)?[DefaultsKey.launcherAIProvider] as? String
        }
        suite.expect(restored("ollama") == "", "a 3.7.1 backup says Ollama when nobody chose, which is no choice")
        suite.expect(restored("ollama", model: "gemma3:4b") == "ollama" && restored("anthropic") == "anthropic",
                     "a 3.7.1 backup keeps a real choice")
        suite.expect(restored("ollama", writing: "ollama") == "ollama", "a backup from this version keeps Ollama")
    }

    /// The names macOS 27 gives its errors, which this SDK doesn't have.
    private enum LanguageModelError: Error {
        case contextSizeExceeded(String), rateLimited(String), guardrailViolation(String), refusal(String)
        case unsupportedLanguageOrLocale(String), assetsUnavailable(String), timeout(String)
    }

    private static func problems(_ suite: TestSuite) {
        let note = "private text"
        var errors: [(Error, AppleModel.Problem)] = [
            (LanguageModelError.contextSizeExceeded(note), .tooLong), (LanguageModelError.rateLimited(note), .busy),
            (LanguageModelError.guardrailViolation(note), .refused), (LanguageModelError.refusal(note), .refused),
            (LanguageModelError.unsupportedLanguageOrLocale(note), .language),
            (LanguageModelError.assetsUnavailable(note), .preparing), (LanguageModelError.timeout(note), .failed),
            (URLError(.unknown), .failed),
        ]
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            typealias Earlier = LanguageModelSession.GenerationError
            let context = Earlier.Context(debugDescription: note)
            errors += [(Earlier.exceededContextWindowSize(context), .tooLong), (Earlier.rateLimited(context), .busy),
                       (Earlier.concurrentRequests(context), .busy), (Earlier.guardrailViolation(context), .refused),
                       (Earlier.refusal(.init(transcriptEntries: []), context), .refused),
                       (Earlier.unsupportedLanguageOrLocale(context), .language), (Earlier.assetsUnavailable(context), .preparing)]
        }
        #endif
        for (error, expected) in errors {
            suite.expect(AppleModel.problem(for: error) == expected, "\(type(of: error)) \(error) is \(expected)")
        }
    }

    private static func room(_ suite: TestSuite) {
        func fits(_ task: LauncherAITask, _ tokens: Int, _ texts: [String], of context: Int) -> Bool {
            AppleModel.fits(task, tokens: tokens, messages: texts.map { .init(role: .user, text: $0) }, context: context)
        }
        for context in [4096, 8192] {
            suite.expect(fits(.edit, context / 2, ["text"], of: context) && !fits(.edit, context / 2 + 1, ["text"], of: context),
                         "a corrected text needs its own length again (\(context))")
            suite.expect(fits(.rewrite, context / 2, ["text"], of: context) == !fits(.rewrite, context / 2 + 1, ["text"], of: context),
                         "and so does one from the selection toolbar (\(context))")
            suite.expect(fits(.digest, context - 512, ["text"], of: context) && !fits(.digest, context - 511, ["text"], of: context)
                         && fits(.chat, context - 512, ["text"], of: context), "a summary or a reply needs little (\(context))")
        }
        suite.expect(fits(.edit, 6000, ["one long text", "one long text", "short"], of: 8800)
                     && !fits(.edit, 6000, ["one long text", "one long text", "short"], of: 8400),
                     "a follow-up needs the length of the longest text, not of the whole conversation")
    }

    private static func prompts(_ suite: TestSuite) {
        let polish = "Dzień dobry, w piątek nie będę mógł przyjść na spotkanie."
        let cases: [(text: String, language: String?)] = [
            (polish, "Polish"), ("Der Zug fällt heute wegen eines Streiks aus.", "German"),
            ("The train is cancelled today because of a strike.", "English"), ("recieve", nil), ("npm install", nil), ("42", nil),
        ]
        for item in cases {
            let prompt = LauncherAICommands.prompt("Do it.", text: item.text)
            suite.expect(prompt.hasPrefix("Do it.") && prompt.hasSuffix("\n<text>\n\(item.text)\n</text>"),
                         "the instruction comes first and the text goes between tags: \(item.text)")
            suite.expect(item.language.map { prompt.contains(" The text is in \($0).") } ?? !prompt.contains("The text is in"),
                         "name the language only when it is plain: \(item.text)")
        }
        let commands = LauncherAICommands.quickCommands(FeatureStrings.launcher)
        suite.expect(commands.filter { $0.task == .edit }.map(\.id) == ["fixGrammar", "improve", "shorter", "translate"]
                     && !commands.contains { $0.task == .chat }, "commands that give the whole text back make room for it")
    }

    /// What small models put around an answer, and what must be left alone.
    private static func wrapping(_ suite: TestSuite) {
        let cases: [(answer: String, text: String, expected: String)] = [
            ("<text>\nreceive\n</text>", "recieve", "receive"),
            ("\n<text>\none\n\ntwo\n</text>\n", "on\n\ntwo", "one\n\ntwo"),
            ("```swift\nlet value = 3\n```", "let vlaue = 3", "let value = 3"),
            ("```\nlet value = 3\n```", "```\nlet vlaue = 3\n```", "```\nlet value = 3\n```"),
            ("Use ``` for code\nand\nnothing else", "x", "Use ``` for code\nand\nnothing else"),
            ("<text>", "x", "<text>"), ("receive", "recieve", "receive"), ("", "x", ""),
            ("  indented\nas\nbefore", "x", "  indented\nas\nbefore"),
        ]
        for item in cases {
            suite.expect(LauncherAICommands.withoutWrapping(item.answer, asked: LauncherAICommands.prompt("Fix it.", text: item.text)) == item.expected,
                         "only the wrapping goes: \(item.answer.debugDescription)")
        }
    }

    private static func clipboard(_ suite: TestSuite) {
        let plain = ["public.utf8-plain-text"]
        let secret = "sk-live-4f9a8b7c6d5e4f3a2b1c"
        for staysOnMac in [true, false] {
            func offered(_ types: [String], _ text: String?) -> LauncherAICommands.Clipboard {
                LauncherAICommands.clipboard(types: types, text: text, staysOnMac: staysOnMac)
            }
            suite.expect(offered([], nil) == .empty && offered(plain, " \n") == .empty, "nothing copied is said as such")
            suite.expect(offered(plain + ["org.nspasteboard.ConcealedType"], "hello") == .hidden
                         && offered(plain + ["org.nspasteboard.TransientType"], "hello") == .hidden,
                         "what an app marked private goes to no model, here or online")
            suite.expect(offered(plain, secret) == (staysOnMac ? .text(secret, looksSecret: true) : .hidden),
                         "what looks like a key may stay on this Mac but not go to Claude (local \(staysOnMac))")
            suite.expect(offered(plain, " " + secret + "\n") == (staysOnMac ? .text(" " + secret + "\n", looksSecret: true) : .hidden),
                         "a line break copied along doesn't hide what it is (local \(staysOnMac))")
            suite.expect(offered(plain, "hello") == .text("hello", looksSecret: false), "ordinary text is used")
        }
    }

    private static func cutOff(_ suite: TestSuite) {
        let ended = LauncherAIWire.ollamaDelta(#"{"message":{"content":""},"done":true,"done_reason":"length"}"#)
        let stopped = LauncherAIWire.anthropicDelta(#"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#)
        suite.expect(ended?.error == LauncherAIWire.cutOff && stopped?.error == LauncherAIWire.cutOff,
                     "an answer that ran out of room is not taken for a whole one")
        suite.expect(LauncherAIWire.ollamaDelta(#"{"message":{"content":""},"done":true,"done_reason":"stop"}"#)?.error == nil
                     && LauncherAIWire.anthropicDelta(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#) == nil,
                     "an ordinary end is no error")
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func history(_ suite: TestSuite) {
        func entries(_ messages: [(LauncherAIMessage.Role, String)]) -> [String] {
            AppleModel.history(system: "Be brief", messages: messages.map { .init(role: $0.0, text: $0.1) }).map { entry in
                func text(_ segments: [Transcript.Segment]) -> String {
                    segments.map { if case .text(let part) = $0 { return part.content } else { return "?" } }.joined(separator: "|")
                }
                switch entry {
                case .instructions(let value): return "system " + text(value.segments)
                case .prompt(let value): return "user " + text(value.segments)
                case .response(let value): return "assistant " + text(value.segments)
                default: return "?"
                }
            }
        }
        suite.expect(entries([(.user, "First")]) == ["system Be brief"], "a first question is sent once, not as history too")
        suite.expect(entries([(.user, "Stopped"), (.user, "Hi"), (.assistant, "Hello"), (.user, "Failed"), (.user, "Why?"),
                              (.assistant, "Because"), (.user, "Now")])
                     == ["system Be brief", "user Hi", "assistant Hello", "user Why?", "assistant Because"],
                     "earlier questions come with their answers, and ones without an answer are left out")
    }
    #endif
}
