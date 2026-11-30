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

    /// Asking for audio devices can be slow, so that part runs off the main thread.
    @MainActor static func eligibleIcons() async -> [Self] {
        let icons = allCases.filter {
            DuplicateMenuBarReview.offers($0, installed: { icon in
                icon == .sound ? AppFeature.mixer.isAvailable : icon.section.isAvailable
            }, visible: { PanelLayout.isVisibleInPanel($0.section) }, usable: { icon in
                switch icon {
                case .wifi: return WiFiSignalReader.hasInterface
                case .bluetooth:
                    return CBManager.authorization == .allowedAlways && BluetoothSleepService.controllerIsPowered != nil
                case .sound: return true
                case .battery: return PowerSampler.hasInternalBattery && UserDefaults.standard.bool(forKey: DefaultsKey.monitorSysBattery)
                }
            })
        }
        guard icons.contains(.sound) else { return icons }
        let hasOutput = await Task.detached(priority: .userInitiated) { AppVolumeMixer.hasSystemOutputControls }.value
        return hasOutput ? icons : icons.filter { $0 != .sound }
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
        // MenuBarAgent hosts Apple's icons on macOS 27, Control Center before that.
        let hosts = ["com.apple.MenuBarAgent", "com.apple.controlcenter"].flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).map(\.processIdentifier)
        }
        guard !hosts.isEmpty else { return unknown }
        let task = Task.detached(priority: .userInitiated) {
            guard MenuBarInventory.accessibilityTrusted else { return [:] as [Icon: Visibility] }
            let reader = NotchMenuBarAXReader(primaryTop: primaryTop)
            var items: [(String?, CGRect?)] = []
            for pid in hosts {
                guard !Task.isCancelled else { return [:] }
                guard let children = reader.extras(AXUIElementCreateApplication(pid)) else { return unknown }
                for child in children { items += Self.items(in: child, reader: reader) }
            }
            guard MenuBarInventory.accessibilityTrusted else { return [:] }
            guard reader.timeRemaining > 0 else { return unknown }
            return Dictionary(uniqueKeysWithValues: icons.map {
                ($0, DuplicateMenuBarReview.visibility(of: $0.identifier, items: items, menuBars: bars, notches: notches))
            })
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// macOS 27 wraps each icon in unnamed groups, so look inside them. The
    /// location arrow there isn't an icon. Anything else that can't be read
    /// stays in the list as unknown.
    private static func items(in element: AXUIElement, reader: NotchMenuBarAXReader,
                              depth: Int = 0) -> [(String?, CGRect?)] {
        let role = reader.value(element, kAXRoleAttribute) as? String
        if role == kAXMenuBarItemRole {
            let id = reader.value(element, kAXIdentifierAttribute) as? String
            return [(id.flatMap { $0.isEmpty ? nil : $0 }, reader.frame(element))]
        }
        if role == kAXImageRole {
            return reader.value(element, kAXIdentifierAttribute) as? String == "location.fill" ? [] : [(nil, nil)]
        }
        guard depth < 3, let children = reader.children(element), !children.isEmpty else { return [(nil, nil)] }
        return children.flatMap { items(in: $0, reader: reader, depth: depth + 1) }
    }
}
