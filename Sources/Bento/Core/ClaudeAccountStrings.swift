// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct ClaudeAccountStrings {
    let title = "Claude account"
    let defaultAccount = "Default account"
    let chooseFolder = "Choose account folder…"
    let explanation = "Choose a profile already signed in to Claude Code. Usage comes from that profile’s sessions, and Claude Code checks its account’s limits. Changing this selection does not change the account in your other apps."
    let invalidFolder = "Choose an existing Claude Code profile folder that belongs to you and contains its own .claude.json file. The folder must not be writable by others, and the file must not be a link."
    let unknownAccount = "No account identified in this profile."
    let noLimits = "Claude Code has not returned limits for this account yet."
    let signInHelp = "How to sign in to another Claude account"
}

extension FeatureStrings {
    static func claudeAccount(_ language: AppLanguage) -> ClaudeAccountStrings { ClaudeAccountStrings() }
}
