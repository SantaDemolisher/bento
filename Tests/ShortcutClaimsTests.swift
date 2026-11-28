// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Carbon.HIToolbox
import Foundation

/// Bento: shortcuts — one registry decides who holds a global combination:
/// roles, Bluetooth device shortcuts, Command Bar rows and window layout.
enum ShortcutClaimsTests {
    // A combination no role, action or wheel uses by default.
    private static let free = GlobalShortcut(keyCode: Int64(kVK_ANSI_Y), modifiers: [.control, .option, .command])
    private static let commandSpace = GlobalShortcut(keyCode: Int64(kVK_Space), modifiers: [.command])

    static func run(_ suite: TestSuite) {
        suite.expect(GlobalShortcutRole.allCases.allSatisfy { $0.defaultShortcut != free }
                     && WindowLayoutAction.shortcutActions.allSatisfy { $0.defaultShortcut != free },
                     "the fixture combination is nobody's default")
        rolesAndDevices(suite)
        commandBarRows(suite)
        inactiveAndLive(suite)
        windowLayout(suite)
        commandBarOnCommandSpace(suite)
    }

    /// Stored role values: the roles named here hold `shortcut`, every other
    /// role keeps its default.
    private static func stored(_ roles: [GlobalShortcutRole: GlobalShortcut]) -> (String) -> String? {
        { key in roles.first { $0.key.storageKey == key }?.value.storageValue }
    }

    private static func claimant(_ shortcut: GlobalShortcut,
                                 excluding excluded: GlobalShortcutClaimant?,
                                 includeInactive: Bool = true,
                                 isOn: @escaping (String) -> Bool = { _ in true },
                                 isAvailable: @escaping (AppFeature) -> Bool = { _ in true },
                                 roles: [GlobalShortcutRole: GlobalShortcut] = [:],
                                 devices: [String: GlobalShortcut] = [:],
                                 rows: [String: GlobalShortcut] = [:],
                                 actions: [WindowLayoutAction: GlobalShortcut] = [:],
                                 directional: GlobalShortcut? = nil) -> GlobalShortcutClaimant? {
        GlobalShortcutRole.claimant(
            for: shortcut, excluding: excluded, isOn: isOn, isAvailable: isAvailable,
            includeInactive: includeInactive, radialMenuShortcuts: { [] },
            storedValue: stored(roles),
            sources: GlobalShortcutClaimSources(bluetoothDevices: { devices },
                                                commandBarRows: { rows },
                                                windowLayoutAction: { actions[$0] },
                                                windowDirectional: { directional }))
    }

    private static func rolesAndDevices(_ suite: TestSuite) {
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb"), roles: [.micMute: free]) == .role(.micMute),
                     "a Bluetooth shortcut equal to a role's shortcut is refused")
        suite.expect(claimant(free, excluding: .role(.micMute), devices: ["aa-bb": free]) == .bluetoothDevice("aa-bb"),
                     "a role shortcut equal to a Bluetooth device's shortcut is refused")
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb"), devices: ["aa-bb": free]) == nil,
                     "a device keeping its own shortcut is not a conflict")
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb"), devices: ["cc-dd": free])
                     == .bluetoothDevice("cc-dd"),
                     "two Bluetooth devices cannot share one shortcut")
        suite.expect(claimant(free, excluding: .role(.micMute), isAvailable: { $0 != .bluetoothPanel },
                              devices: ["aa-bb": free]) == nil,
                     "device shortcuts of a removed Bluetooth feature claim nothing")
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb")) == nil,
                     "a free combination has no owner")
    }

    private static func commandBarRows(_ suite: TestSuite) {
        suite.expect(claimant(free, excluding: .role(.screenOCR), rows: ["app:com.example": free])
                     == .commandBarRow("app:com.example"),
                     "a role shortcut equal to a Command Bar app shortcut is refused")
        suite.expect(claimant(free, excluding: .commandBarRow("app:com.example"), roles: [.screenOCR: free])
                     == .role(.screenOCR),
                     "a Command Bar row shortcut equal to a role's shortcut is refused")
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb"), rows: ["calc": free]) == .commandBarRow("calc"),
                     "a Bluetooth shortcut equal to a Command Bar row is refused")
        suite.expect(claimant(free, excluding: .commandBarRow("calc"), devices: ["aa-bb": free])
                     == .bluetoothDevice("aa-bb"),
                     "a Command Bar row equal to a Bluetooth shortcut is refused")
        suite.expect(claimant(free, excluding: .commandBarRow("calc"), rows: ["calc": free]) == nil,
                     "a row keeping its own shortcut is not a conflict")
        suite.expect(claimant(free, excluding: .role(.screenOCR), isAvailable: { $0 != .commandBar },
                              rows: ["calc": free]) == nil,
                     "rows of a removed Command Bar claim nothing")
    }

    private static func inactiveAndLive(_ suite: TestSuite) {
        let micOff: (String) -> Bool = { $0 != DefaultsKey.micMuteShortcutEnabled }
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb"), isOn: micOff, roles: [.micMute: free])
                     == .role(.micMute),
                     "a role switched off still keeps its combination when another field saves")
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb"), includeInactive: false, isOn: micOff,
                              roles: [.micMute: free]) == nil,
                     "a role switched off is not a live clash")

        // Two roles on one combination, e.g. from settings saved before the
        // check existed: switching either toggle on reports the other.
        let both: [GlobalShortcutRole: GlobalShortcut] = [.micMute: free, .screenOCR: free]
        let liveClash = { (role: GlobalShortcutRole, isOn: @escaping (String) -> Bool) in
            role.liveClash(isOn: isOn, isAvailable: { _ in true }, radialMenuShortcuts: { [] },
                           storedValue: stored(both), sources: .empty)
        }
        suite.expect(liveClash(.micMute, { _ in true }) == .role(.screenOCR)
                     && liveClash(.screenOCR, { _ in true }) == .role(.micMute),
                     "two live roles on one combination each report the other")
        suite.expect(liveClash(.screenOCR, micOff) == nil,
                     "no clash while the other role is switched off")
        suite.expect(liveClash(.micMute, micOff) == nil,
                     "a role that is off reports nothing about itself")
        let micDevice = GlobalShortcutClaimSources(bluetoothDevices: { ["aa-bb": free] }, commandBarRows: { [:] },
                                                   windowLayoutAction: { _ in nil }, windowDirectional: { nil })
        suite.expect(GlobalShortcutRole.micMute.liveClash(isOn: { _ in true }, isAvailable: { _ in true },
                                                          radialMenuShortcuts: { [] },
                                                          storedValue: stored([.micMute: free]),
                                                          sources: micDevice) == .bluetoothDevice("aa-bb"),
                     "a role switched on over a Bluetooth shortcut reports it")
    }

    private static func windowLayout(_ suite: TestSuite) {
        let layoutOff: (String) -> Bool = {
            $0 != DefaultsKey.windowLayoutShortcutsEnabled && $0 != DefaultsKey.windowDirectionalEnabled
        }
        let action = [WindowLayoutAction.leftThird: free]
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb"), actions: action)
                     == .windowLayout(.action(.leftThird)),
                     "a Bluetooth shortcut equal to a live window layout action is refused")
        suite.expect(claimant(free, excluding: .bluetoothDevice("aa-bb"), isOn: layoutOff, actions: action) == nil,
                     "window layout's factory keys claim nothing while its shortcuts are off")
        suite.expect(claimant(free, excluding: .windowLayout(.action(.rightThird)), isOn: layoutOff, actions: action)
                     == .windowLayout(.action(.leftThird)),
                     "window layout actions guard each other even while switched off")
        suite.expect(claimant(free, excluding: .windowLayout(.action(.leftThird)), actions: action) == nil,
                     "an action keeping its own shortcut is not a conflict")
        suite.expect(claimant(free, excluding: .windowLayout(.action(.leftThird)), devices: ["aa-bb": free])
                     == .bluetoothDevice("aa-bb"),
                     "a window layout action equal to a Bluetooth shortcut is refused")
        suite.expect(claimant(free, excluding: .windowLayout(.directional), directional: free) == nil
                     && claimant(free, excluding: .role(.micMute), directional: free) == .windowLayout(.directional),
                     "the directional key is excluded only for itself")
    }

    /// The launcher sits on ⌘Space through the take-over opt-in. It is one
    /// Bento claim like any other: its own field keeps it, and nothing else
    /// may take it.
    private static func commandBarOnCommandSpace(_ suite: TestSuite) {
        let roles: [GlobalShortcutRole: GlobalShortcut] = [.commandBar: commandSpace]
        suite.expect(claimant(commandSpace, excluding: .role(.commandBar), roles: roles) == nil,
                     "the Command Bar keeps ⌘Space without flagging itself")
        suite.expect(GlobalShortcutRole.commandBar.liveClash(isOn: { _ in true }, isAvailable: { _ in true },
                                                             radialMenuShortcuts: { [] },
                                                             storedValue: stored(roles), sources: .empty) == nil,
                     "a lone Command Bar on ⌘Space reports no clash")
        suite.expect(claimant(commandSpace, excluding: .bluetoothDevice("aa-bb"), roles: roles) == .role(.commandBar),
                     "another shortcut cannot take the Command Bar's ⌘Space")
    }
}
