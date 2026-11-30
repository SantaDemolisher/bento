// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Words for the places that open Bento's issue forms on GitHub.
struct FeedbackStrings {
    let sectionTitle: String
    let commandBug: String
    let commandFeature: String

    // English only, for every language, until Bento is translated.
    let sectionCaption = "Report bugs and suggest features on GitHub. Reports are public and need a GitHub account, so leave out anything private."
    let openButton = "Open GitHub"
    let publicNote = "Opens GitHub. Reports are public."
}

extension FeatureStrings {
    static func feedback(_ language: AppLanguage) -> FeedbackStrings {
        switch language {
        case .enUS: return .enUS
        case .ptBR: return .ptBR
        case .tr: return .tr
        case .ru: return .ru
        case .es: return .es
        case .sk: return .sk
        case .de: return .de
        case .fr: return .fr
        case .it: return .it
        case .ja: return .ja
        case .ko: return .ko
        case .zhHans: return .zhHans
        case .zhTW: return .zhTW
        case .zhHK: return .zhHK
        case .uk: return .uk
        }
    }
}

extension FeedbackStrings {
    static let enUS = FeedbackStrings(
        sectionTitle: "Feedback",
        commandBug: "Report a bug",
        commandFeature: "Suggest a feature"
    )

    static let ptBR = FeedbackStrings(
        sectionTitle: "Feedback",
        commandBug: "Relatar um bug",
        commandFeature: "Sugerir um recurso"
    )

    static let tr = FeedbackStrings(
        sectionTitle: "Geri bildirim",
        commandBug: "Hata bildir",
        commandFeature: "Özellik öner"
    )

    static let ru = FeedbackStrings(
        sectionTitle: "Обратная связь",
        commandBug: "Сообщить об ошибке",
        commandFeature: "Предложить функцию"
    )

    static let es = FeedbackStrings(
        sectionTitle: "Comentarios",
        commandBug: "Informar de un error",
        commandFeature: "Sugerir una función"
    )

    static let sk = FeedbackStrings(
        sectionTitle: "Spätná väzba",
        commandBug: "Nahlásiť chybu",
        commandFeature: "Navrhnúť funkciu"
    )

    static let de = FeedbackStrings(
        sectionTitle: "Feedback",
        commandBug: "Fehler melden",
        commandFeature: "Funktion vorschlagen"
    )

    static let fr = FeedbackStrings(
        sectionTitle: "Avis",
        commandBug: "Signaler un bug",
        commandFeature: "Suggérer une fonction"
    )

    static let it = FeedbackStrings(
        sectionTitle: "Feedback",
        commandBug: "Segnala un bug",
        commandFeature: "Suggerisci una funzione"
    )

    static let ja = FeedbackStrings(
        sectionTitle: "フィードバック",
        commandBug: "不具合を報告",
        commandFeature: "機能を提案"
    )

    static let ko = FeedbackStrings(
        sectionTitle: "피드백",
        commandBug: "버그 신고",
        commandFeature: "기능 제안"
    )

    static let zhHans = FeedbackStrings(
        sectionTitle: "反馈",
        commandBug: "报告错误",
        commandFeature: "建议功能"
    )

    static let zhTW = FeedbackStrings(
        sectionTitle: "意見回饋",
        commandBug: "回報錯誤",
        commandFeature: "建議功能"
    )

    static let zhHK = FeedbackStrings(
        sectionTitle: "意見回饋",
        commandBug: "報告錯誤",
        commandFeature: "建議功能"
    )

    static let uk = FeedbackStrings(
        sectionTitle: "Відгук",
        commandBug: "Повідомити про помилку",
        commandFeature: "Запропонувати функцію"
    )
}
