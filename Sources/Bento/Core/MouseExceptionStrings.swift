// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct MouseExceptionStrings {
    let listTitle = "Apps to leave alone"
    let addButton = "Add an app…"
    let removeButton = "Remove"
    let captionSmoothScroll = "The wheel keeps its plain steps in these apps, for apps that read it their own way, like 3D and design tools."
    let captionLinearScroll = "The wheel keeps the pace macOS gives it in these apps, for games and 3D tools that count the notches themselves."
    let captionScrollSpeed = "The wheel keeps its normal speed in these apps while the speed modifier is held."
    let captionScrollDirection = "The wheel keeps the direction macOS gives it in these apps."
    let captionNavigation = "The side buttons keep doing whatever these apps already do with them."
    let captionButtonShortcuts = "Your extra mouse buttons stay quiet in these apps, and the press reaches them instead."
    let captionMiddleClick = "A three finger click stays a normal click in these apps."
    let captionFocusFollowsMouse = "Hovering does not change focus or raise a window in these apps."
    let captionSuperKey = "While any of these apps is open, even in the background, Super Key pauses and the chosen key works normally."
    let pausedSuperKey = "Paused while a selected app is open"

    func caption(for scope: MouseExceptionScope) -> String {
        switch scope {
        case .smoothScroll: return captionSmoothScroll
        case .linearScroll: return captionLinearScroll
        case .scrollSpeed: return captionScrollSpeed
        case .scrollDirection: return captionScrollDirection
        case .focusFollowsMouse: return captionFocusFollowsMouse
        case .navigation: return captionNavigation
        case .buttonShortcuts: return captionButtonShortcuts
        case .middleClick: return captionMiddleClick
        case .superKey: return captionSuperKey
        }
    }
}

extension FeatureStrings {
    static func mouseExceptions(_ language: AppLanguage) -> MouseExceptionStrings { .enUS }
}

extension MouseExceptionStrings {
    static let enUS = MouseExceptionStrings()
}
