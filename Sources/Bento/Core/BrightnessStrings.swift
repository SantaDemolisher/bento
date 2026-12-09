// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the display brightness feature. Same contract as the other
/// FeatureStrings structs: memberwise init in declaration order, one static
/// per language, all in this file.
struct BrightnessFeatureStrings {
    let pageTitle: String
    let hubDescription: String
    let enable: String
    let enableCaption: String
    let externalCaption: String
    let noDisplays: String
    let displayOff: String
    let turnOffDisplay: String
    let turnOnDisplay: String
    let lastDisplayCaption: String
    let switchUnavailable: String
    let switchFailed: String
    let openLidToEnable: String
    let keysToggle: String
    let keysCaption: String
    let keyStep: String
    let keyStepCaption: String
    let keyStepStandard: String
    let keyStepHalf: String
    let keyStepQuarter: String
    let osdToggle: String
    let osdCaption: String
    let displayBrightnessShortcuts: String
    let displayBrightnessShortcutCaption: String
    let displayBrightnessDecrease: String
    let displayBrightnessIncrease: String
    let keyboardLight: String
    let keyboardLightCaption: String
    let volumeToggle: String
    let volumeCaption: String
    let volumeLabel: String
    let mute: String
    let unmute: String
    let mutedState: String
    let volumeKeysToggle: String
    let volumeKeysCaption: String
    let keyboardBrightnessShortcuts: String
    let keyboardBrightnessDecrease: String
    let keyboardBrightnessIncrease: String
    let softwareDimming: String
    let extendedDimming: String
    let islandPromptTitle: String
    let islandPromptMessage: String
    let islandPromptKeepOff: String
    let speakersStep: String
    let speakersStepStandard: String
    let speakersMinimum: String
    let speakersMinimumCaption: String
    let speakersMaximum: String
    let speakersMaximumCaption: String

    func mutedVolumeDescription(percent: Int) -> String {
        "\(mutedState), \(percent)%"
    }
}

extension FeatureStrings {
    static func brightness(_ language: AppLanguage) -> BrightnessFeatureStrings {
        switch language {
        case .enUS: return .enUS
        }
    }
}

extension BrightnessFeatureStrings {
    static let enUS = BrightnessFeatureStrings(
        pageTitle: "Displays",
        hubDescription: "Brightness and power controls for every display",
        enable: "Control displays",
        enableCaption: "Brightness and on or off controls for the built-in and external displays, here and in the menu bar panel.",
        externalCaption: "External displays are adjusted through the same protocol as their own buttons. When the connection cannot carry it, as with HDMI adapters, the slider dims the picture instead, so brightness control works either way.",
        noDisplays: "No display found.",
        displayOff: "Off",
        turnOffDisplay: "Turn off display",
        turnOnDisplay: "Turn on display",
        lastDisplayCaption: "At least one display must stay on.",
        switchUnavailable: "Display switching is unavailable on this Mac.",
        switchFailed: "Could not change this display.",
        openLidToEnable: "Open the lid to turn on the built-in display.",
        keysToggle: "Brightness keys follow the pointer",
        keysCaption: "The keyboard brightness keys change the display under the pointer.",
        keyStep: "Brightness key steps",
        keyStepCaption: "Smaller steps for each press of the brightness keys and display brightness shortcuts.",
        keyStepStandard: "Standard",
        keyStepHalf: "Half steps",
        keyStepQuarter: "Quarter steps",
        osdToggle: "Show brightness when adjusting",
        osdCaption: "Shows the brightness percentage when you use the brightness keys or sliders.",
        displayBrightnessShortcuts: "Use display brightness shortcuts",
        displayBrightnessShortcutCaption: "Shortcuts adjust the primary display, or the display under the pointer when pointer following is on.",
        displayBrightnessDecrease: "Decrease display brightness",
        displayBrightnessIncrease: "Increase display brightness",
        keyboardLight: "Keyboard light",
        keyboardLightCaption: "Turns the keyboard backlight on or off.",
        volumeToggle: "Monitor speakers",
        volumeCaption: "Monitors with speakers of their own get a volume slider here, over the same channel their buttons use. Displays with no speakers never show one.",
        volumeLabel: "Volume",
        mute: "Mute",
        unmute: "Unmute",
        mutedState: "Muted",
        volumeKeysToggle: "Volume keys reach monitor speakers",
        volumeKeysCaption: "While the sound comes out of a monitor, the keyboard volume keys move that monitor instead of a level macOS cannot change.",
        keyboardBrightnessShortcuts: "Use keyboard brightness shortcuts",
        keyboardBrightnessDecrease: "Decrease keyboard brightness",
        keyboardBrightnessIncrease: "Increase keyboard brightness",
        softwareDimming: "Dim the picture",
        extendedDimming: "Extra dimming",
        islandPromptTitle: "Show brightness in the Dynamic Island?",
        islandPromptMessage: "The Dynamic Island shows brightness changes only while “Control displays” is on in Displays settings.",
        islandPromptKeepOff: "Keep Off",
        speakersStep: "Volume step",
        speakersStepStandard: "Standard (6.25%)",
        speakersMinimum: "Minimum volume",
        speakersMinimumCaption: "The volume down key stops here. The mute key works only on monitors with a mute control.",
        speakersMaximum: "Maximum volume",
        speakersMaximumCaption: "Volume up stops here."
    )

}
