// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import AVFoundation
import os

/// Stand-ins only: nothing here opens a microphone, asks for a permission, pastes or touches the clipboard.
enum DictationTests {
    static func run(_ suite: TestSuite) {
        fillers(suite)
        wordList(suite)
        gestures(suite)
        MainActor.assumeIsolated {
            microphoneGoesOff(suite)
            whereTextGoes(suite)
            refusals(suite)
        }
        settings(suite)
        noSound(suite)
    }

    /// The real recognizer, let go before the microphone delivered anything. It needs no speech model.
    private static func noSound(_ suite: TestSuite) {
        guard #available(macOS 26.0, *) else { return }
        let ear = DictationRecognizer(language: "en_US"), done = DispatchSemaphore(value: 0), heard = OSAllocatedUnfairLock(initialState: "none")
        Task.detached { let said = try? await ear.finish(); heard.withLock { $0 = said ?? "failed" }; done.signal() }
        suite.expect(done.wait(timeout: .now() + 10) == .success && heard.withLock { $0 }.isEmpty, "no sound is an answer, not a wait")
    }

    // MARK: Text. Every expected result was written before the code.

    private static func fillers(_ suite: TestSuite) {
        let table: [(said: String, want: String)] = [
            ("Um, can you add a test?", "Can you add a test?"),
            ("Uh, the tests pass, but, uh, they fail.", "The tests pass, but, they fail."),
            ("So, uh, I'm aware of the numbers for uh cyberpunk", "So, I'm aware of the numbers for cyberpunk"),
            ("Rename it, um then push.", "Rename it, then push."),
            ("I think, um.", "I think."),
            ("Is it done? Uh, yes.", "Is it done? Yes."),
            ("Um, uh, so yes", "So yes"),
            ("Uhm, it works, umm, now", "It works, now"),
            // Its punctuation moves to the word before, so a list stays a list.
            ("Use red, uh, blue and green.", "Use red, blue and green."), ("I want red um, blue", "I want red, blue"),
            ("Um, iPhone sales are up", "iPhone sales are up"),
            ("Um", ""), ("Uh, um.", ""), ("", ""),
            // Not fillers, or not certainly.
            ("Uh-huh, that works.", "Uh-huh, that works."), ("Uh-oh, it broke.", "Uh-oh, it broke."),
            ("The UM system is down.", "The UM system is down."), ("Leave a 5 um gap.", "Leave a 5 um gap."),
            ("The word \"um\" is short.", "The word \"um\" is short."), ("The album has an umbrella.", "The album has an umbrella."),
            ("Hmm, I'm not sure. Ah, I see.", "Hmm, I'm not sure. Ah, I see."), ("Well, like, you know, so be it.", "Well, like, you know, so be it."),
        ]
        for row in table {
            let got = DictationText.finished(row.said, language: "en_US", removesFillers: true, words: [])
            suite.expect(got == row.want, "“\(row.said)” should become “\(row.want)”, got “\(got)”")
            suite.expect(DictationText.finished(row.said, language: "en_US", removesFillers: false, words: []) == row.said, "left alone when off: \(row.said)")
        }
        for (said, language) in [("Wir treffen uns um fünf.", "de_DE"), ("Quero um café.", "pt_BR")] {
            suite.expect(DictationText.finished(said, language: language, removesFillers: true, words: []) == said, "“um” is a word in \(language)")
        }
        for id in ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.jetbrains.intellij", "com.apple.Terminal", "com.mitchellh.ghostty"] {
            suite.expect(DictationText.isLiteral(id), "\(id) keeps the text as spoken")
        }
        for id in ["com.apple.Notes", "com.apple.MobileSMS", nil] {
            suite.expect(!DictationText.isLiteral(id), "\(id ?? "an unknown app") gets fillers removed")
        }
    }

    private static func wordList(_ suite: TestSuite) {
        let list = ["useState", "NSPanel", "pnpm", "npm", "CLAUDE.md", "GitHub", "GitHub Actions", "Redis", "SwiftUI", "PostgreSQL",
                    "fetchUserProfile", "Tailscale", "README", "API", "C++", "super base = Supabase", "see plus plus = C++", " = ", "x =", ""]
        let table: [(said: String, want: String)] = [
            ("Add a use state call.", "Add a useState call."), ("Use state twice.", "useState twice."),
            ("Why does the N S panel close?", "Why does the NSPanel close?"), ("Use P N P M, not NPM.", "Use pnpm, not npm."),
            ("Read Claude dot MD first", "Read CLAUDE.md first"), ("read claude.md first", "read CLAUDE.md first"),
            ("push to git hub, then", "push to GitHub, then"), ("the git hub actions run", "the GitHub Actions run"),
            ("GitHub's page and (github)", "GitHub's page and (GitHub)"), ("the Swift UI preview", "the SwiftUI preview"),
            ("a Postgres QL index", "a PostgreSQL index"), ("fetch user profile", "fetchUserProfile"),
            ("Check the super base logs", "Check the Supabase logs"), ("open supabase", "open Supabase"), ("see plus plus code", "C++ code"),
            // A term is only put together where it has a seam, so ordinary words stay.
            ("Please read me the file.", "Please read me the file."), ("Open the read me", "Open the read me"), ("open readme", "open README"),
            ("the A P I key", "the API key"), ("Is a pi enough?", "Is a pi enough?"),
            ("The red is dark.", "The red is dark."), ("Turn the tail scale off", "Turn the tail scale off"), ("tailscale", "Tailscale"),
            ("Put it to use. State the reason.", "Put it to use. State the reason."), ("Use, state it", "Use, state it"),
            ("Plan C works.", "Plan C works."), ("nothing here", "nothing here"), ("two  spaces", "two  spaces"), ("", ""),
        ]
        for row in table {
            let got = DictationText.finished(row.said, language: "de_DE", removesFillers: true, words: list)
            suite.expect(got == row.want, "“\(row.said)” should become “\(row.want)”, got “\(got)”")
        }
        suite.expect(DictationText.finished("Um, npm install", language: "en_US", removesFillers: true, words: list) == "npm install",
                     "a term keeps its own spelling at the start of a sentence")
    }

    // MARK: The key

    private static func gestures(_ suite: TestSuite) {
        var key = DictationGesture()
        suite.expect(key.press(at: 0) == .start && !key.locked && key.press(at: 0.5) == .none && key.release(at: 3) == .finish, "hold, talk, let go; a repeat does nothing")
        suite.expect(key.press(at: 10) == .start && key.release(at: 10.1) == .tapped && !key.isOn, "a tap is not dictation")
        suite.expect(key.press(at: 10.3) == .start && key.locked && key.release(at: 10.4) == .none && key.isOn, "a second tap locks it on")
        suite.expect(key.press(at: 60) == .finish && key.release(at: 60.1) == .none && !key.isOn, "the next press finishes")
        suite.expect(key.press(at: 70) == .start && key.release(at: 70.1) == .tapped && key.press(at: 72) == .start && !key.locked, "two slow taps do not lock")
        key.stop()
        suite.expect(!key.isOn && key.release(at: 73) == .none && key.press(at: 74) == .start, "after a stop the late release is ignored and the key works again")
    }

    // MARK: The service, on a made-up Mac

    @MainActor private final class Mac {
        var now = 0.0, front: pid_t? = 10, bundle = "com.apple.Notes", window: CGWindowID? = 1, isText: Bool? = true
        var secure = false, active = true, keyDown = true, muted = false, accessible = true, on = true, pastes = true
        var microphone = Permissions.MicrophonePermissionState.granted, model = DictationModelState.ready(DictationTests.format)
        var words = "so, um, hello", hears = true, downloads = true
        let notes = NotificationCenter()
        private(set) var micOn = false, asked = 0, opened = 0, pasted: [String] = [], copied: [String] = [], shown: [DictationMessage] = []
        private(set) var micChanged: ((DictationMicrophoneEvent) -> Void)?, escapes: [GlobalShortcut] = []
        var last: DictationMessage? { shown.last { if case .listening = $0 { return false } else { return true } } }

        final class Ear: DictationHearing {
            let mac: Mac
            init(_ mac: Mac) { self.mac = mac }
            func hear(_ sample: CMSampleBuffer) {}
            func finish() async throws -> String {
                let (words, hears) = await MainActor.run { (mac.words, mac.hears) }
                if !hears { throw CancellationError() }
                return words
            }
            func cancel() {}
        }

        lazy var service = DictationService(machine: DictationMachine(
            now: { self.now }, isOn: { self.on }, sessionActive: { self.active }, secureInput: { self.secure },
            keyWatch: { _ in self.keyDown ? { self.keyDown } : nil }, front: { self.front.map { ($0, self.bundle) } },
            focus: { _ in await MainActor.run { DictationFocus(window: self.window, isText: self.isText) } },
            accessibility: { self.accessible }, microphone: { self.microphone }, askMicrophone: { self.asked += 1 }, isMuted: { self.muted },
            model: { _ in await MainActor.run { self.model } }, ear: { _ in Ear(self) },
            startMicrophone: { _, _, changed in self.micOn = true; self.opened += 1; self.micChanged = changed; changed(.level(0.5)) },
            stopMicrophone: { self.micOn = false },
            paste: { text, allowed, done in
                if self.pastes, allowed() { self.pasted.append(text); done(true) } else { done(false) }
            },
            copy: { self.copied.append($0) }, setEscape: { keys, _ in self.escapes = keys }, setShortcut: { _ in true },
            download: { _, progress in await MainActor.run { progress(0.5) }; if self.downloads { await MainActor.run { self.model = .ready(DictationTests.format) } } else { throw CancellationError() } },
            sessionNotes: notes, show: { self.shown.append($0) }))

        init() {
            UserDefaults.standard.set("en_US", forKey: DefaultsKey.dictationLanguage)
            UserDefaults.standard.set(true, forKey: DefaultsKey.dictationRemovesFillers)
            service.syncWithPreferences(); settle()
        }
        /// Lets the service's own tasks run to their end, however busy this Mac is.
        func settle() {
            let latest = Date().addingTimeInterval(5)
            var calm = 0
            while calm < 4, Date() < latest {
                RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                var busy = service.state == .writing || (on && service.model == .unknown)
                if case .downloading(0.5) = service.model { busy = true }
                calm = busy ? 0 : calm + 1
            }
        }
        func hold(_ seconds: Double = 2) { service.press(); settle(); now += seconds }
        func dictate() { hold(); service.release(); settle() }
    }

    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

    @MainActor private static func microphoneGoesOff(_ suite: TestSuite) {
        typealias Text = DictationStrings
        func ends(_ name: String, says message: DictationMessage?, keeps: Bool, _ end: (Mac) -> Void) {
            for locked in [false, true] {
                let mac = Mac()
                if locked { mac.service.startLocked() ; mac.settle(); mac.now += 5 } else { mac.hold() }
                suite.expect(mac.micOn && mac.service.state == .listening, "\(name): listening first")
                end(mac); suite.expect(!mac.micOn, "\(name): the microphone is off at once, locked \(locked)")
                mac.settle()
                suite.expect(mac.service.state == .idle && mac.pasted.isEmpty && mac.copied.isEmpty && mac.escapes.isEmpty, "\(name): nothing is typed or copied")
                suite.expect((mac.service.last != nil) == keeps, "\(name): the words are \(keeps ? "" : "not ")kept for Copy Last Dictation")
                suite.expect(message == nil || mac.last == message, "\(name): says so, got \(String(describing: mac.last))")
                mac.service.release(); mac.settle()
                suite.expect(!mac.micOn && mac.pasted.isEmpty, "\(name): the late release changes nothing")
            }
        }
        ends("Esc", says: .hidden, keeps: false) { $0.service.escape() }
        ends("a password field", says: .kept(Text.current.stoppedSecure), keeps: true) { $0.secure = true; $0.service.check() }
        ends("the screen locks", says: .kept(Text.current.stoppedSession), keeps: true) { $0.active = false; $0.service.check() }
        ends("sleep", says: .kept(Text.current.stoppedSession), keeps: true) { $0.notes.post(name: NSWorkspace.willSleepNotification, object: nil) }
        ends("the displays sleep", says: .kept(Text.current.stoppedSession), keeps: true) { $0.notes.post(name: NSWorkspace.screensDidSleepNotification, object: nil) }
        ends("the microphone is unplugged", says: .kept(Text.current.stoppedMicrophone), keeps: true) { $0.micChanged?(.lost) }
        ends("the feature is turned off", says: .hidden, keeps: false) { $0.on = false; $0.service.syncWithPreferences() }

        // A release that never arrives: the key is up, and nobody said so.
        let mac = Mac()
        mac.hold(); mac.keyDown = false; mac.service.check()
        suite.expect(mac.micOn, "one odd reading is not a release")
        mac.service.check()
        suite.expect(!mac.micOn, "a missed release still turns the microphone off")
        mac.settle(); suite.expect(mac.pasted == ["so, hello"], "and what was said is typed, got \(mac.pasted)")

        let quiet = Mac()
        quiet.hold(); let before = quiet.shown.count
        quiet.service.check(); quiet.service.check()
        suite.expect(quiet.shown.count == before + 2, "a silence keeps saying Listening while the microphone is on")

        let long = Mac()
        long.service.startLocked(); long.settle(); long.keyDown = false; long.service.check(); long.service.check()
        suite.expect(long.micOn, "locked on, the key is not needed")
        long.now += DictationService.longest + 1; long.service.check()
        suite.expect(!long.micOn, "a forgotten dictation ends by itself")

        let tap = Mac()
        tap.service.press(); tap.settle(); tap.now += 0.1; tap.service.release()
        suite.expect(!tap.micOn && tap.last == .hidden, "a tap leaves the microphone off")
        tap.now += 0.2; tap.service.press(); tap.settle(); tap.now += 0.1; tap.service.release(); tap.settle()
        suite.expect(tap.micOn && tap.service.isLocked, "a double press keeps listening")
        tap.now += 3; tap.service.press(); tap.settle()
        suite.expect(!tap.micOn && tap.pasted.count == 1 && tap.opened == 2, "and the next press finishes")
    }

    @MainActor private static func whereTextGoes(_ suite: TestSuite) {
        let text = DictationStrings.current
        func result(_ name: String, pasted: [String], copied: [String], says: DictationMessage, _ change: (Mac) -> Void) {
            let mac = Mac()
            mac.hold(); change(mac); mac.service.release(); mac.settle()
            suite.expect(mac.pasted == pasted && mac.copied == copied && mac.last == says,
                         "\(name): pasted \(mac.pasted), copied \(mac.copied), said \(String(describing: mac.last))")
        }
        let said = "so, hello"
        result("same place", pasted: [said], copied: [], says: .inserted) { _ in }
        result("another app", pasted: [], copied: [said], says: .copied(text.copiedMoved)) { $0.front = 11 }
        result("another window of the app", pasted: [], copied: [said], says: .copied(text.copiedMoved)) { $0.window = 2 }
        result("the app is gone", pasted: [], copied: [said], says: .copied(text.copiedMoved)) { $0.front = nil }
        result("no text field", pasted: [], copied: [said], says: .copied(text.copiedNoField)) { $0.isText = false }
        result("an app that does not say", pasted: [said], copied: [], says: .inserted) { $0.isText = nil; $0.window = nil }
        result("no Accessibility", pasted: [], copied: [said], says: .copied(text.copiedNoAccess)) { $0.accessible = false }
        result("the paste failed", pasted: [], copied: [said], says: .copied(text.copiedNoPaste)) { $0.pastes = false }
        result("nothing heard", pasted: [], copied: [], says: .nothing) { $0.words = "  " }
        result("only a filler", pasted: [], copied: [], says: .nothing) { $0.words = "Um." }
        result("the engine failed", pasted: [], copied: [], says: .problem(text.failed, nil)) { $0.hears = false }
        let terminal = Mac()
        terminal.bundle = "com.apple.Terminal"; terminal.dictate()
        suite.expect(terminal.pasted == ["so, um, hello"], "a terminal gets the words as spoken")
        suite.expect(terminal.service.last == "so, um, hello", "the last result is kept")
        let rows = { DictationCommands.entries(for: terminal.service).map(\.title) }
        suite.expect(rows() == [text.start, text.copyLast], "the launcher starts a dictation and copies the last one")
        terminal.service.startLocked(); terminal.settle()
        suite.expect(rows().first == text.finish, "and finishes one that is running, got \(rows())")
        terminal.service.finishLocked(); terminal.settle()
        terminal.on = false; terminal.service.syncWithPreferences()
        suite.expect(terminal.service.last == nil, "and forgotten when the feature goes off")
        suite.expect(rows() == [text.start], "with nothing left to copy")
        for (role, want) in [("AXTextField", true), ("AXTextArea", true), ("AXButton", false), ("AXOutline", false), ("AXWebArea", nil), (nil, nil)] as [(String?, Bool?)] {
            suite.expect(DictationFocus.isText(role) == want, "\(role ?? "no role") takes text: \(String(describing: want))")
        }
    }

    @MainActor private static func refusals(_ suite: TestSuite) {
        let text = DictationStrings.current
        func refuses(_ name: String, says: DictationMessage?, asks: Int = 0, _ change: (Mac) -> Void) {
            let mac = Mac()
            change(mac); mac.service.syncWithPreferences(); mac.settle()
            suite.expect(mac.asked == 0 && mac.opened == 0 && mac.shown.isEmpty, "\(name): turning it on asks for nothing")
            mac.dictate()
            suite.expect(mac.opened == 0 && !mac.micOn && mac.service.state == .idle, "\(name): the microphone stays off")
            suite.expect(mac.asked == asks && mac.last == says, "\(name): asked \(mac.asked), said \(String(describing: mac.last))")
        }
        refuses("never asked", says: nil, asks: 1) { $0.microphone = .undetermined }
        refuses("denied", says: .problem(text.microphoneDenied, .microphoneSettings)) { $0.microphone = .denied }
        refuses("muted", says: .problem(text.microphoneMuted, nil)) { $0.muted = true }
        refuses("protected typing", says: .problem(text.secure, nil)) { $0.secure = true }
        refuses("no model", says: .problem(text.modelMissing, .download)) { $0.model = .missing }
        refuses("no model and never asked", says: .problem(text.modelMissing, .download)) { $0.model = .missing; $0.microphone = .undetermined }
        refuses("downloading", says: .problem(text.modelDownloading, nil)) { $0.model = .downloading(0.4) }
        refuses("a language Apple lacks", says: .problem(text.languageUnsupported, .settings)) { $0.model = .unsupportedLanguage }
        refuses("a Mac that cannot", says: .problem(text.macUnsupported, nil)) { $0.model = .unsupportedMac }
        refuses("another user is on screen", says: nil) { $0.active = false }
        for works in [true, false] {
            let mac = Mac()
            mac.model = .missing; mac.downloads = works; mac.service.syncWithPreferences(); mac.settle()
            mac.service.download(); mac.settle()
            suite.expect(mac.service.model == (works ? .ready(format) : .downloadFailed), "a download that \(works ? "works" : "fails") says so")
            mac.on = false; mac.service.syncWithPreferences(); mac.settle()
            suite.expect(mac.service.model == .unknown, "nothing is kept while the feature is off")
        }
    }

    // MARK: Settings

    private static func settings(_ suite: TestSuite) {
        let exported = SettingsBackupSupport.exportKeys()
        suite.expect(exported.isSuperset(of: [DefaultsKey.dictationShortcut, DefaultsKey.dictationRemovesFillers, DefaultsKey.dictationLanguage]), "choices are backed up")
        suite.expect(exported.isDisjoint(with: [DefaultsKey.dictationMicrophone, DefaultsKey.dictationWords]), "this Mac's microphone and private names are not")
        suite.expect(!AppFeature.dictation.installedByDefault && AppFeature.dictation.permissions == [.microphone, .accessibility], "off until chosen")
    }
}
