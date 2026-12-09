// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

struct ConnectionPanelStrings {
    let wifi: String
    let bluetooth: String
    let sound: String
}

extension FeatureStrings {
    static func connectionPanels(_ language: AppLanguage) -> ConnectionPanelStrings {
        switch language {
        case .enUS: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Sound")
        }
    }
}
