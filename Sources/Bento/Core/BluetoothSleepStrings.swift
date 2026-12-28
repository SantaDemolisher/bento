// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the Bluetooth on sleep feature. Same contract as the other
/// FeatureStrings structs: memberwise init with labeled arguments in
/// declaration order, one static per language, all in this file.
struct BluetoothSleepStrings {
    let pageTitle = "Bluetooth on sleep"
    let hubDescription = "Switches Bluetooth off while the Mac sleeps, so headphones in a bag stop connecting to it."
    let enable = "Turn Bluetooth off when the Mac sleeps"
    let enableCaption = "Bluetooth already off before sleep is left alone and stays off on wake."
    let restoreToggle = "Turn Bluetooth back on when the Mac wakes"
    let restoreCaption = "Only when Bento was the one that switched it off."
    let unsupported = "This Mac has no Bluetooth controller."
}

extension FeatureStrings {
    static func bluetoothSleep(_ language: AppLanguage) -> BluetoothSleepStrings { .enUS }
}

extension BluetoothSleepStrings {
    static let enUS = BluetoothSleepStrings()
}
