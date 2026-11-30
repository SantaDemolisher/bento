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
        let bars = screens.map {
            CGRect(x: $0.frame.minX, y: primary.frame.maxY - $0.frame.maxY,
                   width: $0.frame.width, height: max(thickness, $0.safeAreaInsets.top))
        }
        let notches = zip(screens, bars).compactMap { screen, bar -> CGRect? in
            guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea,
                  let right = screen.auxiliaryTopRightArea, left.maxX < right.minX else { return nil }
            return CGRect(x: left.maxX, y: bar.minY, width: right.minX - left.maxX,
                          height: screen.safeAreaInsets.top)
        }
        guard notches.count == screens.filter({ $0.safeAreaInsets.top > 0 }).count else { return unknown }

        let task = Task.detached(priority: .userInitiated) {
            guard MenuBarInventory.accessibilityTrusted else { return [:] as [Icon: Visibility] }
            guard let pid = MenuBarInventory.controlCenterPID() else { return unknown }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            guard let extras = attribute(app, "AXExtrasMenuBar"), CFGetTypeID(extras) == AXUIElementGetTypeID(),
                  let children = attribute(extras as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
                  !children.isEmpty else { return unknown }
            var items: [(String?, CGRect?)] = []
            for child in children {
                guard !Task.isCancelled else { return [:] }
                let id = attribute(child, kAXIdentifierAttribute) as? String
                let frame = icons.contains { $0.identifier == id } ? MenuBarInventory.frame(of: child) : nil
                items.append((id.flatMap { $0.isEmpty ? nil : $0 }, frame))
            }
            guard MenuBarInventory.accessibilityTrusted else { return [:] }
            return Dictionary(uniqueKeysWithValues: icons.map {
                ($0, DuplicateMenuBarReview.visibility(of: $0.identifier, items: items, menuBars: bars, notches: notches))
            })
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
