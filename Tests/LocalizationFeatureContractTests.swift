// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import Combine
import CoreAudio
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import VMStatisticsCompat

enum LocalizationFeatureContractTests {
    static func run(_ suite: TestSuite) {
        let strings = L10n.s
        suite.expect(strings.micMuteCaption.contains("Siri"),
               "Mic Mute explains the Siri coverage limit")
        suite.expect(strings.micMutedHUD == "Mic Mute on"
                && strings.micUnmutedHUD == "Mic Mute off",
               "microphone notices report the feature state without certifying silence")
        // A label that says work is under way ends with the ellipsis character,
        // the way the system's own do, not with three periods.
        let working = [strings.homebrewOperationPreparing, strings.homebrewOperationDownloading,
                       strings.homebrewOperationInstalling, strings.homebrewOperationUninstalling,
                       strings.homebrewOperationUpgrading, strings.homebrewOperationFinalizing,
                       strings.homebrewOperationRefreshing]
        suite.expect(working.allSatisfy { !$0.contains("...") && $0.contains("…") },
               "work in progress ends with the ellipsis character")
        // The switcher's captions explain a macOS switcher on ⌘Tab, not
        // typing, so each names the shortcut it is about.
        suite.expect([strings.secureInputSwitcherHeldFormat, strings.secureInputSwitcherUnattributed,
                      strings.secureInputSwitcherUnidentified].allSatisfy { $0.contains("⌘Tab") },
               "switcher secure input copy names ⌘Tab")
        // macOS records the app that was active when secure input turned
        // on, never the one holding it, so the switcher page gives the
        // typing pages' advice for the same state and offers that app in
        // the same words.
        let advice = { (text: String) -> String in
            text.components(separatedBy: CharacterSet(charactersIn: ".。"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .last { !$0.isEmpty } ?? ""
        }
        suite.expect(!advice(strings.secureInputHeldFormat).isEmpty
               && !advice(strings.secureInputUnattributed).isEmpty
               && strings.secureInputSwitcherHeldFormat.contains(advice(strings.secureInputHeldFormat))
               && strings.secureInputSwitcherUnattributed.contains(advice(strings.secureInputUnattributed)),
               "switcher secure input captions give the typing captions' advice")
        let attribution = strings.secureInputHeldFormat.components(separatedBy: ", so ").first ?? ""
        suite.expect(attribution.contains("was the active app")
               && strings.secureInputSwitcherHeldFormat.hasPrefix(attribution),
               "the switcher page offers the recorded app as a lead, never as the holder")
        suite.expect(strings.quickToolsTab == strings.launcherName,
               "Quick panel keeps the same name in Settings")
        suite.expect(strings.dockPreviewBackgroundOpacityGlassCaption != strings.dockPreviewBackgroundOpacityCaption,
               "Dock Preview background explains why Liquid Glass turns it off")
        suite.expect(strings.dockPreviewCurrentSpaceOnlyCaption != strings.switcherCurrentSpaceOnlyCaption,
               "Dock Preview explains its own desktop scope")
        suite.expect(GlobalShortcutRole.switcher.title(strings) != strings.switcherSection,
               "the cross-app switcher shortcut is named for apps, not after the window switcher")
        // Shortcut recording (#308).
        suite.expect(!ShortcutRecordingCaption.text(strings, canClear: false).isEmpty
               && !ShortcutRecordingCaption.text(strings, canClear: false)
                   .contains(strings.shortcutDeleteHint),
               "a field that cannot clear never promises that Delete clears")
        suite.expect(ShortcutRecordingCaption.text(strings, canClear: true)
                   .contains(strings.shortcutDeleteHint),
               "a field that can clear says so")
        suite.expect(strings.shortcutPressKeys.count <= 16,
               "the waiting cap stays short enough for the field")

        let infoPlist = NSDictionary(contentsOfFile: "Resources/Info.plist") as? [String: Any]
        let baseAudioPrompt = infoPlist?["NSAudioCaptureUsageDescription"] as? String ?? ""
        suite.expect(baseAudioPrompt.contains("Bento uses each app's audio"),
               "the audio permission prompt says what Bento does with the sound")
        let organizerFolderPromptKeys = [
            "NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription",
            "NSNetworkVolumesUsageDescription", "NSRemovableVolumesUsageDescription",
        ]
        suite.expect(organizerFolderPromptKeys.allSatisfy {
                   !(infoPlist?[$0] as? String ?? "").isEmpty
               },
               "the organizer declares every supported custom destination permission")
        // A language declared without its folder makes the system offer the app
        // in it and then show every permission prompt in English.
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: "Resources")) ?? []
        suite.expect(infoPlist?["CFBundleLocalizations"] as? [String] == ["en"]
                     && !folders.contains { $0.hasSuffix(".lproj") },
                     "the bundle claims English, the only language it speaks")
        // The fan helper's launchd plist ships with the release identifier in
        // three places, and the Developer build rewrites each one so the two
        // apps can run side by side. A fourth mention added without a matching
        // rewrite would leave the Developer build asking launchd for a service
        // that is registered under the other name, and fan control would just
        // never answer.
        let helperTemplate = (try? String(
            contentsOfFile: "Resources/com.sachinmitra.bento.fan-control.plist",
            encoding: .utf8)) ?? ""
        suite.expect(!helperTemplate.isEmpty, "the helper template reads back")
        let releaseHelperID = "com.sachinmitra.bento.fan-control"
        let mentions = helperTemplate.components(separatedBy: releaseHelperID).count - 1
        suite.expect(mentions == 3,
               "the helper template names the release service exactly where the build rewrites it (\(mentions))")
        let buildText = (try? String(contentsOfFile: "build.sh", encoding: .utf8)) ?? ""
        for key in ["Set :Label $FAN_HELPER_ID",
                    "Set :BundleProgram Contents/Library/LaunchServices/$FAN_HELPER_ID",
                    "Delete :MachServices:" + releaseHelperID,
                    "Add :MachServices:$FAN_HELPER_ID"] {
            suite.expect(buildText.contains(key), "the Developer build rewrites \(key)")
        }
        // Every shortcut the app ships with is written to disk as a string and
        // read back on the next launch. One that does not survive the trip
        // would leave that feature with no shortcut at all, on a fresh install,
        // with nothing to show for it.
        let defaultShortcuts: [(String, GlobalShortcut)] = [
            ("cameraPreviewDefault", GlobalShortcut.cameraPreviewDefault),
            ("clipboardDefault", GlobalShortcut.clipboardDefault),
            ("colorPickerDefault", GlobalShortcut.colorPickerDefault),
            ("commandBarDefault", GlobalShortcut.commandBarDefault),
            ("finderRenameDefault", GlobalShortcut.finderRenameDefault),
            ("keepAwakeDefault", GlobalShortcut.keepAwakeDefault),
            ("micMuteDefault", GlobalShortcut.micMuteDefault),
            ("notchDefault", GlobalShortcut.notchDefault),
            ("pastePlainDefault", GlobalShortcut.pastePlainDefault),
            ("pointerNextDisplayDefault", GlobalShortcut.pointerNextDisplayDefault),
            ("quickLauncherDefault", GlobalShortcut.quickLauncherDefault),
            ("radialMenuDefault", GlobalShortcut.radialMenuDefault),
            ("scratchpadDefault", GlobalShortcut.scratchpadDefault),
            ("screenOCRDefault", GlobalShortcut.screenOCRDefault),
            ("screenRecorderDefault", GlobalShortcut.screenRecorderDefault),
            ("screenshotClipboardDefault", GlobalShortcut.screenshotClipboardDefault),
            ("screenshotDefault", GlobalShortcut.screenshotDefault),
            ("screenshotFullScreenDefault", GlobalShortcut.screenshotFullScreenDefault),
            ("screenshotLastCaptureDefault", GlobalShortcut.screenshotLastCaptureDefault),
            ("shelfDefault", GlobalShortcut.shelfDefault),
            ("snippetLibraryDefault", GlobalShortcut.snippetLibraryDefault),
            ("soundOutputSwitcherDefault", GlobalShortcut.soundOutputSwitcherDefault),
            ("switcherDefault", GlobalShortcut.switcherDefault),
            ("switcherWindowDefault", GlobalShortcut.switcherWindowDefault),
            ("windowDirectionalDefault", GlobalShortcut.windowDirectionalDefault),
            ("windowLayoutBottomDefault", GlobalShortcut.windowLayoutBottomDefault),
            ("windowLayoutBottomLeftDefault", GlobalShortcut.windowLayoutBottomLeftDefault),
            ("windowLayoutBottomRightDefault", GlobalShortcut.windowLayoutBottomRightDefault),
            ("windowLayoutCenterDefault", GlobalShortcut.windowLayoutCenterDefault),
            ("windowLayoutCenterThirdDefault", GlobalShortcut.windowLayoutCenterThirdDefault),
            ("windowLayoutLeftDefault", GlobalShortcut.windowLayoutLeftDefault),
            ("windowLayoutLeftThirdDefault", GlobalShortcut.windowLayoutLeftThirdDefault),
            ("windowLayoutLeftTwoThirdsDefault", GlobalShortcut.windowLayoutLeftTwoThirdsDefault),
            ("windowLayoutMaximizeDefault", GlobalShortcut.windowLayoutMaximizeDefault),
            ("windowLayoutNextDisplayDefault", GlobalShortcut.windowLayoutNextDisplayDefault),
            ("windowLayoutRestoreDefault", GlobalShortcut.windowLayoutRestoreDefault),
            ("windowLayoutRightDefault", GlobalShortcut.windowLayoutRightDefault),
            ("windowLayoutRightThirdDefault", GlobalShortcut.windowLayoutRightThirdDefault),
            ("windowLayoutRightTwoThirdsDefault", GlobalShortcut.windowLayoutRightTwoThirdsDefault),
            ("windowLayoutTopDefault", GlobalShortcut.windowLayoutTopDefault),
            ("windowLayoutTopLeftDefault", GlobalShortcut.windowLayoutTopLeftDefault),
            ("windowLayoutTopRightDefault", GlobalShortcut.windowLayoutTopRightDefault),
        ]
        suite.expect(defaultShortcuts.count == 42, "every default shortcut is in the round trip")
        var brokenShortcuts: [String] = []
        for (name, shortcut) in defaultShortcuts {
            guard let restored = GlobalShortcut(storageValue: shortcut.storageValue),
                  restored.storageValue == shortcut.storageValue else {
                brokenShortcuts.append(name)
                continue
            }
        }
        suite.expect(brokenShortcuts.isEmpty,
               "a default shortcut survives being written and read back (\(brokenShortcuts.joined(separator: ", ")))")
        // A restored backup is filtered by valueLooksRight, so a setting whose
        // own registered default fails that filter would be dropped on import
        // and come back at its factory value with nothing said. The app's own
        // defaults are the one set guaranteed to be valid, so they are the
        // honest fixture for it.
        var rejectedByOwnFilter: [String] = []
        for key in SettingsBackupSupport.exportKeys().sorted() {
            guard let value = Defaults.registeredDefaults[key] else { continue }
            if !SettingsBackupSupport.valueLooksRight(key, value) {
                rejectedByOwnFilter.append(key)
            }
        }
        suite.expect(rejectedByOwnFilter.isEmpty,
               "a restored backup keeps every setting the app itself ships (\(rejectedByOwnFilter.prefix(6).joined(separator: ", ")))")

    }
}
