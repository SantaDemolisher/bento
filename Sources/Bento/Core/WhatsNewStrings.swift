// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct WhatsNewStrings {
    let skipPreviewCheckbox: String
    let showPreviewToggle: String
}

extension FeatureStrings {
    static func whatsNew(_ language: AppLanguage) -> WhatsNewStrings {
        switch language {
        case .enUS:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Don’t show what’s new before updating",
                showPreviewToggle: "Show what’s new before updating")
        case .ptBR:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Não mostrar novidades antes de atualizar",
                showPreviewToggle: "Mostrar novidades antes de atualizar")
        case .tr:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Güncellemeden önce yenilikleri gösterme",
                showPreviewToggle: "Güncellemeden önce yenilikleri göster")
        case .ru:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Не показывать изменения перед обновлением",
                showPreviewToggle: "Показывать изменения перед обновлением")
        case .es:
            return WhatsNewStrings(
                skipPreviewCheckbox: "No mostrar novedades antes de actualizar",
                showPreviewToggle: "Mostrar novedades antes de actualizar")
        case .sk:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Nezobrazovať novinky pred aktualizáciou",
                showPreviewToggle: "Zobrazovať novinky pred aktualizáciou")
        case .de:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Neuigkeiten vor dem Update nicht anzeigen",
                showPreviewToggle: "Neuigkeiten vor dem Update anzeigen")
        case .fr:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Masquer les nouveautés avant la mise à jour",
                showPreviewToggle: "Afficher les nouveautés avant la mise à jour")
        case .it:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Non mostrare le novità prima di aggiornare",
                showPreviewToggle: "Mostra le novità prima di aggiornare")
        case .ja:
            return WhatsNewStrings(
                skipPreviewCheckbox: "アップデート前に新機能を表示しない",
                showPreviewToggle: "アップデート前に新機能を表示")
        case .ko:
            return WhatsNewStrings(
                skipPreviewCheckbox: "업데이트 전에 새로운 기능 보지 않기",
                showPreviewToggle: "업데이트 전에 새로운 기능 보기")
        case .uk:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Не показувати зміни перед оновленням",
                showPreviewToggle: "Показувати зміни перед оновленням")
        case .zhHans:
            return WhatsNewStrings(
                skipPreviewCheckbox: "更新前不显示新功能",
                showPreviewToggle: "更新前显示新功能")
        case .zhTW, .zhHK:
            return WhatsNewStrings(
                skipPreviewCheckbox: "更新前不顯示新功能",
                showPreviewToggle: "更新前顯示新功能")
        }
    }
}
