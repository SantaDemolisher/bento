// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Carbon.HIToolbox
import Foundation

/// One Carbon global hotkey, with the lifecycle every shortcut shares. It needs
/// no Accessibility permission.
final class QuickToolHotkey {
    private static var instances: [UInt32: QuickToolHotkey] = [:]
    private static var sharedHandler: EventHandlerRef?

    private let hotKeyID: UInt32
    private var registeredID: UInt32?
    private var hotKeyRef: EventHotKeyRef?
    private(set) var registeredShortcut: GlobalShortcut?
    /// The key the registered combination is stored under, so the take-over
    /// hears about this hotkey coming and going.
    private var claimedKey: String?
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var isRegistered: Bool { hotKeyRef != nil }

    init(id: UInt32) {
        hotKeyID = id
    }

    /// Follows the shortcut saved for a role; a cleared one registers nothing.
    @discardableResult
    func sync(_ role: GlobalShortcutRole, enabled: Bool) -> Bool {
        let shortcut = role.assignedShortcut()
        return sync(enabled: enabled && shortcut != nil, shortcut: shortcut ?? role.defaultShortcut,
                    storageKey: role.storageKey)
    }

    /// Applies the wanted state; returns false when macOS refused the
    /// registration (combination taken by another app). Without a key to claim
    /// it under, a shortcut macOS also uses is never taken over.
    @discardableResult
    func sync(enabled: Bool, shortcut: GlobalShortcut, storageKey: String?) -> Bool {
        guard enabled else {
            unregister()
            return true
        }
        if hotKeyRef != nil, registeredShortcut == shortcut {
            return true
        }
        unregister()
        Self.installSharedHandlerIfNeeded()
        guard Self.sharedHandler != nil else { return false }
        // Reordering radial profiles can reuse a preferred ID still held by a live profile.
        var availableID = hotKeyID
        while Self.instances[availableID] != nil { availableID &+= 1 }
        let id = EventHotKeyID(signature: 0x5655_5154, id: availableID) // 'VUQT'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.carbonKeyCode,
                                         shortcut.carbonModifiers,
                                         id, GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else {
            registeredShortcut = nil
            return false
        }
        registeredID = availableID
        Self.instances[availableID] = self
        hotKeyRef = ref
        registeredShortcut = shortcut
        claimedKey = storageKey
        if let storageKey { SystemShortcutTakeover.claim(storageKey, shortcut: shortcut) }
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let claimedKey {
            SystemShortcutTakeover.release(claimedKey)
        }
        claimedKey = nil
        hotKeyRef = nil
        registeredShortcut = nil
        if let registeredID { Self.instances.removeValue(forKey: registeredID) }
        registeredID = nil
    }

    /// Releases every key at once, for the moment a shortcut field is listening
    /// and the combination being typed must reach it instead of firing a tool,
    /// even one a feature already uses. Each owner registers again on its next
    /// `sync`.
    static func unregisterAll() {
        for instance in instances.values { instance.unregister() }
    }

    private static func installSharedHandlerIfNeeded() {
        guard sharedHandler == nil else { return }
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        // Every handler sees every hotkey: one that is not ours goes back
        // unhandled, for the others to see.
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ -> OSStatus in
            var id = EventHotKeyID()
            if let event {
                GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                  EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
            }
            guard id.signature == 0x5655_5154,
                  let event, let instance = QuickToolHotkey.instances[id.id]
            else { return OSStatus(eventNotHandledErr) }
            let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            guard !released || instance.onRelease != nil else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async {
                if released { instance.onRelease?() } else { instance.onPress?() }
            }
            return noErr
        }, specs.count, &specs, nil, &sharedHandler)
    }
}
