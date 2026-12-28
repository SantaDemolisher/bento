// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the display brightness feature. Same contract as the other
/// FeatureStrings structs: memberwise init in declaration order, one static
/// per language, all in this file.
struct BrightnessFeatureStrings {
    let pageTitle = "Displays"
    let hubDescription = "Brightness and power controls for every display"
    let enable = "Control displays"
    let enableCaption = "Brightness and on or off controls for the built-in and external displays, here and in the menu bar panel."
    let externalCaption = "External displays are adjusted through the same protocol as their own buttons. When the connection cannot carry it, as with HDMI adapters, the slider dims the picture instead, so brightness control works either way."
    let noDisplays = "No display found."
    let displayOff = "Off"
    let turnOffDisplay = "Turn off display"
    let turnOnDisplay = "Turn on display"
    let lastDisplayCaption = "At least one display must stay on."
    let switchUnavailable = "Display switching is unavailable on this Mac."
    let switchFailed = "Could not change this display."
    let openLidToEnable = "Open the lid to turn on the built-in display."
    let keysToggle = "Brightness keys follow the pointer"
    let keysCaption = "The keyboard brightness keys change the display under the pointer."
    let keyStep = "Brightness key steps"
    let keyStepCaption = "Smaller steps for each press of the brightness keys and display brightness shortcuts."
    let keyStepStandard = "Standard"
    let keyStepHalf = "Half steps"
    let keyStepQuarter = "Quarter steps"
    let osdToggle = "Show brightness when adjusting"
    let osdCaption = "Shows the brightness percentage when you use the brightness keys or sliders."
    let displayBrightnessShortcuts = "Use display brightness shortcuts"
    let displayBrightnessShortcutCaption = "Shortcuts adjust the primary display, or the display under the pointer when pointer following is on."
    let displayBrightnessDecrease = "Decrease display brightness"
    let displayBrightnessIncrease = "Increase display brightness"
    let keyboardLight = "Keyboard light"
    let keyboardLightCaption = "Turns the keyboard backlight on or off."
    let volumeToggle = "Monitor speakers"
    let volumeCaption = "Monitors with speakers of their own get a volume slider here, over the same channel their buttons use. Displays with no speakers never show one."
    let volumeLabel = "Volume"
    let mute = "Mute"
    let unmute = "Unmute"
    let mutedState = "Muted"
    let volumeKeysToggle = "Volume keys reach monitor speakers"
    let volumeKeysCaption = "While the sound comes out of a monitor, the keyboard volume keys move that monitor instead of a level macOS cannot change."
    let keyboardBrightnessShortcuts = "Use keyboard brightness shortcuts"
    let keyboardBrightnessDecrease = "Decrease keyboard brightness"
    let keyboardBrightnessIncrease = "Increase keyboard brightness"
    let softwareDimming = "Dim the picture"
    let extendedDimming = "Extra dimming"
    let islandPromptTitle = "Show brightness in the Dynamic Island?"
    let islandPromptMessage = "The Dynamic Island shows brightness changes only while “Control displays” is on in Displays settings."
    let islandPromptKeepOff = "Keep Off"
    let speakersStep = "Volume step"
    let speakersStepStandard = "Standard (6.25%)"
    let speakersMinimum = "Minimum volume"
    let speakersMinimumCaption = "The volume down key stops here. The mute key works only on monitors with a mute control."
    let speakersMaximum = "Maximum volume"
    let speakersMaximumCaption = "Volume up stops here."

    func mutedVolumeDescription(percent: Int) -> String {
        "\(mutedState), \(percent)%"
    }
}

extension FeatureStrings {
    static func brightness(_ language: AppLanguage) -> BrightnessFeatureStrings { .enUS }
}

extension BrightnessFeatureStrings {
    static let enUS = BrightnessFeatureStrings()
}
