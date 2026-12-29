// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox

/// Secure Event Input stops every key press from reaching the tap, though
/// modifier changes still arrive. Carbon hotkeys stand in for the switcher's
/// shortcuts meanwhile, and guard Q and W while one of them is held.
final class SwitcherSecureInputHotKeys {
    private typealias Registrations = [UInt32: (ref: EventHotKeyRef, shortcut: GlobalShortcut)]
    private static let triggerSignature: OSType = 0x5655_5357
    private static let actionSignature: OSType = 0x5655_5341

    /// Adds and removes one system-wide hotkey; tests keep theirs in memory.
    struct Registrar {
        var add: (GlobalShortcut, EventHotKeyID) -> EventHotKeyRef? = { shortcut, id in
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.carbonKeyCode, shortcut.carbonModifiers, id,
                                             GetEventDispatcherTarget(), 0, &ref)
            return status == noErr ? ref : nil
        }
        var remove: (EventHotKeyRef) -> Void = { UnregisterEventHotKey($0) }
        var listen: (SwitcherSecureInputHotKeys) -> Bool = { $0.installHandler() }
    }

    private let registrar: Registrar
    var onPress: ((GlobalShortcut) -> Void)?
    private var triggers: Registrations = [:]
    private var actions: [GlobalShortcut: EventHotKeyRef] = [:]
    private var guardedModifiers: Set<GlobalShortcutModifiers> = []
    private var handler: EventHandlerRef?

    init(registrar: Registrar = Registrar()) { self.registrar = registrar }

    var isEmpty: Bool { triggers.isEmpty }
    var shortcuts: Set<GlobalShortcut> { Set(triggers.values.map(\.shortcut)) }

    /// Registers every shortcut or none.
    func register(_ shortcuts: [GlobalShortcut]) {
        unregister()
        if registrar.listen(self) { triggers = register(shortcuts, signature: Self.triggerSignature) ?? [:] }
    }

    func unregister() {
        releaseActions()
        for (ref, _) in triggers.values { registrar.remove(ref) }
        triggers = [:]
    }

    /// Q/W remain unavailable under secure input, but must never fall through
    /// to the password app while a different app is selected in our panel.
    func guardActions(for shortcut: GlobalShortcut) -> Bool {
        if guardedModifiers.contains(shortcut.modifiers) { return true }
        // A queued trigger can replace an opening after its modifier is
        // released. Keep both chords protected until all ownership ends.
        let wanted = SwitcherShortcuts.secureInputActions(for: shortcut, excluding: shortcuts.union(actions.keys))
        guard !isEmpty, let added = register(wanted, signature: Self.actionSignature,
                                             firstID: UInt32(actions.count + 1)) else { return false }
        for (ref, shortcut) in added.values { actions[shortcut] = ref }
        guardedModifiers.insert(shortcut.modifiers)
        return true
    }

    func releaseActions() {
        for ref in actions.values { registrar.remove(ref) }
        actions = [:]
        guardedModifiers = []
    }

    private func register(_ shortcuts: [GlobalShortcut], signature: OSType, firstID: UInt32 = 1) -> Registrations? {
        SwitcherShortcuts.registerAll(shortcuts, register: { [registrar] shortcut, id in
            registrar.add(shortcut, EventHotKeyID(signature: signature, id: firstID + id - 1))
        }, unregister: registrar.remove)
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            if id.signature == SwitcherSecureInputHotKeys.actionSignature { return noErr }
            guard id.signature == SwitcherSecureInputHotKeys.triggerSignature
            else { return OSStatus(eventNotHandledErr) }
            let hotKeys = Unmanaged<SwitcherSecureInputHotKeys>.fromOpaque(userData).takeUnretainedValue()
            if let shortcut = hotKeys.triggers[id.id]?.shortcut { hotKeys.onPress?(shortcut) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        return status == noErr && handler != nil
    }
}
