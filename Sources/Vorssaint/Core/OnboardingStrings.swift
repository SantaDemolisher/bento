// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

/// Bento: onboarding — the first-run walkthrough's own text. English for
/// every language, like the rest of Bento's new features.
struct OnboardingStrings {
    struct Card {
        let title: String
        let detail: String
    }

    let welcomeBody: String
    let welcomeLauncherTitle: String
    let welcomeLauncherBody: String
    let welcomePanelTitle: String
    let welcomePanelBody: String
    let welcomeChoiceTitle: String
    let welcomeChoiceBody: String

    let purposeTitle: String
    let purposeBody: String
    let helperNote: String
    let unavailableOnThisMac: String
    let launcherShortcutLabel: String
    let optionSpace: String
    let commandSpace: String
    let keepShortcutFormat: String
    let optionSpaceNote: String
    let commandSpaceNote: String
    let launcherAINote: String
    let extrasTitle: String
    let extrasCaption: String
    let exactTitle: String
    let exactCaption: String
    let changeLater: String

    let permissionsLater: String

    let doneTitle: String
    let doneBody: String
    let doneLauncherFormat: String
    let doneHint: String

    let launcher: Card
    let menuBar: Card
    let batteryFans: Card
    let aiUsage: Card
    let homeFocus: Card
    let windows: Card
    let filesLinks: Card

    let recall: Card
    let recallNote: String
    let selectionActions: Card
    let selectionActionsNote: String

    func card(_ point: OnboardingStartingPoint) -> Card {
        switch point {
        case .launcher: return launcher
        case .menuBar: return menuBar
        case .batteryFans: return batteryFans
        case .aiUsage: return aiUsage
        case .homeFocus: return homeFocus
        case .windows: return windows
        case .filesLinks: return filesLinks
        }
    }

    func card(_ optIn: OnboardingOptIn) -> Card {
        switch optIn {
        case .recall: return recall
        case .selectionActions: return selectionActions
        }
    }

    /// What picking an opt-in brings with it, shown as soon as it is picked.
    func note(_ optIn: OnboardingOptIn) -> String {
        switch optIn {
        case .recall: return recallNote
        case .selectionActions: return selectionActionsNote
        }
    }

    static let english = OnboardingStrings(
        welcomeBody: "The small Mac utilities you’d otherwise install one by one, in one menu bar app.",
        welcomeLauncherTitle: "A launcher for everything",
        welcomeLauncherBody: "Open apps and files, do quick math and reach every Bento tool from one shortcut.",
        welcomePanelTitle: "Your Mac at a glance",
        welcomePanelBody: "Today’s calendar and weather, Wi-Fi, Bluetooth, sound and battery in one panel.",
        welcomeChoiceTitle: "Only what you pick",
        welcomeChoiceBody: "Next, choose what you want. Everything else stays off until you turn it on.",
        purposeTitle: "What do you want Bento for?",
        purposeBody: "Pick as many as you like. Only these get turned on, and you can change them any time in Settings › Features.",
        helperNote: "Needs a small helper you approve the first time you use it.",
        unavailableOnThisMac: "Not available on this Mac.",
        launcherShortcutLabel: "Open with",
        optionSpace: "⌥ Space",
        commandSpace: "⌘ Space",
        keepShortcutFormat: "Keep %@",
        optionSpaceNote: "Spotlight keeps ⌘ Space.",
        commandSpaceNote: "Bento uses ⌘ Space instead of Spotlight while it’s running. Spotlight gets it back when Bento quits, and you can change it in Settings › Launcher.",
        launcherAINote: "AI chat in the launcher is optional. It uses Ollama on this Mac if you install it, or your own Anthropic key. Bento never downloads a model.",
        extrasTitle: "Optional extras",
        extrasCaption: "Off unless you pick them. They rely on other software or downloads.",
        exactTitle: "Choose exact features",
        exactCaption: "Fine-tune the list one feature at a time.",
        changeLater: "Everything else stays off. Turn features on or off later in Settings › Features.",
        permissionsLater: "Anything else can wait. Settings › Set Up Bento walks you through the rest whenever you like.",
        doneTitle: "You’re all set",
        doneBody: "Bento is in your menu bar.",
        doneLauncherFormat: "Press %@ to open the launcher.",
        doneHint: "Click the Bento icon at the top right of the screen. Settings › Set Up Bento finishes any permissions you skipped.",
        launcher: .init(title: "Launcher",
                        detail: "The Command Bar: apps, files, quick math and every Bento command from the keyboard."),
        menuBar: .init(title: "Menu bar essentials",
                       detail: "Overview and Today with calendar and weather, plus Wi-Fi, Bluetooth, sound and battery."),
        batteryFans: .init(title: "Battery & fans",
                           detail: "A charge limit that protects the battery, and fan control."),
        aiUsage: .init(title: "AI usage",
                       detail: "Your Claude and Codex limits, and when they reset."),
        homeFocus: .init(title: "Home & focus",
                         detail: "Home routines and Hue lights, Focus sessions and Keep Awake."),
        windows: .init(title: "Windows",
                       detail: "A window switcher, snapping and layouts, and Dock previews."),
        filesLinks: .init(title: "Files & links",
                          detail: "Clipboard history, file tools, and links that open in the right browser."),
        recall: .init(title: "Recall",
                      detail: "Search what was on your screen earlier."),
        recallNote: "Recall reads screen history from screenpipe, a separate app you install and run yourself. screenpipe records your screen all the time and keeps it on this Mac, which can take several gigabytes. Bento downloads nothing for it, and you can turn it off any time in Settings › Features.",
        selectionActions: .init(title: "Selection actions",
                                detail: "A toolbar for selected text: translate, rewrite, copy and more."),
        selectionActionsNote: "Translate uses Apple’s on-device language packs, and macOS asks before downloading each language. Rewrite uses Ollama only if you install it. Bento downloads nothing itself, and you can turn this off any time in Settings › Features."
    )
}

extension FeatureStrings {
    static func onboarding(_ language: AppLanguage) -> OnboardingStrings {
        switch language {
        case .enUS, .ptBR, .tr, .ru, .es, .sk, .de, .fr, .it, .ja, .ko, .zhHans, .zhTW, .zhHK, .uk:
            return .english
        }
    }
}
