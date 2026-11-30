// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Everything inside Bento that can hold a global combination. A combination
/// has one owner: every field that saves a global shortcut asks
/// `GlobalShortcutRole.claimant` before it writes, so no two of these can end
/// up sharing a key and one of them silently losing it at registration.
enum GlobalShortcutClaimant: Equatable {
    case role(GlobalShortcutRole)
    /// Keyed by the device's id, as `BluetoothDeviceShortcuts` stores it.
    case bluetoothDevice(String)
    /// A Command Bar row or app shortcut, keyed by the row's stable key.
    case commandBarRow(String)
    case windowLayout(WindowLayoutShortcutConflict)
}

/// The claims that are not roles, read where they are stored. Injected so the
/// decision can be tested without touching real defaults.
struct GlobalShortcutClaimSources {
    var bluetoothDevices: () -> [String: GlobalShortcut]
    var commandBarRows: () -> [String: GlobalShortcut]
    var windowLayoutAction: (WindowLayoutAction) -> GlobalShortcut?
    var windowDirectional: () -> GlobalShortcut?

    static let empty = GlobalShortcutClaimSources(bluetoothDevices: { [:] },
                                                 commandBarRows: { [:] },
                                                 windowLayoutAction: { _ in nil },
                                                 windowDirectional: { nil })

    static var stored: GlobalShortcutClaimSources {
        GlobalShortcutClaimSources(
            bluetoothDevices: {
                let raw = UserDefaults.standard.dictionary(forKey: DefaultsKey.bluetoothDeviceShortcuts)
                    as? [String: String] ?? [:]
                return raw.compactMapValues(GlobalShortcut.init(storageValue:))
            },
            commandBarRows: {
                CommandBarRowShortcuts.decode(UserDefaults.standard.string(forKey: DefaultsKey.commandBarRowShortcuts))
            },
            windowLayoutAction: { $0.savedShortcut },
            windowDirectional: {
                UserDefaults.standard.string(forKey: DefaultsKey.windowDirectionalShortcut)
                    .flatMap(GlobalShortcut.init(storageValue:))
            })
    }
}

extension GlobalShortcutRole {
    /// Who inside Bento already holds this combination, if anyone other than
    /// `excluded`. This is the one registry every global shortcut field asks:
    /// the roles (through `conflict`), each Bluetooth device's shortcut, the
    /// Command Bar's row and app shortcuts, and the window layout actions.
    ///
    /// `includeInactive` is what a field asks before saving: a role that is
    /// switched off still keeps its combination, or switching it back on later
    /// would put two features on one key. Window layout keeps one switch for
    /// dozens of factory keys, so its claims count while that switch is on, and
    /// before a save always among its own fields. Without `includeInactive` the answer is
    /// only what is live right now, which is what a row asks to report a clash
    /// that a toggle just switched on.
    ///
    /// macOS is not part of this answer; fields ask it afterwards so they can
    /// keep offering to take a system shortcut over.
    static func claimant(for shortcut: GlobalShortcut,
                         excluding excluded: GlobalShortcutClaimant?,
                         isOn: (String) -> Bool = { UserDefaults.standard.bool(forKey: $0) },
                         isAvailable: (AppFeature) -> Bool = { $0.isAvailable },
                         includeInactive: Bool = true,
                         radialMenuShortcuts: () -> [GlobalShortcut] = { RadialMenuSupport.profileShortcuts() },
                         storedValue: (String) -> String? = { UserDefaults.standard.string(forKey: $0) },
                         sources: GlobalShortcutClaimSources = .stored) -> GlobalShortcutClaimant? {
        var excludedRole: GlobalShortcutRole?
        var excludedDevice: String?
        var excludedRow: String?
        var excludedLayout: WindowLayoutShortcutConflict?
        switch excluded {
        case .role(let role): excludedRole = role
        case .bluetoothDevice(let id): excludedDevice = id
        case .commandBarRow(let key): excludedRow = key
        case .windowLayout(let layout): excludedLayout = layout
        case nil: break
        }

        if let role = conflict(for: shortcut, excluding: excludedRole, isOn: isOn, isAvailable: isAvailable,
                               includeInactive: includeInactive, radialMenuShortcuts: radialMenuShortcuts,
                               storedValue: storedValue) {
            return .role(role)
        }
        if isAvailable(.bluetoothPanel),
           let device = sources.bluetoothDevices()
               .filter({ $0.key != excludedDevice && $0.value == shortcut })
               .keys.sorted().first {
            return .bluetoothDevice(device)
        }
        if isAvailable(.commandBar),
           let row = sources.commandBarRows()
               .filter({ $0.key != excludedRow && $0.value == shortcut })
               .keys.sorted().first {
            return .commandBarRow(row)
        }
        guard isAvailable(.windowLayout) else { return nil }
        // Before a save, window layout's own fields guard each other even while
        // its switch is off; a live answer only counts what is registered.
        let editingLayout = includeInactive && excludedLayout != nil
        let actionsCount = editingLayout || isOn(DefaultsKey.windowLayoutShortcutsEnabled)
        let directionalCounts = excludedLayout != .directional
            && (editingLayout || isOn(DefaultsKey.windowDirectionalEnabled))
        var excludedAction: WindowLayoutAction?
        if case .action(let action) = excludedLayout { excludedAction = action }
        guard let layout = WindowLayoutShortcutConflict.find(
            shortcut,
            directional: directionalCounts ? sources.windowDirectional() : nil,
            excluding: excludedAction,
            actionShortcut: { actionsCount ? sources.windowLayoutAction($0) : nil })
        else { return nil }
        return .windowLayout(layout)
    }

    /// The live claim this role's own live shortcut is fighting, for the row
    /// to report after a toggle switched it on. Nil while the role is off: a
    /// shortcut that is not registered is in nobody's way. The radial menu's
    /// role key is only a seed, so its wheels report on their own page.
    func liveClash(isOn: (String) -> Bool = { UserDefaults.standard.bool(forKey: $0) },
                   isAvailable: (AppFeature) -> Bool = { $0.isAvailable },
                   radialMenuShortcuts: () -> [GlobalShortcut] = { RadialMenuSupport.profileShortcuts() },
                   storedValue: (String) -> String? = { UserDefaults.standard.string(forKey: $0) },
                   sources: GlobalShortcutClaimSources = .stored) -> GlobalShortcutClaimant? {
        guard self != .radialMenu, self.isAvailable(using: isAvailable), requiredEnableKeys.allSatisfy(isOn),
              let shortcut = assignedShortcut(storedValue: storedValue) else { return nil }
        return Self.claimant(for: shortcut, excluding: .role(self), isOn: isOn, isAvailable: isAvailable,
                             includeInactive: false, radialMenuShortcuts: radialMenuShortcuts,
                             storedValue: storedValue, sources: sources)
    }
}

extension GlobalShortcutClaimant {
    /// The owner's name for the conflict line ("This shortcut is already used
    /// by %@."). Device and row names live in their services, so they are
    /// looked up through the closures; a missing one falls back to a generic
    /// name rather than an id.
    func title(_ strings: Strings,
               language: AppLanguage = L10n.shared.language,
               deviceName: (String) -> String? = { _ in nil },
               rowTitle: (String) -> String? = { _ in nil }) -> String {
        switch self {
        case .role(let role):
            return role.title(strings)
        case .bluetoothDevice(let id):
            return deviceName(id) ?? "a Bluetooth device"
        case .commandBarRow(let key):
            return rowTitle(key) ?? FeatureStrings.commandBar(language).namedTitle
        case .windowLayout(.directional):
            return WindowDirectionalStrings.localized(language).title
        case .windowLayout(.action(let action)):
            return action.title(FeatureStrings.windowLayout(language))
        }
    }
}
