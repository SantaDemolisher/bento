// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchNotificationStrings {
    let title = "Notifications"
    let description = "New system notifications in the Dynamic Island."
    let privacy = "Show new visible banners only. Messages stay in memory and are cleared when you lock this Mac or turn this off."
    let empty = "New notifications will appear here"
    let waiting = "Waiting for the system notification service"
    let open = "Open"
    let dismiss = "Dismiss"
    let clearAll = "Clear All"
    let unavailable = "This notification can no longer accept this action."
    let hideSystemBanner = "Hide the system banner"
    let hideSystemBannerHint = "Hide the original while the Dynamic Island shows it. To mirror an app’s notifications, keep its desktop alerts on in macOS."
}

extension FeatureStrings {
    static func notchNotifications(_ language: AppLanguage) -> NotchNotificationStrings { NotchNotificationStrings() }
}
