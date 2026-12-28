// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct ConnectedDevicesFeatureStrings {
    let title = "Connected Devices"
    let hubDescription = "Count connected external USB peripherals"
    let noDevices = "No external devices connected"
    let unnamedDevice = "USB Device"
    let menuBarLabel = "USB"
    let oneConnected = "1 device connected"
    let devicesConnectedFormat = "%d devices connected"

    func formattedCount(_ count: Int) -> String {
        if count == 1 {
            return oneConnected
        }
        return String(format: devicesConnectedFormat, count)
    }
}

extension FeatureStrings {
    static func connectedDevices(_ language: AppLanguage) -> ConnectedDevicesFeatureStrings { .enUS }
}

private extension ConnectedDevicesFeatureStrings {
    static let enUS = ConnectedDevicesFeatureStrings()
}
