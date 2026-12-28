// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

struct ShortcutRecorderButton: NSViewRepresentable {
    let shortcut: GlobalShortcut
    let isEnabled: Bool
    /// Shown inside the field while it is listening; the caption explains.
    let waitingTitle: String
    var requiresModifier = true
    /// Shown instead of the shortcut when none is assigned.
    var emptyTitle: String? = nil
    /// Set by rows whose shortcut may be removed (plain Delete clears it).
    var clearAction: (() -> Void)? = nil
    /// Fired when the combination never reached us, so the row can say why.
    var notCapturedAction: (() -> Void)? = nil
    var recordingChanged: ((Bool) -> Void)? = nil
    /// Replaces `captureAction` for shortcuts that also depend on Caps Lock.
    var captureWithFlagsAction: ((GlobalShortcut, CGEventFlags) -> Void)? = nil
    /// Only hold-trigger fields opt into recording a chord without a key.
    var captureModifiersAction: ((GlobalShortcutModifiers) -> Void)? = nil
    let invalidAction: () -> Void
    let captureAction: (GlobalShortcut) -> Void

    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.bezelStyle = .rounded
        button.setButtonType(.momentaryPushIn)
        button.font = .systemFont(ofSize: 13, weight: .medium)
        button.cell?.lineBreakMode = .byTruncatingTail
        button.target = button
        button.action = #selector(RecorderButton.beginRecording)
        apply(to: button)
        return button
    }

    func updateNSView(_ nsView: RecorderButton, context: Context) {
        apply(to: nsView)
    }

    /// The SwiftUI frame decides the width, never the title.
    func sizeThatFits(_ proposal: ProposedViewSize,
                      nsView: RecorderButton,
                      context: Context) -> CGSize? {
        let intrinsic = nsView.intrinsicContentSize
        return CGSize(width: proposal.width ?? intrinsic.width, height: intrinsic.height)
    }

    static func dismantleNSView(_ nsView: RecorderButton, coordinator: ()) {
        // Give the app's shortcuts back if the view goes away mid-recording.
        nsView.recordingChanged = nil
        nsView.stopRecording()
    }

    private func apply(to button: RecorderButton) {
        button.requiresModifier = requiresModifier
        button.shortcut = shortcut
        button.waitingTitle = waitingTitle
        button.emptyTitle = emptyTitle
        button.clearAction = clearAction
        button.notCapturedAction = notCapturedAction
        button.recordingChanged = recordingChanged
        button.captureWithFlagsAction = captureWithFlagsAction
        button.captureModifiersAction = captureModifiersAction
        button.invalidAction = invalidAction
        button.captureAction = captureAction
        button.isEnabled = isEnabled
        button.refreshTitle()
    }
}

final class RecorderButton: NSButton {
    var requiresModifier = true
    var shortcut = GlobalShortcut.keepAwakeDefault
    var waitingTitle = ""
    var emptyTitle: String?
    var clearAction: (() -> Void)?
    var notCapturedAction: (() -> Void)?
    var recordingChanged: ((Bool) -> Void)?
    var captureWithFlagsAction: ((GlobalShortcut, CGEventFlags) -> Void)?
    var captureModifiersAction: ((GlobalShortcutModifiers) -> Void)?
    private var modifierRecording = ModifierShortcutRecording()
    var invalidAction: (() -> Void)?
    var captureAction: ((GlobalShortcut) -> Void)?
    private var isRecording = false
    /// Modifiers went down with no key since; if they come back up empty,
    /// something upstream consumed the key.
    private var awaitingKeyForHeldModifiers = false
    private var observers: [NSObjectProtocol] = []

    override var acceptsFirstResponder: Bool { true }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        guard isRecording else { return }
        if Thread.isMainThread {
            ShortcutRecordingTap.end()
            ShortcutCapture.end()
        } else {
            DispatchQueue.main.async {
                ShortcutRecordingTap.end()
                ShortcutCapture.end()
            }
        }
    }

    @objc func beginRecording() {
        guard isEnabled, !isRecording else { return }
        // Take the keyboard first, or nothing could end the recording.
        if window?.firstResponder !== self {
            guard window?.makeFirstResponder(self) == true else { return }
        }
        isRecording = true
        awaitingKeyForHeldModifiers = false
        modifierRecording = ModifierShortcutRecording()
        ShortcutCapture.begin()
        // The tap stops the combination from triggering elsewhere; without
        // Accessibility the view events below still record.
        ShortcutRecordingTap.begin { [weak self] keyCode, modifiers, flags in
            guard let self, self.isRecording else { return }
            self.handleRecordingKey(keyCode: keyCode, modifiers: modifiers, flags: flags)
        }
        observeExits()
        refreshTitle()
        recordingChanged?(true)
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        awaitingKeyForHeldModifiers = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        ShortcutRecordingTap.end()
        ShortcutCapture.end()
        refreshTitle()
        recordingChanged?(false)
    }

    /// Modifier combinations arrive here, before the app's menu can act on them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        handleRecordingKey(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        handleRecordingKey(event)
    }

    override func flagsChanged(with event: NSEvent) {
        guard isRecording else {
            super.flagsChanged(with: event)
            return
        }
        let modifiers = GlobalShortcutModifiers(eventFlags: event.modifierFlags)
        if let captureModifiersAction {
            let unsupported = event.modifierFlags.contains(.function)
            let captured = modifierRecording.flagsChanged(modifiers, hasUnsupportedModifier: unsupported)
            if unsupported {
                invalidAction?()
                return
            }
            if let captured {
                guard captured.isValidWindowDirectionalTrigger else {
                    invalidAction?()
                    return
                }
                stopRecording()
                captureModifiersAction(captured)
            }
            return
        }
        if modifiers.hasPrimaryModifier {
            awaitingKeyForHeldModifiers = true
        } else if modifiers.isEmpty, awaitingKeyForHeldModifiers {
            awaitingKeyForHeldModifiers = false
            notCapturedAction?()
        }
    }

    override func resignFirstResponder() -> Bool {
        stopRecording()
        return super.resignFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopRecording() }
    }

    private func handleRecordingKey(_ event: NSEvent) {
        handleRecordingKey(keyCode: Int64(event.keyCode),
                           modifiers: GlobalShortcutModifiers(eventFlags: event.modifierFlags),
                           flags: CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)))
    }

    private func handleRecordingKey(keyCode: Int64, modifiers: GlobalShortcutModifiers,
                                    flags: CGEventFlags) {
        awaitingKeyForHeldModifiers = false
        modifierRecording.keyPressed()

        if keyCode == Int64(kVK_Escape), !modifiers.hasPrimaryModifier {
            stopRecording()
            return
        }
        if GlobalShortcut.clearsShortcut(keyCode: keyCode, modifiers: modifiers) {
            guard let clearAction else { return }
            stopRecording()
            clearAction()
            return
        }
        let captured = GlobalShortcut(keyCode: keyCode, modifiers: modifiers)
        // Fn on a letter can't be saved; function/navigation keys carry Fn intrinsically.
        if flags.contains(.maskSecondaryFn),
           !captured.syntheticEventFlags.contains(.maskSecondaryFn) {
            invalidAction?()
            return
        }
        guard requiresModifier ? captured.isValid : captured.hasPrintableKey else {
            NSSound.beep()
            invalidAction?()
            return
        }
        shortcut = captured
        stopRecording()
        if let captureWithFlagsAction {
            captureWithFlagsAction(captured, flags)
        } else {
            captureAction?(captured)
        }
    }

    private func observeExits() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            self?.stopRecording()
        })
        if let window {
            observers.append(center.addObserver(forName: NSWindow.willCloseNotification,
                                                object: window, queue: .main) { [weak self] _ in
                self?.stopRecording()
            })
        }
    }

    func refreshTitle() {
        if isRecording {
            title = waitingTitle
        } else {
            title = emptyTitle ?? shortcut.displayString
        }
    }
}

struct ShortcutPreferenceRow: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var superKey = SuperKeyService.shared

    private let role: GlobalShortcutRole
    private let isEnabled: Bool
    private let label: String?
    private let symbolName: String?
    private let contextLabel: String?
    private let statusText: String?
    private let statusIsActive: Bool
    private let showsSuperKeyAlternative: Bool
    private let superKeyModifiers: GlobalShortcutModifiers
    private let includeInactiveConflicts: Bool
    private let reservesClearButtonSpace: Bool
    private let onChange: () -> Void
    private let additionalConflict: (GlobalShortcut) -> String?
    @AppStorage private var rawValue: String
    @State private var errorText: String?
    @State private var isRecording = false
    @State private var pendingTakeOver: GlobalShortcut?
    /// Another live shortcut on this row's combination.
    @State private var liveClash: String?

    init(role: GlobalShortcutRole,
         isEnabled: Bool = true,
         label: String? = nil,
         symbolName: String? = nil,
         contextLabel: String? = nil,
         statusText: String? = nil,
         statusIsActive: Bool = false,
         showsSuperKeyAlternative: Bool = false,
         superKeyModifiers: GlobalShortcutModifiers = .validMask,
         includeInactiveConflicts: Bool = true,
         reservesClearButtonSpace: Bool = false,
         additionalConflict: @escaping (GlobalShortcut) -> String? = { _ in nil },
         onChange: @escaping () -> Void) {
        self.role = role
        self.isEnabled = isEnabled
        self.label = label
        self.symbolName = symbolName
        self.contextLabel = contextLabel
        self.statusText = statusText
        self.statusIsActive = statusIsActive
        self.showsSuperKeyAlternative = showsSuperKeyAlternative
        self.superKeyModifiers = superKeyModifiers
        self.includeInactiveConflicts = includeInactiveConflicts
        self.reservesClearButtonSpace = reservesClearButtonSpace
        self.additionalConflict = additionalConflict
        self.onChange = onChange
        _rawValue = AppStorage(wrappedValue: role.defaultShortcut.storageValue, role.storageKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 8) {
                ShortcutRowLabel(title: label ?? l10n.s.shelfHotkeyLabel,
                                 symbolName: symbolName,
                                 contextLabel: contextLabel,
                                 statusText: statusText,
                                 statusIsActive: statusIsActive)
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 8) {
                        ShortcutRecorderButton(shortcut: pendingTakeOver ?? shortcut,
                                               isEnabled: isEnabled,
                                               waitingTitle: l10n.s.shortcutPressKeys,
                                               emptyTitle: role.supportsClearing && assignedShortcut == nil
                                                   && pendingTakeOver == nil ? l10n.s.shortcutNone : nil,
                                               clearAction: role.supportsClearing ? clear : nil,
                                               notCapturedAction: { errorText = l10n.s.shortcutNotCaptured },
                                               recordingChanged: { recording in
                                                   isRecording = recording
                                                   if recording {
                                                       errorText = nil
                                                       pendingTakeOver = nil
                                                   }
                                               },
                                               invalidAction: {
                                                   errorText = l10n.s.shortcutInvalid
                                               },
                                               captureAction: save)
                            .frame(width: 108)
                            .disabled(!isEnabled)
                        if role.supportsClearing {
                            Button(action: clear) {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(!isEnabled || assignedShortcut == nil)
                            .help(l10n.s.shortcutClear)
                            .accessibilityLabel(l10n.s.shortcutClear)
                        } else if reservesClearButtonSpace {
                            // Keep recorders aligned with rows that have a clear button.
                            Image(systemName: "xmark.circle.fill")
                                .hidden()
                                .accessibilityHidden(true)
                        }
                        Button(l10n.s.shortcutReset, action: reset)
                        .disabled(!isEnabled || (assignedShortcut == role.defaultShortcut))
                    }
                    if let alternative = superKeyAlternative {
                        Text(String(format: FeatureStrings.shortcuts(l10n.language)
                            .superKeyAlternativeFormat, alternative))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(alternative)
                    }
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if isRecording {
                Text(ShortcutRecordingCaption.text(l10n.s, canClear: role.supportsClearing))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let liveClash, pendingTakeOver == nil {
                Text(liveClash)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let pendingTakeOver {
                SystemShortcutTakeOverOffer(shortcut: pendingTakeOver,
                                            onAccept: {
                                                rawValue = pendingTakeOver.storageValue
                                                SystemShortcutTakeover.setTakeOver(role.storageKey, true)
                                                self.pendingTakeOver = nil
                                                onChange()
                                            },
                                            onDismiss: {
                                                self.pendingTakeOver = nil
                                                errorText = String(format: l10n.s.shortcutConflictFormat, "macOS")
                                            })
            }
        }
        .onChange(of: l10n.language) { _, _ in
            errorText = nil
            refreshLiveClash()
        }
        .onAppear(perform: refreshLiveClash)
        // Toggles elsewhere can create clashes, so watch preferences.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)) { _ in refreshLiveClash() }
    }

    private func refreshLiveClash() {
        let message = role.liveClash().map { String(format: l10n.s.shortcutConflictFormat, $0.title) }
        if liveClash != message { liveClash = message }
    }

    private var shortcut: GlobalShortcut {
        GlobalShortcut(storageValue: rawValue) ?? role.defaultShortcut
    }

    private var assignedShortcut: GlobalShortcut? {
        role.assignedShortcut(storedValue: { _ in rawValue })
    }

    private func clear() {
        guard role.supportsClearing else { return }
        rawValue = GlobalShortcutRole.clearedShortcutStorageValue
        errorText = nil
        pendingTakeOver = nil
        SystemShortcutTakeover.setTakeOver(role.storageKey, false)
        onChange()
    }

    private func reset() {
        // The default may now belong to another action, so check it like a capture.
        pendingTakeOver = nil
        save(role.defaultShortcut)
    }

    private var superKeyAlternative: String? {
        guard showsSuperKeyAlternative, let assignedShortcut else { return nil }
        return assignedShortcut.superKeyAlternative(
            sourceLabel: FeatureStrings.superKey(l10n.language).sourceLabel(superKey.source),
            superKeyModifiers: superKeyModifiers)
    }

    private func save(_ shortcut: GlobalShortcut) {
        if let conflict = GlobalShortcutRole.claimant(for: shortcut,
                                                      excluding: .role(role),
                                                      includeInactive: includeInactiveConflicts) {
            errorText = String(format: l10n.s.shortcutConflictFormat, conflict.title)
            return
        }
        if let conflict = additionalConflict(shortcut) {
            errorText = String(format: l10n.s.shortcutConflictFormat, conflict)
            return
        }
        // Roles without a take-over refuse macOS combinations outright.
        if !role.supportsTakeOver, shortcut.conflictsWithSystemShortcut(for: role) {
            errorText = String(format: l10n.s.shortcutConflictFormat, "macOS")
            return
        }
        switch SystemShortcutTakeoverSupport.recorderDecision(
            shortcut: shortcut,
            conflictsWithMacOS: role.supportsTakeOver
                && SystemShortcutTakeover.conflictsWithMacOS(shortcut, for: role),
            takenOver: SystemShortcutTakeover.isTakenOver(role.storageKey),
            current: GlobalShortcut(storageValue: rawValue)) {
        case .offer:
            pendingTakeOver = shortcut
            errorText = nil
            return
        case .save(let clearTakeOver):
            rawValue = shortcut.storageValue
            errorText = nil
            if clearTakeOver { SystemShortcutTakeover.setTakeOver(role.storageKey, false) }
        }
        onChange()
    }
}

struct ShortcutRowLabel: View {
    let title: String
    let symbolName: String?
    let contextLabel: String?
    let statusText: String?
    let statusIsActive: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            if let symbolName {
                Image(systemName: symbolName)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if contextLabel != nil || statusText != nil {
                    HStack(spacing: 5) {
                        if let contextLabel {
                            Text(contextLabel)
                        }
                        if contextLabel != nil, statusText != nil {
                            Text("•")
                        }
                        if let statusText {
                            Circle()
                                .fill(statusIsActive ? Color.green : Color.secondary)
                                .frame(width: 5, height: 5)
                            Text(statusText)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}
