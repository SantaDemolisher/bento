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

/// One saved shortcut a row can record: where it is kept, and who has a say.
struct ShortcutSlot {
    let key: String
    let fallback: GlobalShortcut?
    /// Whether the shortcut may be removed for good, not just replaced.
    var canClear = true
    /// Whether the recorder may offer to take a combination over from macOS.
    /// A slot that cannot refuses macOS combinations outright.
    var takesOver = true
    let assigned: (_ stored: String) -> GlobalShortcut?
    /// What stands in the way of recording a combination here.
    let conflict: (GlobalShortcut) -> String?
    var macOSRole: GlobalShortcutRole?
    /// Another live shortcut on this slot's own live combination, typically
    /// after a switch elsewhere turned one of the two on.
    let liveClash: () -> String?
    let sync: () -> Void

    static func role(_ role: GlobalShortcutRole,
                     additionalConflict: @escaping (GlobalShortcut) -> String? = { _ in nil },
                     sync: @escaping () -> Void) -> ShortcutSlot {
        func inUse(by title: String) -> String { String(format: L10n.shared.s.shortcutConflictFormat, title) }
        return ShortcutSlot(
            key: role.storageKey, fallback: role.defaultShortcut, canClear: role.supportsClearing,
            takesOver: role.supportsTakeOver,
            assigned: { stored in role.assignedShortcut { _ in stored } },
            conflict: { shortcut in
                GlobalShortcutRole.claimConflictMessage(for: shortcut, excluding: .role(role))
                    ?? additionalConflict(shortcut).map(inUse)
            },
            macOSRole: role, liveClash: { role.liveClash().map { inUse(by: $0.title) } }, sync: sync)
    }

    static func windowLayout(_ action: WindowLayoutAction) -> ShortcutSlot {
        ShortcutSlot(
            key: action.shortcutKey, fallback: action.defaultShortcut,
            assigned: { WindowLayoutAction.resolvedShortcut(storedValue: $0, defaultShortcut: action.defaultShortcut) },
            conflict: { GlobalShortcutRole.claimConflictMessage(for: $0, excluding: .windowLayout(.action(action))) },
            liveClash: {
                guard UserDefaults.standard.bool(forKey: DefaultsKey.windowLayoutShortcutsEnabled),
                      let shortcut = action.savedShortcut else { return nil }
                return GlobalShortcutRole.claimConflictMessage(
                    for: shortcut, excluding: .windowLayout(.action(action)), includeInactive: false)
            },
            sync: { WindowLayoutService.shared.syncWithPreferences() })
    }
}

/// What a recorder row is in the middle of, and what each of its buttons does
/// to the saved shortcut.
struct ShortcutRecording {
    var error: String?
    var isRecording = false
    /// A macOS combination waiting for the person to say it may be taken over.
    var offered: GlobalShortcut?

    mutating func recordingChanged(_ recording: Bool) {
        isRecording = recording
        if recording { (error, offered) = (nil, nil) }
    }

    mutating func clear(_ slot: ShortcutSlot) {
        guard slot.canClear else { return }
        store(GlobalShortcutRole.clearedShortcutStorageValue, takingOver: false, in: slot)
    }

    mutating func reset(_ slot: ShortcutSlot) {
        guard let fallback = slot.fallback else { return clear(slot) }
        // The default may now belong to another action, so check it like a capture.
        offered = nil
        save(fallback, in: slot)
    }

    mutating func save(_ shortcut: GlobalShortcut, in slot: ShortcutSlot) {
        error = slot.conflict(shortcut)
        guard error == nil else { return }
        let taken = slot.takesOver ? SystemShortcutTakeover.conflictsWithMacOS(shortcut, for: slot.macOSRole)
            : shortcut.conflictsWithSystemShortcut(for: slot.macOSRole)
        guard slot.takesOver || !taken else { return refuse() }
        // The offer is the last word on a combination: every other check has
        // already passed, so accepting it writes exactly what a save writes.
        switch SystemShortcutTakeoverSupport.recorderDecision(
            shortcut: shortcut, conflictsWithMacOS: taken,
            takenOver: SystemShortcutTakeover.isTakenOver(slot.key),
            current: UserDefaults.standard.string(forKey: slot.key).flatMap(GlobalShortcut.init(storageValue:))) {
        case .offer: offered = shortcut
        case .save(let clearTakeOver):
            store(shortcut.storageValue, takingOver: clearTakeOver ? false : nil, in: slot)
        }
    }

    mutating func acceptOffer(_ slot: ShortcutSlot) {
        if let offered { store(offered.storageValue, takingOver: true, in: slot) }
    }

    mutating func refuse() {
        offered = nil
        error = String(format: L10n.shared.s.shortcutConflictFormat, "macOS")
    }

    private mutating func store(_ value: String, takingOver: Bool?, in slot: ShortcutSlot) {
        (error, offered) = (nil, nil)
        UserDefaults.standard.set(value, forKey: slot.key)
        if let takingOver { SystemShortcutTakeover.setTakeOver(slot.key, takingOver) }
        slot.sync()
    }
}

/// A label with the field that records its shortcut, the buttons that clear
/// and reset it, and whatever has to be said about the combination.
struct ShortcutRecorderRow<Label: View>: View {
    private let slot: ShortcutSlot
    private let isEnabled: Bool
    private let alignment: VerticalAlignment
    private let superKeyModifiers: GlobalShortcutModifiers?
    private let reservesClearButtonSpace: Bool
    private let label: () -> Label
    @AppStorage private var stored: String
    @ObservedObject private var superKey = SuperKeyService.shared
    @State private var recording = ShortcutRecording()
    @State private var liveClash: String?

    /// `superKeyModifiers` adds the way to press the shortcut with the Super
    /// key; `reservesClearButtonSpace` lines a row that cannot be cleared up
    /// with rows that can.
    init(_ slot: ShortcutSlot, isEnabled: Bool = true, alignment: VerticalAlignment = .top,
         superKeyModifiers: GlobalShortcutModifiers? = nil, reservesClearButtonSpace: Bool = false,
         @ViewBuilder label: @escaping () -> Label) {
        self.slot = slot
        self.isEnabled = isEnabled
        self.alignment = alignment
        self.superKeyModifiers = superKeyModifiers
        self.reservesClearButtonSpace = reservesClearButtonSpace
        self.label = label
        _stored = AppStorage(
            wrappedValue: slot.fallback?.storageValue ?? GlobalShortcutRole.clearedShortcutStorageValue, slot.key)
    }

    var body: some View {
        let s = L10n.shared.s
        let assigned = slot.assigned(stored)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: alignment, spacing: 8) {
                label()
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 8) {
                        ShortcutRecorderButton(
                            shortcut: recording.offered ?? assigned ?? .keepAwakeDefault,
                            isEnabled: isEnabled,
                            waitingTitle: s.shortcutPressKeys,
                            emptyTitle: assigned == nil && recording.offered == nil ? s.shortcutNone : nil,
                            clearAction: slot.canClear ? { recording.clear(slot) } : nil,
                            notCapturedAction: { recording.error = s.shortcutNotCaptured },
                            recordingChanged: { recording.recordingChanged($0) },
                            invalidAction: { recording.error = s.shortcutInvalid },
                            captureAction: { recording.save($0, in: slot) })
                            .frame(width: 108)
                            .disabled(!isEnabled)
                        if slot.canClear || reservesClearButtonSpace {
                            Button { recording.clear(slot) } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(!isEnabled || assigned == nil)
                            .help(s.shortcutClear)
                            .accessibilityLabel(s.shortcutClear)
                            .opacity(slot.canClear ? 1 : 0)
                            .allowsHitTesting(slot.canClear)
                            .accessibilityHidden(!slot.canClear)
                        }
                        Button(s.shortcutReset) { recording.reset(slot) }
                            .disabled(!isEnabled || assigned == slot.fallback)
                    }
                    if let alternative = superKeyAlternative(to: assigned) {
                        Text(String(format: FeatureStrings.shortcuts(L10n.shared.language)
                            .superKeyAlternativeFormat, alternative))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(alternative)
                    }
                }
            }
            if let error = recording.error {
                Text(error).captionStyle(.orange)
            } else if recording.isRecording {
                Text(ShortcutRecordingCaption.text(s, canClear: slot.canClear)).captionStyle()
            } else if let liveClash, isEnabled, recording.offered == nil {
                Text(liveClash).captionStyle(.orange)
            }
            if let offered = recording.offered {
                SystemShortcutTakeOverOffer(shortcut: offered, onAccept: { recording.acceptOffer(slot) },
                                            onDismiss: { recording.refuse() })
            }
        }
        .onAppear { liveClash = slot.liveClash() }
        // Toggles elsewhere can create clashes, so watch preferences.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)) { _ in
            let clash = slot.liveClash()
            if liveClash != clash { liveClash = clash }
        }
    }

    private func superKeyAlternative(to shortcut: GlobalShortcut?) -> String? {
        guard let superKeyModifiers else { return nil }
        return shortcut?.superKeyAlternative(
            sourceLabel: FeatureStrings.superKey(L10n.shared.language).sourceLabel(superKey.source),
            superKeyModifiers: superKeyModifiers)
    }
}

/// The recorder for one of Bento's own shortcuts, named `label` or "Shortcut".
struct ShortcutPreferenceRow: View {
    let role: GlobalShortcutRole
    var isEnabled = true
    var label: String?
    var symbolName: String?
    var alignment: VerticalAlignment = .top
    var additionalConflict: (GlobalShortcut) -> String? = { _ in nil }
    let onChange: () -> Void

    var body: some View {
        ShortcutRecorderRow(.role(role, additionalConflict: additionalConflict, sync: onChange),
                            isEnabled: isEnabled, alignment: alignment) {
            HStack(alignment: .top, spacing: 7) {
                if let symbolName {
                    Image(systemName: symbolName).foregroundStyle(Color.accentColor).frame(width: 18)
                }
                Text(label ?? L10n.shared.s.shelfHotkeyLabel)
            }
        }
    }
}

/// A shortcut's or a group's name with its icon and whether it works now.
struct ShortcutRowLabel: View {
    let title: String
    let symbolName: String
    var contextLabel: String?
    let isActive: Bool

    var body: some View {
        let text = FeatureStrings.shortcuts(L10n.shared.language)
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbolName).foregroundStyle(Color.accentColor).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                HStack(spacing: 5) {
                    if let contextLabel {
                        Text(contextLabel)
                        Text("•")
                    }
                    Circle().fill(isActive ? Color.green : .secondary).frame(width: 5, height: 5)
                    Text(isActive ? text.active : text.inactive)
                }
                .captionStyle()
            }
        }
    }
}
