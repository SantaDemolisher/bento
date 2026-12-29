// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// User-facing copy when an incoming file fails to finish saving
/// or cannot fit on the shelf after it was accepted.
struct ShelfPromiseDeliveryStrings {
    let failedTitle = "Couldn’t add attachment"
    let failedBody = "The file never finished saving to the shelf."
    let fullTitle = "Shelf is full"
    let fullBody = "The attachment finished saving but there is no room left on the shelf."
    let okButton = "OK"

    static func localized(_ language: AppLanguage) -> ShelfPromiseDeliveryStrings { .init() }
}
