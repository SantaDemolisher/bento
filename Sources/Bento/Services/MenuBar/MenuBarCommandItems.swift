// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The menu bar items the launcher lists. Reading them asks every running app
/// and can take seconds, so each opening reads them in the background and
/// shows the last list until the new one lands.
final class MenuBarCommandItems {
    static let shared = MenuBarCommandItems()

    private var items: [MenuBarItemInfo] = []
    private var loading = false

    private init() {}

    /// The last list, without the items of apps that have quit since.
    var current: [MenuBarItemInfo] {
        items.filter { $0.pid.map(Self.isRunning) ?? true }
    }

    /// Reads the list again. Both run on the main thread, and `changed` runs
    /// only when the launcher's rows would differ.
    func refresh(changed: @escaping () -> Void) {
        guard AppFeature.menuBarManager.isAvailable else {
            items = []
            return
        }
        guard !loading else { return }
        loading = true
        MenuBarInventory.loadItems { [weak self] items in
            guard let self else { return }
            self.loading = false
            let previous = self.items
            self.items = items
            if !Self.sameRows(previous, items) { changed() }
        }
    }

    private static func isRunning(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Whether two readings give the same rows. An item's place along the bar
    /// changes whenever a neighbour's text does, and no row shows it.
    private static func sameRows(_ first: [MenuBarItemInfo], _ second: [MenuBarItemInfo]) -> Bool {
        first.elementsEqual(second) {
            $0.key == $1.key && $0.name == $1.name && $0.owner == $1.owner && $0.itemName == $1.itemName
                && $0.section == $1.section && $0.underNotch == $1.underNotch && $0.pid == $1.pid
                && $0.isBento == $1.isBento && $0.measuredAXItem == $1.measuredAXItem
                && $0.measuredElement == $1.measuredElement
        }
    }
}
