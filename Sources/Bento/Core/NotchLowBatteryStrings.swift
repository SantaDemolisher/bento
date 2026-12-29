// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

struct NotchLowBatteryStrings {
    let title = "Turn red when low"
    let caption = "Shows the charge in red at or below this level while on battery."
    let threshold = "Red level"
    let early = "Turn amber first"
    let earlyCaption = "Shows the charge in amber at or below a higher level, as an early warning."
    let earlyThreshold = "Amber level"
    let menuBar = "Also in the menu bar"

    static func localized(_ language: AppLanguage) -> NotchLowBatteryStrings { .init() }
}
