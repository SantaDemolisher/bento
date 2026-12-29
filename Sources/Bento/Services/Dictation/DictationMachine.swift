// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import AVFoundation
import Carbon.HIToolbox
import Combine

/// Everything dictation asks of the Mac, so tests can stand in for all of it.
@MainActor
struct DictationMachine {
    var now: () -> TimeInterval
    var isOn: () -> Bool
    var sessionActive: () -> Bool
    var secureInput: () -> Bool
    /// Follows a key that is down now; nil when macOS doesn't show it as down.
    var keyWatch: (Int64) -> (() -> Bool)?
    var front: () -> (pid: pid_t, bundleID: String?)?
    /// Bento's own window that has the keyboard, over the app in front.
    var ownWindow: () -> NSWindow?
    var focus: (pid_t) async -> DictationFocus
    var accessibility: () -> Bool
    var microphone: () -> Permissions.MicrophonePermissionState
    var askMicrophone: () -> Void
    var isMuted: () -> Bool
    /// Cleaning Mode or a shortcut being recorded: the keys that end a dictation don't arrive.
    var keyboardTaken: () -> Bool
    var model: (String) async -> DictationModelState
    var ear: (String, AVAudioFormat) -> DictationHearing
    var startMicrophone: (AVAudioFormat, DictationHearing, @escaping (DictationMicrophoneEvent) -> Void) -> Void
    var stopMicrophone: () -> Void
    var paste: (String, _ allowed: @escaping () -> Bool, _ done: @escaping (Bool) -> Void) -> Void
    var copy: (String) -> Void
    var setEscape: ([GlobalShortcut], @escaping () -> Void) -> Void
    /// False when another app has the shortcut.
    var setShortcut: (Bool) -> Bool
    var download: (String, @escaping @MainActor (Double) -> Void) async throws -> Void
    var sessionNotes: NotificationCenter
    var show: (DictationMessage) -> Void
}

extension DictationMachine {
    static var live: DictationMachine {
        let meter = SoundInputMeter(), key = QuickToolHotkey(id: 0x4449_4354)
        var listening: Set<AnyCancellable> = [], escapes: [QuickToolHotkey] = []
        key.onPress = { MainActor.assumeIsolated { DictationService.shared.press() } }
        key.onRelease = { MainActor.assumeIsolated { DictationService.shared.release() } }
        return DictationMachine(
            now: { ProcessInfo.processInfo.systemUptime },
            isOn: { if #available(macOS 26.0, *) { AppFeature.dictation.isAvailable } else { false } },
            sessionActive: {
                SessionActivity.shared.isActive && !KeepAwakeAutomationSupport.isScreenLocked(
                    sessionDictionary: CGSessionCopyCurrentDictionary() as? [String: Any])
            },
            secureInput: { IsSecureEventInputEnabled() },
            keyWatch: { code in
                // The keyboard's own state, or the session's for a key another program pressed.
                let code = CGKeyCode(code)
                guard let state = [CGEventSourceStateID.hidSystemState, .combinedSessionState]
                    .first(where: { CGEventSource.keyState($0, key: code) }) else { return nil }
                return { CGEventSource.keyState(state, key: code) }
            },
            front: { NSWorkspace.shared.frontmostApplication.map { ($0.processIdentifier, $0.bundleIdentifier) } },
            ownWindow: { NSApp.keyWindow },
            focus: { pid in await Task.detached { DictationFocus.read(pid) }.value },
            accessibility: { AXIsProcessTrusted() },
            microphone: {
                switch AVCaptureDevice.authorizationStatus(for: .audio) {
                case .authorized: return .granted
                case .notDetermined: return .undetermined
                default: return .denied
                }
            },
            askMicrophone: { Permissions.shared.requestMicrophone() },
            isMuted: { AppFeature.micMute.isAvailable && MicMuteService.shared.isMuted },
            keyboardTaken: { ShortcutCapture.isCapturing || CleaningModeManager.shared.isActive },
            model: { language in
                if #available(macOS 26.0, *) { return await DictationModel.look(language) }
                return .unsupportedMac
            },
            ear: { language, format in
                if #available(macOS 26.0, *) { return DictationRecognizer(language: language, format: format) }
                fatalError("Dictation is off before macOS 26")
            },
            startMicrophone: { format, ear, changed in
                meter.sampleSettings = format.settings
                meter.onSample = { [weak ear] in ear?.hear($0) }
                meter.start(uid: microphoneID() ?? "")
                meter.$state.sink { if $0 == .measuring { changed(.level(0)) } else if $0 == .unavailable || $0 == .denied { changed(.lost) } }
                    .store(in: &listening)
                meter.$level.dropFirst().sink { level in if meter.state == .measuring { changed(.level(level)) } }.store(in: &listening)
            },
            stopMicrophone: { listening.removeAll(); meter.stop() },
            paste: { said, allowed, done in
                if !TransientPaste.shared.paste(said, canPostShortcut: allowed, didPostShortcut: { done(true) }, didFail: { done(false) }) {
                    done(false)
                }
            },
            copy: copyPrivately,
            setEscape: { shortcuts, pressed in
                escapes.forEach { $0.unregister() }
                escapes = shortcuts.map { shortcut in
                    let escape = QuickToolHotkey(id: 0x4449_4553)
                    escape.onPress = pressed
                    escape.sync(enabled: true, shortcut: shortcut, storageKey: nil)
                    return escape
                }
            },
            setShortcut: { key.sync(.dictation, enabled: $0) },
            download: { language, progress in
                if #available(macOS 26.0, *) { try await DictationModel.download(language, progress: progress) }
            },
            sessionNotes: NSWorkspace.shared.notificationCenter,
            show: { DictationDisplay.shared.show($0) })
    }

    /// The chosen microphone while it is connected, else the one macOS uses.
    private static func microphoneID() -> String? {
        let chosen = UserDefaults.standard.string(forKey: DefaultsKey.dictationMicrophone) ?? ""
        return (AVCaptureDevice(uniqueID: chosen) ?? AVCaptureDevice.default(for: .audio))?.uniqueID
    }

    /// Stays on this Mac, and out of Bento's and other apps' clipboard history.
    private static func copyPrivately(_ said: String) {
        GeneralPasteboardAccess.shared.async({ () -> Int in
            let board = NSPasteboard.general, item = NSPasteboardItem()
            item.setString(said, forType: .string)
            item.setData(Data(), forType: TransientPaste.transientType)
            let change = board.prepareForNewContents(with: .currentHostOnly)
            board.writeObjects([item])
            return change
        }, then: { ClipboardHistoryService.shared.ignoreNextChange(upTo: $0) })
    }
}

extension DictationFocus {
    /// Reads where the cursor is, never what is written there. Off the main thread: an app may take its time.
    nonisolated static func read(_ pid: pid_t) -> DictationFocus {
        let app = AXUIElementCreateApplication(pid)
        app.axTimeout(0.25)
        let window = app.axElement(kAXFocusedWindowAttribute).flatMap(AXWindowResolver.windowID)
        guard let element = app.axElement(kAXFocusedUIElementAttribute) else { return DictationFocus(window: window) }
        element.axTimeout(0.25)
        return DictationFocus(window: window, isText: isText(element.axValue(kAXRoleAttribute) as? String))
    }

    /// Only a role that never takes text is a no. Web pages, terminals and many editors report roles of their own.
    nonisolated static func isText(_ role: String?) -> Bool? {
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole: return true
        case kAXButtonRole, kAXListRole, kAXOutlineRole, kAXTableRole, kAXBrowserRole, kAXStaticTextRole, kAXImageRole, kAXWindowRole,
             kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXSliderRole, kAXScrollAreaRole: return false
        default: return nil
        }
    }
}

/// Start, finish and copy from the launcher.
enum DictationCommands {
    static func register() {
        LauncherCommands.register(id: "dictation") {
            guard AppFeature.dictation.isAvailable, AppFeature.dictation.isHardwareSupported else { return [] }
            return MainActor.assumeIsolated { entries(for: .shared) }
        }
    }

    @MainActor static func entries(for service: DictationService) -> [CommandBarEntry] {
        let text = DictationStrings.current, listening = service.state == .listening
        var rows = [CommandBarEntry(id: "action.dictation.start", title: listening ? text.finish : text.start, subtitle: text.commandHint,
                                    keywords: "dictate voice speech speak talk microphone type transcribe", icon: .symbol(AppFeature.dictation.symbolName)) { _ in
            // The bar closes first, so the text goes to the app it was opened over.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                MainActor.assumeIsolated { listening ? service.finishLocked() : service.startLocked() }
            }
        }]
        if service.last != nil {
            rows.append(CommandBarEntry(id: "action.dictation.copy", title: text.copyLast, subtitle: text.title,
                                        keywords: "dictate voice transcript clipboard", icon: .symbol("doc.on.doc")) { _ in service.copyLast() })
        }
        return rows
    }
}
