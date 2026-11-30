// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import ApplicationServices
import CoreBluetooth

extension DuplicateMenuBarReview.Icon {
    var section: PanelSectionID {
        switch self {
        case .wifi: return .wifi
        case .bluetooth: return .bluetooth
        case .sound: return .mixer
        case .battery: return .power
        }
    }

    @MainActor static func eligibleIcons() -> [Self] {
        allCases.filter {
            DuplicateMenuBarReview.offers($0, installed: { icon in
                icon == .sound ? AppFeature.mixer.isAvailable : icon.section.isAvailable
            }, visible: { PanelLayout.isVisibleInPanel($0.section) }, usable: { icon in
                switch icon {
                case .wifi: return WiFiSignalReader.hasInterface
                case .bluetooth:
                    return CBManager.authorization == .allowedAlways && BluetoothSleepService.controllerIsPowered != nil
                case .sound: return AppVolumeMixer.hasSystemOutputControls
                case .battery: return PowerSampler.hasInternalBattery && UserDefaults.standard.bool(forKey: DefaultsKey.monitorSysBattery)
                }
            })
        }
    }
}

enum DuplicateMenuBarObservation {
    typealias Icon = DuplicateMenuBarReview.Icon
    typealias Visibility = DuplicateMenuBarReview.Visibility

    @MainActor static func read(_ icons: [Icon]) async -> [Icon: Visibility] {
        guard !icons.isEmpty, MenuBarInventory.accessibilityTrusted else { return [:] }
        let unknown = Dictionary(uniqueKeysWithValues: icons.map { ($0, Visibility.unknown) })
        let screens = NSScreen.screens
        guard let primary = screens.first else { return unknown }
        let thickness = NSStatusBar.system.thickness
        let bars = screens.map { screen in
            let height = max(thickness, screen.safeAreaInsets.top)
            return CGRect(x: screen.frame.minX, y: screen.frame.maxY - height,
                          width: screen.frame.width, height: height)
        }
        let notches = screens.compactMap { screen -> CGRect? in
            let height = screen.safeAreaInsets.top
            guard height > 0, let left = screen.auxiliaryTopLeftArea,
                  let right = screen.auxiliaryTopRightArea, left.maxX < right.minX else { return nil }
            return CGRect(x: left.maxX, y: screen.frame.maxY - height, width: right.minX - left.maxX, height: height)
        }
        guard notches.count == screens.filter({ $0.safeAreaInsets.top > 0 }).count else { return unknown }

        let primaryTop = primary.frame.maxY
        let task = Task.detached(priority: .userInitiated) {
            guard MenuBarInventory.accessibilityTrusted else { return [:] as [Icon: Visibility] }
            guard let pid = MenuBarInventory.controlCenterPID() else { return unknown }
            let reader = NotchMenuBarAXReader(primaryTop: primaryTop)
            guard let bar = reader.element(AXUIElementCreateApplication(pid), kAXExtrasMenuBarAttribute),
                  let children = reader.children(bar) else { return unknown }
            var items: [(String?, CGRect?)] = []
            for child in children {
                guard !Task.isCancelled else { return [:] }
                let id = reader.value(child, kAXIdentifierAttribute) as? String
                let frame = icons.contains { $0.identifier == id } ? reader.frame(child) : nil
                items.append((id.flatMap { $0.isEmpty ? nil : $0 }, frame))
            }
            guard MenuBarInventory.accessibilityTrusted else { return [:] }
            guard reader.timeRemaining > 0 else { return unknown }
            return Dictionary(uniqueKeysWithValues: icons.map {
                ($0, DuplicateMenuBarReview.visibility(of: $0.identifier, items: items, menuBars: bars, notches: notches))
            })
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
