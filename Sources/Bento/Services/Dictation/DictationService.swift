// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import AVFoundation

enum DictationMicrophoneEvent { case level(Double), lost }
enum DictationAction { case microphoneSettings, download, settings }

enum DictationMessage: Equatable {
    /// `unsure`: typed, and nobody can tell whether it arrived.
    case listening(level: Double, hint: String), writing, inserted, unsure, nothing, hidden
    case copied(String), kept(String), problem(String, DictationAction?)
}

/// Where the cursor is, as far as the app in front says; nil is "it doesn't say".
struct DictationFocus { var window: CGWindowID?, isText: Bool? }

/// Hold the shortcut, talk, let go. The microphone is on only in between: `closeMicrophone` is the one way out of
/// listening, and every ending goes through it. What was said lives in `last`, in memory, and nowhere else.
@MainActor
final class DictationService: ObservableObject {
    static let shared = DictationService(machine: .live)
    /// A locked dictation someone forgot still ends.
    nonisolated static let longest: TimeInterval = 600

    enum State { case idle, listening, writing }
    @Published private(set) var state = State.idle
    @Published private(set) var model = DictationModelState.unknown
    @Published private(set) var shortcutTaken = false
    private(set) var last: String?
    var isLocked: Bool { gesture.locked }

    private struct Run {
        let id = UUID(), ear: DictationHearing, front: (pid: pid_t, bundleID: String?)?, language: String, since: TimeInterval
        let keyIsDown: (() -> Bool)?
        let hint: String
        weak var ownWindow: NSWindow?
        /// Nil until the microphone delivers, so nothing says Listening before it is true.
        var level: Double?, focus: DictationFocus?, missed = 0
        /// The text while the paste waits for the modifiers to go up.
        var typing: String?
    }

    private let machine: DictationMachine
    private var gesture = DictationGesture()
    private var run: Run?
    private var watch: Task<Void, Never>?, hint: Task<Void, Never>?, downloading: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private let text = DictationStrings.current

    init(machine: DictationMachine) { self.machine = machine }

    private var language: String {
        let chosen = UserDefaults.standard.string(forKey: DefaultsKey.dictationLanguage) ?? ""
        return chosen.isEmpty ? Locale.current.identifier : chosen
    }

    func syncWithPreferences() {
        guard machine.isOn() else {
            cancel()
            hint?.cancel()
            downloading?.cancel(); downloading = nil
            _ = machine.setShortcut(false)
            last = nil; model = .unknown; shortcutTaken = false
            return
        }
        shortcutTaken = !machine.setShortcut(true)
        lookForModel()
    }

    // MARK: The model

    func lookForModel() {
        guard downloading == nil else { return }
        let language = language
        Task {
            let found = await machine.model(language)
            if machine.isOn(), downloading == nil, language == self.language, model != found { model = found }
        }
    }

    func download() {
        guard machine.isOn(), downloading == nil else { return }
        let language = language
        model = .downloading(0)
        downloading = Task { [weak self, machine] in
            var works = true
            do {
                try await machine.download(language) { part in if self?.downloading != nil { self?.model = .downloading(part) } }
            } catch { works = false }
            guard let self, !Task.isCancelled else { return }
            downloading = nil
            // The language may be another one by now.
            if works || language != self.language { lookForModel() } else { model = .downloadFailed }
        }
    }

    // MARK: The key

    func press() {
        hint?.cancel()
        switch gesture.press(at: machine.now()) {
        case .start: if state == .writing { goBeforeThePaste() } else { begin() }
        case .finish: finish()
        case .none, .tapped: break
        }
    }

    /// The shortcut is down again before the last text went in. `end` starts the next dictation, but the paste waits for
    /// the very modifiers that are down now. So once this is more than a tap, the text is copied instead.
    private func goBeforeThePaste() {
        Task {
            try? await Task.sleep(for: .seconds(DictationGesture.longestTap))
            if keyIsDownAgain, let said = run?.typing { copy(said, text.copiedAgain) }
        }
    }

    /// The gesture remembers a press that came while writing. A release can get lost, so the key itself is asked too.
    private var keyIsDownAgain: Bool { gesture.isOn && machine.keyWatch(GlobalShortcutRole.dictation.savedShortcut.keyCode) != nil }

    func release() {
        let action = gesture.release(at: machine.now())
        guard state == .listening else { return }
        switch action {
        case .finish: finish()
        case .tapped:
            // Keep the gesture: the second press of a double press is still to come.
            let tap = gesture
            cancel()
            gesture = tap
            hint = Task {
                try? await Task.sleep(for: .seconds(DictationGesture.longestPause + 0.1))
                if !Task.isCancelled, state == .idle { machine.show(.problem(text.holdHint, nil)) }
            }
        case .none, .start: break
        }
    }

    func escape() { cancel() }

    /// From the launcher, where there is no key to hold.
    func startLocked() {
        guard state == .idle else { return }
        gesture.lockOn()
        begin()
    }

    func finishLocked() { if state == .listening { finish() } }

    // MARK: Listening

    private var refusal: DictationMessage? {
        if machine.secureInput() { return .problem(text.secure, nil) }
        switch model {
        case .unsupportedMac: return .problem(text.macUnsupported, nil)
        case .unsupportedLanguage: return .problem(text.languageUnsupported, .settings)
        case .missing, .downloadFailed: return .problem(text.modelMissing, .download)
        case .downloading: return .problem(text.modelDownloading, nil)
        case .unknown: return .problem(text.modelUnknown, nil)
        case .ready: break
        }
        if machine.microphone() == .denied { return .problem(text.microphoneDenied, .microphoneSettings) }
        return machine.isMuted() ? .problem(text.microphoneMuted, nil) : nil
    }

    private func begin() {
        guard machine.isOn(), machine.sessionActive(), !machine.keyboardTaken() else { return gesture.stop() }
        if let refusal {
            gesture.stop()
            lookForModel()
            return machine.show(refusal)
        }
        guard case .ready(let format) = model else { return }
        // macOS asks the first time, and only because the shortcut was pressed. The next press listens.
        guard machine.microphone() == .granted else { gesture.stop(); return machine.askMicrophone() }

        let shortcut = GlobalShortcutRole.dictation.savedShortcut
        let run = Run(ear: machine.ear(language, format), front: machine.front(), language: language, since: machine.now(),
                      keyIsDown: machine.keyWatch(shortcut.keyCode),
                      hint: gesture.locked ? text.locked(shortcut.displayString) : text.listening, ownWindow: machine.ownWindow())
        self.run = run
        state = .listening
        // While the shortcut is held, Esc arrives together with its modifiers.
        let plain = GlobalShortcut(keyCode: 53, modifiers: []), held = GlobalShortcut(keyCode: 53, modifiers: shortcut.modifiers)
        machine.setEscape(plain == held ? [plain] : [plain, held]) { [weak self] in self?.escape() }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(machine.sessionNotes.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { if let self { self.stop(because: self.text.stoppedSession) } }
            })
        }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                self?.check()
            }
        }
        machine.startMicrophone(format, run.ear) { [weak self] event in
            guard let self, self.run?.id == run.id, state == .listening else { return }
            switch event {
            case .level(let level):
                let first = self.run?.level == nil
                self.run?.level = level
                if first { machine.show(.listening(level: level, hint: run.hint)) }
            case .lost: stop(because: text.stoppedMicrophone)
            }
        }
        guard let front = run.front else { return }
        Task {
            let focus = await machine.focus(front.pid)
            if self.run?.id == run.id { self.run?.focus = focus }
        }
    }

    /// Ten times a second, only while listening: what no notification reports.
    func check() {
        guard state == .listening, let run else { return }
        if machine.secureInput() { return stop(because: text.stoppedSecure) }
        if !machine.sessionActive() { return stop(because: text.stoppedSession) }
        if machine.isMuted() { return stop(because: text.stoppedMuted) }
        if machine.keyboardTaken() { return stop(because: text.stoppedKeyboard) }
        if machine.now() - run.since > Self.longest { return stop(because: text.stoppedLong) }
        // Again and again, because a silence changes nothing and the island lets go of a notice by itself.
        if let level = run.level { machine.show(.listening(level: level, hint: run.hint)) }
        // Another app can swallow the release. Two readings, so a glitch does not cut anyone off.
        let up = run.keyIsDown?() == false
        self.run?.missed = up ? run.missed + 1 : 0
        if up, run.missed >= 1 { release() }
    }

    private func closeMicrophone() {
        machine.stopMicrophone()
        machine.setEscape([]) {}
        observers.forEach(machine.sessionNotes.removeObserver)
        observers.removeAll()
        watch?.cancel(); watch = nil
        gesture.stop()
    }

    private func cancel() {
        guard let run else { return gesture.stop() }
        if state == .listening { closeMicrophone() }
        run.ear.cancel()
        end(.hidden)
    }

    private func end(_ message: DictationMessage) {
        run = nil
        state = .idle
        machine.show(message)
        if keyIsDownAgain { begin() } else if gesture.isOn { gesture.stop() }
    }

    // MARK: The text

    /// Something other than the person ended it: the words are kept, but not typed.
    private func stop(because reason: String) { finish(keepingBecause: reason) }

    private func finish(keepingBecause reason: String? = nil) {
        guard state == .listening, let run else { return }
        closeMicrophone()
        state = .writing
        machine.show(.writing)
        Task {
            let raw = try? await run.ear.finish()
            guard self.run?.id == run.id else { return }
            await deliver(raw, from: self.run ?? run, keepingBecause: reason)
        }
        Task {
            try? await Task.sleep(for: .seconds(15))
            guard self.run?.id == run.id, state == .writing else { return }
            run.ear.cancel()
            end(.problem(text.failed, nil))
        }
    }

    private func deliver(_ raw: String?, from run: Run, keepingBecause reason: String?) async {
        guard let raw else { lookForModel(); return end(.problem(text.failed, nil)) }
        let defaults = UserDefaults.standard
        let said = DictationText.finished(
            raw, language: run.language,
            removesFillers: defaults.bool(forKey: DefaultsKey.dictationRemovesFillers) && !DictationText.isLiteral(run.front?.bundleID),
            words: (defaults.string(forKey: DefaultsKey.dictationWords) ?? "").components(separatedBy: .newlines))
        guard !said.trimmingCharacters(in: .whitespaces).isEmpty else { return end(reason.map { .problem($0, nil) } ?? .nothing) }
        last = said
        if let reason { return end(.kept(reason)) }
        guard machine.accessibility() else { return copy(said, text.copiedNoAccess) }
        guard let front = run.front, machine.front()?.pid == front.pid else { return copy(said, text.copiedMoved) }
        let focus = await machine.focus(front.pid)
        guard self.run?.id == run.id else { return }
        if let before = run.focus?.window, let now = focus.window, before != now { return copy(said, text.copiedMoved) }
        if focus.isText == false { return copy(said, text.copiedNoField) }
        self.run?.typing = said
        if keyIsDownAgain { goBeforeThePaste() }
        machine.paste(DictationText.typed(said, language: run.language, into: front.bundleID), { [weak self, machine] in
            // An event alert that came up meanwhile would take the text.
            let alert = machine.ownWindow().map { $0 !== run.ownWindow } ?? false
            return self?.run?.id == run.id && machine.front()?.pid == front.pid && !alert && !machine.secureInput() && !machine.keyboardTaken()
        }, { [weak self] typed in
            guard let self, self.run?.id == run.id else { return }
            if typed { end(focus.isText == true ? .inserted : .unsure) } else { copy(said, text.copiedNoPaste) }
        })
    }

    private func copy(_ said: String, _ reason: String) {
        machine.copy(said)
        end(.copied(reason))
    }

    func copyLast() {
        guard let last else { return }
        machine.copy(last)
        machine.show(.copied(text.copied))
    }
}
