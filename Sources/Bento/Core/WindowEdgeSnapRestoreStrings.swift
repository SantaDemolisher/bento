// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

struct WindowEdgeSnapRestoreStrings {
    let title: String
    let caption: String

    static func localized(_ language: AppLanguage) -> WindowEdgeSnapRestoreStrings {
        switch language {
        case .enUS: return .init(title: "Restore size when dragging a snapped window away", caption: "Drag a snapped window out of its place and it returns to the size it had before snapping, with the pointer kept at the same spot on its title bar. Apps listed under Ignore apps are skipped.")
        }
    }
}
