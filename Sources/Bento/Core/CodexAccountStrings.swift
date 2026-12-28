// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The Codex accounts the AI page gives limits cards of their own.
struct CodexAccountStrings {
    let title = "Codex accounts"
    let explanation = "Each CODEX_HOME folder you add gets its own limits card. While the AI Agents page is open, Codex checks each one about every five minutes with that folder’s own sign-in. No prompt is sent."
    let accountName = "Account name"
    let remove = "Remove this account’s card"
    let find = "Find local accounts"
    let add = "Add folder…"
    let check = "Check limits"
    let fallback = "With no accounts added, Codex limits come from its local sessions."
    let resetsNote = "The Resets card still belongs to the default Codex account."
    let chooseFolder = "Choose a Codex folder"
    let invalidFolder = "Choose a separate CODEX_HOME folder with config.toml or auth.json in it. The folder must be yours and not writable by others, and auth.json must be private and not a link. Codex may refresh its own sign-in and caches there."
    /// On a card whose folder no longer passes the checks above.
    let folderProblem = "Choose this account’s folder again in Settings."
    /// The name the usual `~/.codex` home gets.
    let defaultName = "Default"
    let defaultAccount = "Default account"
    let refreshHint = "Refresh to check this account’s limits."
    let signIn = "Sign in with ChatGPT in this Codex folder."
    let update = "Update Codex to check limits."
    let failed = "Could not check limits. Try again."
}

extension FeatureStrings {
    static func codexAccounts(_ language: AppLanguage) -> CodexAccountStrings { CodexAccountStrings() }
}
