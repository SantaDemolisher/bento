// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Plain-language copy for the General page: one short line per control and
/// one per panel section, so the page explains itself without paragraphs.
struct GeneralSettingsStrings {
    let pageDescription = "How Bento starts, how it looks and what its menu bar panel shows."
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
    let sectionKeepAwake = "Keeps your Mac awake for as long as you want."
    let sectionDisplays = "Brightness of your displays."
    let sectionMixer = "Volume of each app, one slider each."
    let sectionSystem = "Processor, graphics and memory at a glance."
    let sectionNetwork = "Internet speed and which apps are using it."
    let sectionDisks = "Free space and disk activity."
    let sectionPower = "Battery, charging and power use."
    let sectionFanControl = "Fan speeds and your own fan curve."
    let sectionUtilities = "Screenshots, cleaner, updates and other tools."
    let sectionControls = "Switches for mouse, keyboard and window features."
    let sectionToggles = "One-click actions like dark mode and muting the mic."
}

extension FeatureStrings {
    static func generalSettings(_ language: AppLanguage) -> GeneralSettingsStrings { .enUS }
}

extension GeneralSettingsStrings {

    static let enUS = GeneralSettingsStrings()
}
