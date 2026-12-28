// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Words for Ready to Check on the island, in the launcher and in Settings.
/// English for every language until Bento is translated.
struct ReviewQueueStrings {
    let title = "Ready to Check"
    let working = "Working"
    let caughtUp = "All caught up"
    let needsGit = "Needs git. Run “xcode-select --install” in Terminal to get it."
    let noAccess = "Bento isn’t allowed to read this folder"
    let noAccessHelp = "Allow Bento in System Settings › Privacy & Security › Files & Folders."
    let slow = "Took too long to check"
    let failed = "Git couldn’t read this folder"
    let refresh = "Check Again"
    let openTerminal = "Open in Terminal"
    let session = "Go to Session"
    let finder = "Show in Finder"
    let ignore = "Ignore This Folder"
    let showLess = "Show Less"
    let commandSubtitle = "Agents"
    let open = "Open"
    let settingsNote = "The AI page lists folders where Claude Code, Codex or Copilot left changes that aren’t committed or pushed. Bento only reads them with git, when you open the list or a session finishes. Hide the Ready to Check card above to turn this off."
    let ignoredTitle = "Ignored Folders"
    let ignoredNone = "None. Right-click a folder on the Ready to Check card to ignore it."
    let stopIgnoring = "Stop Ignoring"

    static let enUS = ReviewQueueStrings()
    static func language(_ language: AppLanguage) -> ReviewQueueStrings { enUS }

    func checking(_ count: Int) -> String {
        count == 0 ? "Checking…" : count == 1 ? "Checking 1 folder…" : "Checking \(count) folders…"
    }
    func showAll(_ count: Int) -> String { "Show All \(count)" }
    func more(_ count: Int) -> String { count == 1 ? "Check 1 More Folder" : "Check \(count) More Folders" }
    func older(_ count: Int) -> String { count == 1 ? "Check 1 Older Folder" : "Check \(count) Older Folders" }
    func openIn(_ app: String) -> String { "Open in \(app)" }

    /// "6 files changed · 3 commits not pushed"
    func summary(_ row: ReviewRow) -> String {
        if let problem = row.problem {
            switch problem {
            case .noAccess: return noAccess
            case .slow: return slow
            case .failed: return failed
            }
        }
        var parts: [String] = []
        if row.files > 0 { parts.append(row.files == 1 ? "1 file changed" : "\(row.files) files changed") }
        if row.commits > 0 {
            let commits = row.commits == 1 ? "1 commit" : "\(row.commits) commits"
            parts.append(row.notOn.map { "\(commits) not on \($0)" } ?? "\(commits) not pushed")
        }
        return parts.joined(separator: " · ")
    }
}

extension FeatureStrings {
    static func reviewQueue(_ language: AppLanguage) -> ReviewQueueStrings { ReviewQueueStrings.language(language) }
}
