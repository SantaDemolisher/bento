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
        }
    }
}

extension FeedbackStrings {
    static let enUS = FeedbackStrings(
        sectionTitle: "Feedback",
        commandBug: "Report a bug",
        commandFeature: "Suggest a feature"
    )

}
