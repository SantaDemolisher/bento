// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

struct SettingsNavigationStrings {
    let go = "Go"
    let back = "Back"
    let forward = "Forward"
    /// The names macOS gives its own sidebar command in each language.
    let showSidebar = "Show Sidebar"
    let hideSidebar = "Hide Sidebar"

    static func localized(_ language: AppLanguage) -> Self { .init() }
}
