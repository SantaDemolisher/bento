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
        case .ptBR: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Som")
        case .tr: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Ses")
        case .ru: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Звук")
        case .es: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Sonido")
        case .sk: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Zvuk")
        case .de: return .init(wifi: "WLAN", bluetooth: "Bluetooth", sound: "Ton")
        case .fr: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Son")
        case .it: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Suono")
        case .ja: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "サウンド")
        case .ko: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "사운드")
        case .zhHans: return .init(wifi: "无线局域网", bluetooth: "蓝牙", sound: "声音")
        case .zhTW: return .init(wifi: "Wi-Fi", bluetooth: "藍牙", sound: "聲音")
        case .zhHK: return .init(wifi: "Wi-Fi", bluetooth: "藍牙", sound: "聲音")
        case .uk: return .init(wifi: "Wi-Fi", bluetooth: "Bluetooth", sound: "Звук")
        }
    }
}
