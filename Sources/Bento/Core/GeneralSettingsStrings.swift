// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Plain-language copy for the General page: one short line per control and
/// one per panel section, so the page explains itself without paragraphs.
struct GeneralSettingsStrings {
    let appearanceCaption = "Applies to Bento’s own windows and panels, not to the whole Mac."
    let launchAtLoginCaption = "Opens by itself every time you turn on your Mac."
    let liquidGlassCaption = "See-through, glass-like panels."
    let liquidGlassOtherWindows = "Other windows and panels"
    let panelIntro = "Click Bento’s icon in the menu bar to open the panel. Its tabs appear in this order."
    let panelReorderHint = "Drag to reorder. Switch off anything you don’t need."
    let menuBarIconTitle = "Menu bar icon"
    let menuBarIconCaption = "Choose the icon Bento shows in the menu bar."
    let menuBarIconOther = "Other symbol"
    let menuBarIconOtherCaption = "Type the name of any SF Symbol. Leave it empty to use the Bento icon."
    let menuBarIconUnknown = "This Mac has no symbol with that name."
    let menuBarIconReset = "Use the Bento icon"
    let iconMissingTitle = "Can’t find the icon?"
    let iconMissingCaption = "A crowded menu bar can hide it, especially on Macs with a notch."
}
