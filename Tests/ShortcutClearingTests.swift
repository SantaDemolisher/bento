// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import Foundation

/// The generator supplies the production recording steps, registrars, takeover,
/// recording lifecycle, snippet sync and backup import. Only OS calls, windows
/// and unrelated feature services are doubles. No real hotkey or tap is installed.
/// Native SwiftUI rendering and physical keyboard delivery remain integration checks.
enum ShortcutClearingTests {
    /// The process's own saved settings: TestIsolation names the process apart.
    static let domain = ProcessInfo.processInfo.processName

    typealias EventHotKeyRef = Int
    typealias EventHandlerRef = Int

    struct RegisteredKey: Equatable {
        let code: UInt32
        let modifiers: UInt32
        init(_ shortcut: GlobalShortcut) {
            code = shortcut.carbonKeyCode
            modifiers = shortcut.carbonModifiers
        }
        init(code: UInt32, modifiers: UInt32) {
            self.code = code
            self.modifiers = modifiers
        }
    }
    static var registrations: [Int: RegisteredKey] = [:]
    static var nextReference = 0
    static var registrationAttempts = 0
    static var refuseRegistration = false
    static var refuseHandler = false

    static func GetEventDispatcherTarget() -> Int { 0 }
    @discardableResult
    static func InstallEventHandler<Spec>(_ target: Int,
                                   _ handler: @escaping (Int?, Int?, UnsafeMutableRawPointer?) -> OSStatus,
                                   _ count: Int, _ spec: inout Spec,
                                   _ data: UnsafeMutableRawPointer?, _ ref: inout EventHandlerRef?) -> OSStatus {
        guard !refuseHandler else { return OSStatus(-1) }
        ref = 1
        return noErr
    }
    static func GetEventKind(_ event: Int) -> UInt32 { UInt32(event) }
    static func RemoveEventHandler(_ ref: EventHandlerRef) {}

    @discardableResult
    static func GetEventParameter(_ event: Int, _ name: EventParamName, _ type: EventParamType,
                                 _ actualType: UnsafeMutablePointer<EventParamType>?, _ size: Int,
                                 _ actualSize: UnsafeMutablePointer<Int>?, _ id: inout EventHotKeyID) -> OSStatus {
        noErr
    }
    static func RegisterEventHotKey(_ code: UInt32, _ modifiers: UInt32, _ id: EventHotKeyID,
                                   _ target: Int, _ options: Int, _ ref: inout EventHotKeyRef?) -> OSStatus {
        registrationAttempts += 1
        guard !refuseRegistration else { return OSStatus(-1) }
        nextReference += 1
        registrations[nextReference] = RegisteredKey(code: code, modifiers: modifiers)
        ref = nextReference
        return noErr
    }
    @discardableResult
    static func UnregisterEventHotKey(_ ref: EventHotKeyRef) -> OSStatus {
        registrations.removeValue(forKey: ref)
        return noErr
    }
    static func isRegistered(_ shortcut: GlobalShortcut) -> Bool {
        registrations.values.contains(RegisteredKey(shortcut))
    }

    enum SymbolicHotKeys {
        static var shortcuts: [Int32: GlobalShortcut] = [:]
        static var enabled: [Int32: Bool] = [:]
        static let setEnabled: ((Int32, Bool) -> CGError)? = { id, value in
            enabled[id] = value
            return .success
        }
        static let isEnabled: ((Int32) -> Bool)? = { enabled[$0] ?? false }
        static func liveEntries() -> [LiveSystemShortcut]? {
            // A nonempty table avoids the production fallback to the real
            // macOS preferences plist. This disabled row reserves nothing.
            let unused = LiveSystemShortcut(id: 511, shortcut: .shelfDefault, enabled: false)
            return [unused] + shortcuts.map {
                LiveSystemShortcut(id: $0.key, shortcut: $0.value, enabled: enabled[$0.key] ?? false)
            }
        }
    }
    enum NSWorkspace {
        static let shared = Workspace()
        static let didWakeNotification = Notification.Name("fixture.shortcut.wake")
        final class Workspace { let notificationCenter = NotificationCenter() }
    }
    enum NSSound { static func beep() {} }

    final class Window: NSObject {
        weak var firstResponder: AnyObject?
        var acceptsFocus = true
        func makeFirstResponder(_ responder: AnyObject) -> Bool {
            guard acceptsFocus else { return false }
            firstResponder = responder
            return true
        }
    }
    class NSButton: NSObject {
        var window: Window? = Window()
        var isEnabled = true
        var title = ""
        var acceptsFirstResponder: Bool { false }
        func resignFirstResponder() -> Bool { true }
        func viewDidMoveToWindow() {}
        func performKeyEquivalent(with event: NSEvent) -> Bool { false }
        func keyDown(with event: NSEvent) {}
        func flagsChanged(with event: NSEvent) {}
    }
    enum ShortcutRecordingTap {
        static var handler: ((Int64, GlobalShortcutModifiers, CGEventFlags) -> Void)?
        static func begin(_ callback: @escaping (Int64, GlobalShortcutModifiers, CGEventFlags) -> Void) {
            handler = callback
        }
        static func end() { handler = nil }
        static func press(_ code: Int64, modifiers: GlobalShortcutModifiers = []) {
            handler?(code, modifiers, [])
        }
    }
    final class AppSwitcher {
        static let shared = AppSwitcher()
        var capturing = false
        func setCapturingShortcut(_ value: Bool) { capturing = value }
    }
    final class Suspension {
        var count = 0
        func suspendShortcut() { count += 1 }
        func suspendShortcuts() { count += 1 }
    }
    enum ShelfService { static let shared = Suspension() }
    enum ClipboardHistoryService { static let shared = Suspension() }
    enum SoundOutputSwitcher { static let shared = Suspension() }
    enum WindowLayoutService { static let shared = Suspension() }
    final class BluetoothPanelService {
        static let shared = BluetoothPanelService()
        func toggle(_ device: String) {}
    }
    final class FeatureRuntime {
        static let shared = FeatureRuntime()
        var lastSynced: [AppFeature] = []
        var onSync: ([AppFeature]) -> Void = { _ in }
        func sync(_ features: [AppFeature]) {
            lastSynced = features
            onSync(features)
        }
    }

    class LibraryState {
        let hotkey = QuickToolHotkey(id: 19)
        var shortcutRegistrationFailed = false
        var isVisible = false
        var hides = 0
        var reloads = 0
        func hide() { hides += 1; isVisible = false }
        func reloadSnippets() { reloads += 1 }
        func refreshPanelLayout() {}
    }
    /// The production row's recording state over the production slot.
    final class Row {
        let role: GlobalShortcutRole
        var additionalConflict: (GlobalShortcut) -> String? = { _ in nil }
        var recording = ShortcutRecording()
        var changes = 0
        var rawValue: String {
            get { UserDefaults.standard.string(forKey: role.storageKey) ?? role.defaultShortcut.storageValue }
            set { UserDefaults.standard.set(newValue, forKey: role.storageKey) }
        }
        init(_ role: GlobalShortcutRole) { self.role = role }

        var slot: ShortcutSlot {
            .role(role, additionalConflict: additionalConflict,
                  sync: { [self] in changes += 1; ShortcutClearingTests.sync(role) })
        }
        func clear() { recording.clear(slot) }
        func reset() { recording.reset(slot) }
        func save(_ shortcut: GlobalShortcut) { recording.save(shortcut, in: slot) }
    }

    static func sync(_ role: GlobalShortcutRole) {
        if role == .keepAwake { HotkeyManager.shared.syncWithPreferences() }
        if role == .snippetLibrary { Library.shared.syncWithPreferences() }
    }
    static func assigned(_ role: GlobalShortcutRole) -> GlobalShortcut? {
        role.assignedShortcut()
    }

    static func run(_ suite: TestSuite) {
        let defaults = UserDefaults.standard
        defaults.removePersistentDomain(forName: domain)
        let registration = defaults.volatileDomain(forName: UserDefaults.registrationDomain)
        defaults.register(defaults: Defaults.registeredDefaults)
        defaults.register(defaults: AppFeature.availabilityDefaults)
        for role in [GlobalShortcutRole.keepAwake, .snippetLibrary] {
            defaults.set(true, forKey: role.feature.availabilityKey)
            for key in role.requiredEnableKeys { defaults.set(true, forKey: key) }
        }
        let extra = QuickToolHotkey(id: 999)
        let extraShortcut = GlobalShortcut(keyCode: Int64(kVK_F18), modifiers: [.control, .shift])
        let replacement = GlobalShortcut(keyCode: Int64(kVK_F17), modifiers: [.control, .shift])
        let systemShortcut = GlobalShortcut(keyCode: Int64(kVK_ANSI_4), modifiers: [.command, .shift])
        refuseHandler = true
        suite.expect(!extra.sync(enabled: true, shortcut: extraShortcut, storageKey: "test.extra")
                     && !isRegistered(extraShortcut), "a failed event handler cannot claim a global shortcut")
        refuseHandler = false
        extra.unregister()
        let reordered = QuickToolHotkey(id: 999)
        extra.sync(enabled: true, shortcut: extraShortcut, storageKey: "test.extra")
        reordered.sync(enabled: true, shortcut: replacement, storageKey: "test.reordered")
        QuickToolHotkey.unregisterAll()
        suite.expect(!extra.isRegistered && !reordered.isRegistered,
                     "two profiles that requested the same dispatch ID both release their registrations")
        extra.unregister()
        reordered.unregister()
        FeatureRuntime.shared.onSync = { features in
            if features.contains(.keepAwake) { sync(.keepAwake) }
            if features.contains(.textSnippets) { sync(.snippetLibrary) }
            if features.contains(.colorPicker) {
                extra.sync(enabled: true, shortcut: extraShortcut, storageKey: DefaultsKey.colorPickerShortcut)
            }
        }
        defer {
            ShortcutCapture.end()
            HotkeyManager.shared.setEnabled(false)
            QuickToolHotkey.unregisterAll()
            SystemShortcutTakeover.restoreAll()
            for role in [GlobalShortcutRole.keepAwake, .snippetLibrary] {
                SystemShortcutTakeover.setTakeOver(role.storageKey, false)
            }
            FeatureRuntime.shared.onSync = { _ in }
            ShortcutRecordingTap.end()
            defaults.removePersistentDomain(forName: domain)
            defaults.setVolatileDomain(registration, forName: UserDefaults.registrationDomain)
        }

        let devices = BluetoothDeviceShortcuts.shared
        let headset = GlobalShortcut(keyCode: Int64(kVK_ANSI_U), modifiers: [.control, .shift, .command])
        let speaker = GlobalShortcut(keyCode: Int64(kVK_ANSI_I), modifiers: [.control, .shift, .command])
        devices.set(headset, for: "headset")
        devices.set(speaker, for: "speaker")
        devices.sync(enabled: true)
        suite.expect(isRegistered(headset) && isRegistered(speaker), "both Bluetooth device shortcuts are registered")
        let bluetoothCapture = RecorderButton()
        bluetoothCapture.beginRecording()
        suite.expect(!isRegistered(headset) && !isRegistered(speaker),
                     "an ordinary shortcut field frees every Bluetooth combination for local recording")
        devices.set(nil, for: "headset")
        suite.expect(!isRegistered(speaker), "a device edit cannot bring its shortcut back during recording")
        bluetoothCapture.stopRecording()
        suite.expect(!isRegistered(headset) && isRegistered(speaker),
                     "ending recording restores only the Bluetooth shortcuts still assigned")
        devices.sync(enabled: false)
        devices.set(nil, for: "speaker")

        for role in [GlobalShortcutRole.keepAwake, .snippetLibrary] {
            let other: GlobalShortcutRole = role == .keepAwake ? .snippetLibrary : .keepAwake
            let row = Row(role)
            let otherRow = Row(other)
            row.rawValue = "invalid"
            sync(role)
            suite.expect(isRegistered(role.defaultShortcut),
                         "\(role) corrupt preferences retain the production fallback")
            row.reset()
            otherRow.reset()
            extra.sync(enabled: true, shortcut: extraShortcut, storageKey: DefaultsKey.colorPickerShortcut)
            let attempts = registrationAttempts
            sync(role)
            suite.expect(registrationAttempts == attempts && isRegistered(role.defaultShortcut),
                         "\(role) sync keeps one existing registration")

            // This is the same action wired to X. Clearing must keep the feature on.
            Library.shared.isVisible = true
            let hides = Library.shared.hides
            row.recording.offered = replacement
            row.recording.error = "old error"
            row.clear()
            suite.expect(assigned(role) == nil && !isRegistered(role.defaultShortcut)
                         && row.recording.error == nil && row.recording.offered == nil,
                         "\(role) X clears the preference, registration and pending row state")
            suite.expect(role.requiredEnableKeys.allSatisfy { defaults.bool(forKey: $0) }
                         && Library.shared.isVisible && Library.shared.hides == hides
                         && isRegistered(other.defaultShortcut) && isRegistered(extraShortcut),
                         "\(role) clear keeps the feature, visible library and other shortcuts available")
            let clearedAttempts = registrationAttempts
            sync(role)
            suite.expect(registrationAttempts == clearedAttempts,
                         "\(role) repeated sync never registers a cleared fallback")
            for key in role.requiredEnableKeys { defaults.set(false, forKey: key) }
            sync(role)
            for key in role.requiredEnableKeys { defaults.set(true, forKey: key) }
            sync(role)
            defaults.set(false, forKey: role.feature.availabilityKey)
            sync(role)
            defaults.set(true, forKey: role.feature.availabilityKey)
            sync(role)
            suite.expect(assigned(role) == nil && registrationAttempts == clearedAttempts,
                         "\(role) stays cleared across enable and feature availability changes")

            // What the next launch reads.
            let saved = defaults.persistentDomain(forName: domain) ?? [:]
            suite.expect(saved[role.storageKey] is String
                         && role.assignedShortcut(storedValue: { saved[$0] as? String }) == nil,
                         "\(role) remains cleared for a fresh preferences reader")
            let payload = SettingsBackupSupport.payload(appVersion: "test") { defaults.object(forKey: $0) }
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
                let decoded = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                if let decoded, let restored = SettingsBackupSupport.sanitizedSettings(from: decoded) {
                    row.reset()
                    Backup.apply(settings: restored)
                    sync(role)
                    suite.expect(assigned(role) == nil && !isRegistered(role.defaultShortcut),
                                 "\(role) backup import removes an intervening assignment and releases its key")
                } else {
                    suite.expect(false, "\(role) exported backup can be decoded and validated")
                }
            } catch {
                suite.expect(false, "\(role) backup serializes without error \(error)")
            }

            // Once another feature uses the freed key, Reset must not steal it.
            otherRow.save(role.defaultShortcut)
            suite.expect(assigned(other) == role.defaultShortcut && isRegistered(role.defaultShortcut),
                         "another feature can use \(role)'s cleared combination")
            let beforeRejectedReset = row.changes
            row.reset()
            suite.expect(assigned(role) == nil && row.recording.error != nil && row.changes == beforeRejectedReset
                         && isRegistered(role.defaultShortcut),
                         "\(role) reset rejects an occupied default without changing either binding")
            otherRow.reset()
            row.reset()
            suite.expect(assigned(role) == role.defaultShortcut && isRegistered(role.defaultShortcut)
                         && row.recording.error == nil,
                         "\(role) reset restores a free default")
            row.save(replacement)
            suite.expect(assigned(role) == replacement && isRegistered(replacement)
                         && !isRegistered(role.defaultShortcut),
                         "\(role) replacement releases its previous combination")
            row.additionalConflict = { _ in "window layout" }
            row.reset()
            suite.expect(assigned(role) == replacement && row.recording.error != nil && isRegistered(replacement),
                         "\(role) reset respects the caller's additional conflict check")
            row.additionalConflict = { _ in nil }
            SymbolicHotKeys.shortcuts = [28: role.defaultShortcut]
            SymbolicHotKeys.enabled = [28: true]
            row.reset()
            suite.expect(assigned(role) == replacement && row.recording.offered == role.defaultShortcut
                         && isRegistered(replacement) && SymbolicHotKeys.enabled[28] == true,
                         "\(role) reset offers a macOS takeover without dropping the current binding")
            row.recording.recordingChanged(true)
            suite.expect(row.recording.offered == nil && row.recording.isRecording,
                         "\(role) recording again withdraws the macOS offer")
            row.recording.recordingChanged(false)
            row.reset()
            row.additionalConflict = { _ in "window layout" }
            row.reset()
            suite.expect(row.recording.offered == nil && row.recording.error != nil,
                         "\(role) a refused reset withdraws the macOS offer")
            row.additionalConflict = { _ in nil }
            SymbolicHotKeys.shortcuts = [:]
            SymbolicHotKeys.enabled = [:]

            // Registration failure is a system result, not an assignment to revive on clear.
            row.clear()
            refuseRegistration = true
            row.reset()
            suite.expect(role == .keepAwake ? HotkeyManager.shared.registrationFailed
                         : Library.shared.shortcutRegistrationFailed,
                         "\(role) reports a refused registration")
            row.clear()
            suite.expect(!HotkeyManager.shared.registrationFailed && !Library.shared.shortcutRegistrationFailed,
                         "\(role) clear removes the stale registration error")
            refuseRegistration = false

            // Exercise real takeover ownership against a fake WindowServer table.
            SymbolicHotKeys.shortcuts = [28: systemShortcut]
            SymbolicHotKeys.enabled = [28: true]
            row.rawValue = systemShortcut.storageValue
            SystemShortcutTakeover.setTakeOver(role.storageKey, true)
            sync(role)
            suite.expect(SymbolicHotKeys.enabled[28] == false && isRegistered(systemShortcut),
                         "\(role) takes over only after registering its handler")
            SystemShortcutTakeover.setWanted([28], for: "other-owner")
            row.clear()
            suite.expect(!isRegistered(systemShortcut) && !SystemShortcutTakeover.isTakenOver(role.storageKey)
                         && SymbolicHotKeys.enabled[28] == false,
                         "\(role) clear drops its registration and opt-in while preserving another owner")
            SystemShortcutTakeover.setWanted([], for: "other-owner")
            suite.expect(SymbolicHotKeys.enabled[28] == true
                         && defaults.object(forKey: DefaultsKey.systemShortcutsSuppressed) == nil,
                         "the last release restores the macOS key and clears the crash marker")
            row.rawValue = systemShortcut.storageValue
            SystemShortcutTakeover.setTakeOver(role.storageKey, true)
            row.save(replacement)
            suite.expect(assigned(role) == replacement && !SystemShortcutTakeover.isTakenOver(role.storageKey),
                         "\(role) saving a free combination ends an earlier takeover")
            row.rawValue = systemShortcut.storageValue
            SymbolicHotKeys.enabled[28] = false
            SystemShortcutTakeover.setTakeOver(role.storageKey, true)
            sync(role)
            row.clear()
            suite.expect(SymbolicHotKeys.enabled[28] == false,
                         "\(role) clear never enables a macOS shortcut that was already disabled")
            SymbolicHotKeys.shortcuts = [:]
            SymbolicHotKeys.enabled = [:]

            row.reset()
            let recorder = RecorderButton()
            recorder.shortcut = role.defaultShortcut
            recorder.clearAction = row.clear
            recorder.captureAction = row.save
            var invalidCaptures = 0
            recorder.invalidAction = { invalidCaptures += 1 }
            for key in [kVK_Delete, kVK_ForwardDelete] {
                row.reset()
                let holders = [ShelfService.shared, ClipboardHistoryService.shared,
                               SoundOutputSwitcher.shared, WindowLayoutService.shared]
                let suspensionCounts = holders.map(\.count)
                recorder.beginRecording()
                suite.expect(ShortcutCapture.isCapturing && registrations.isEmpty && AppSwitcher.shared.capturing
                             && holders.map(\.count) == suspensionCounts.map { $0 + 1 },
                             "recording \(role) suspends both registrars and every other shortcut holder")
                ShortcutRecordingTap.press(Int64(key))
                suite.expect(!ShortcutCapture.isCapturing && ShortcutRecordingTap.handler == nil
                             && assigned(role) == nil && !isRegistered(role.defaultShortcut)
                             && isRegistered(other.defaultShortcut) && isRegistered(extraShortcut),
                             "\(role) deletion key \(key) clears through the recorder and restores unrelated shortcuts")
            }
            recorder.beginRecording()
            ShortcutRecordingTap.press(Int64(kVK_ANSI_A))
            suite.expect(invalidCaptures == 1 && assigned(role) == nil && ShortcutCapture.isCapturing,
                         "\(role) rejects a bare letter without changing a cleared assignment")
            ShortcutRecordingTap.press(replacement.keyCode, modifiers: replacement.modifiers)
            suite.expect(assigned(role) == replacement && isRegistered(replacement) && !ShortcutCapture.isCapturing,
                         "\(role) records a replacement after clearing")
            recorder.beginRecording()
            ShortcutRecordingTap.handler?(Int64(kVK_ANSI_A), [.command], [.maskCommand, .maskSecondaryFn])
            suite.expect(invalidCaptures == 2 && ShortcutCapture.isCapturing,
                         "a Globe-modified letter cannot silently replace a shortcut with the plain combination")
            recorder.stopRecording()
            let modifiedDelete = GlobalShortcut(keyCode: Int64(kVK_Delete), modifiers: [.control])
            recorder.beginRecording()
            ShortcutRecordingTap.press(modifiedDelete.keyCode, modifiers: modifiedDelete.modifiers)
            suite.expect(assigned(role) == modifiedDelete && isRegistered(modifiedDelete),
                         "\(role) Control Delete remains an assignable shortcut")
            row.save(replacement)

            let exits: [(String, (RecorderButton) -> Void)] = [
                ("escape", { _ in ShortcutRecordingTap.press(Int64(kVK_Escape)) }),
                ("focus loss", { _ = $0.resignFirstResponder() }),
                ("window removal", { $0.window = nil; $0.viewDidMoveToWindow() }),
                ("window close", { NotificationCenter.default.post(name: NSWindow.willCloseNotification,
                                                                    object: $0.window) }),
                ("app deactivation", { _ in NotificationCenter.default.post(
                    name: NSApplication.didResignActiveNotification, object: nil) }),
            ]
            for (name, cancel) in exits {
                let field = RecorderButton()
                var capturesAfterExit = 0
                field.clearAction = { capturesAfterExit += 1 }
                field.captureAction = { _ in capturesAfterExit += 1 }
                field.beginRecording()
                let delayedDelivery = ShortcutRecordingTap.handler
                cancel(field)
                delayedDelivery?(Int64(kVK_Delete), [], [])
                suite.expect(!ShortcutCapture.isCapturing && !AppSwitcher.shared.capturing
                             && ShortcutRecordingTap.handler == nil && capturesAfterExit == 0
                             && assigned(role) == replacement
                             && isRegistered(replacement) && isRegistered(other.defaultShortcut)
                             && isRegistered(extraShortcut),
                             "\(role) \(name) cancels capture and restores the unchanged bindings")
            }
            suite.expect(Set(FeatureRuntime.shared.lastSynced)
                         == Set(GlobalShortcutRole.allCases.map(\.feature)).union([.windowLayout]),
                         "capture restores every feature in the production suspension contract")
            let denied = RecorderButton()
            denied.window?.acceptsFocus = false
            denied.beginRecording()
            suite.expect(!ShortcutCapture.isCapturing && isRegistered(replacement),
                         "a field that cannot take focus never suspends \(role)")

            let disabled = RecorderButton()
            disabled.beginRecording()
            for key in role.requiredEnableKeys { defaults.set(false, forKey: key) }
            disabled.stopRecording()
            suite.expect(!isRegistered(replacement) && isRegistered(other.defaultShortcut),
                         "\(role) disabled during capture stays unregistered after cancellation")
            for key in role.requiredEnableKeys { defaults.set(true, forKey: key) }
            row.reset()
        }
        let unsupported = Row(.shelf)
        let previous = unsupported.rawValue
        unsupported.clear()
        suite.expect(unsupported.rawValue == previous && unsupported.changes == 0,
                     "a role outside this change cannot be cleared by the row action")
        slots(suite)
    }

    /// The slots every page's shortcut rows are made of.
    private static func slots(_ suite: TestSuite) {
        let defaults = UserDefaults.standard
        let unused = GlobalShortcut(keyCode: Int64(kVK_F16), modifiers: [.control, .shift, .option])
        for role in GlobalShortcutRole.allCases {
            let slot = Row(role).slot
            suite.expect(slot.key == role.storageKey && slot.fallback == role.defaultShortcut
                         && slot.canClear == role.supportsClearing && slot.takesOver == role.supportsTakeOver
                         && slot.macOSRole == role && slot.assigned(unused.storageValue) == unused,
                         "\(role)'s row records under its own key, with its own default and rights")
            defaults.set(unused.storageValue, forKey: role.storageKey)
            suite.expect(slot.conflict(unused) == nil, "\(role)'s own combination is not in its way")
            defaults.removeObject(forKey: role.storageKey)
        }

        // Rename keeps a plain key by default, and another feature may have it by now.
        let rename = Row(.finderRename), other = Row(.keepAwake)
        rename.save(unused)
        other.rawValue = GlobalShortcut.finderRenameDefault.storageValue
        rename.reset()
        suite.expect(rename.rawValue == unused.storageValue && rename.recording.error != nil,
                     "resetting Rename leaves its default to the feature that uses it now")
        other.reset()
        rename.reset()
        suite.expect(rename.rawValue == GlobalShortcut.finderRenameDefault.storageValue
                     && rename.recording.error == nil, "resetting Rename brings its default back")

        defaults.set(true, forKey: DefaultsKey.windowLayoutShortcutsEnabled)
        let actions = WindowLayoutAction.shortcutActions
        for action in [actions.first { $0.defaultShortcut != nil }, actions.first { $0.defaultShortcut == nil }] {
            guard let action, let neighbour = actions.first(where: { $0 != action }) else {
                suite.expect(false, "window layout has actions with and without a default shortcut")
                continue
            }
            var changes = 0, recording = ShortcutRecording()
            var slot = ShortcutSlot.windowLayout(action)
            slot.sync = { changes += 1 }
            recording.save(unused, in: slot)
            suite.expect(action.savedShortcut == unused && changes == 1 && slot.conflict(unused) == nil
                         && slot.liveClash() == nil, "\(action) records its shortcut, which is not in its own way")
            suite.expect(ShortcutSlot.windowLayout(neighbour).conflict(unused) != nil,
                         "\(neighbour) cannot record \(action)'s shortcut")
            other.rawValue = unused.storageValue
            suite.expect(slot.liveClash() != nil, "\(action) reports a feature that is on with the same shortcut")
            defaults.set(false, forKey: DefaultsKey.windowLayoutShortcutsEnabled)
            suite.expect(slot.liveClash() == nil, "\(action) reports no clash while window shortcuts are off")
            defaults.set(true, forKey: DefaultsKey.windowLayoutShortcutsEnabled)
            other.reset()
            recording.reset(slot)
            suite.expect(action.savedShortcut == action.defaultShortcut && changes == 2,
                         "resetting \(action) brings back what it starts with, a shortcut or none")
        }
    }
}
