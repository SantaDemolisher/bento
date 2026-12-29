// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct MouseButtonFeatureStrings {
    let pageTitle = "Mouse button shortcuts"
    let hubDescription = "Extra buttons and side-wheel directions press a key combination you choose."
    let enableLabel = "Use extra buttons as shortcuts"
    let enableCaption = "Each extra button or side-wheel direction can press a key combination for you. While it has a shortcut, it stops doing what it did before."
    let addButton = "Add a button or side wheel"
    let captureWheel = "That button already opens the radial menu. Pick another one, or free it there first."
    let captureHint = "If nothing happens, your mouse’s own software may already be using that control."
    let middleButtonName = "Middle button"
    let backButtonName = "Back side button"
    let forwardButtonName = "Forward side button"
    let otherButtonFormat = "Button %d"      // "Button %d"
    let removeButton = "Remove"
    let emptyCaption = "No shortcuts yet. Add a button or side-wheel direction."
    let manageButton = "Set up…"
    let panelCaption = "Extra buttons and side-wheel directions press key combinations you choose."
    let sideWheelLeftName = "Side wheel left"
    let sideWheelRightName = "Side wheel right"
    let spacesEnableLabel = "Switch Spaces by dragging a button"
    let spacesEnableCaption = "Hold the chosen button and drag: left or right moves one Space over, up opens Mission Control, down opens App Exposé. A short click still does what it always did."
    let spacesShortcutsOffNote = "The Mission Control keyboard shortcuts are switched off in System Settings, so this gesture has nothing to ask for."
    // The drag capture cannot borrow the shortcut capture's strings: it
    // refuses the side wheel by design, and its refusals must not point at a
    // list that is off screen with the shortcut switch off. New fields, so the
    // memberwise initializer makes a missing language a compile error.
    let spacesFollowsDragLabel = "Spaces follow the drag"
    let spacesFollowsDragCaption = "Dragging right brings the Space on the left, the way a trackpad swipe carries it along with your fingers."
}
