// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

/// Bento: onboarding — the first-run walkthrough's own text. English for
/// every language, like the rest of Bento's new features.
struct OnboardingStrings {
    struct Card {
        let title: String
        let detail: String
    }

    let welcomeBody = "The small Mac utilities you’d otherwise install one by one, in one menu bar app."
    let welcomeLauncherTitle = "A launcher for everything"
    let welcomeLauncherBody = "Open apps and files, do quick math and reach every Bento tool from one shortcut."
    let welcomePanelTitle = "Your Mac at a glance"
    let welcomePanelBody = "Today’s calendar and weather, Wi-Fi, Bluetooth, sound and battery in one panel."
    let welcomeChoiceTitle = "Only what you pick"
    let welcomeChoiceBody = "Next, choose what you want. Everything else stays off until you turn it on."

    let purposeTitle = "What do you want Bento for?"
    let purposeBody = "Pick as many as you like. Only these get turned on, and you can change them any time in Settings › Features."
    let helperNote = "Needs a small helper you approve the first time you use it."
    let unavailableOnThisMac = "Not available on this Mac."
    let launcherShortcutLabel = "Open with"
    let optionSpace = "⌥ Space"
    let commandSpace = "⌘ Space"
    let keepShortcutFormat = "Keep %@"
    let optionSpaceNote = "Spotlight keeps ⌘ Space."
    let commandSpaceNote = "Bento uses ⌘ Space instead of Spotlight while it’s running. Spotlight gets it back when Bento quits, and you can change it in Settings › Launcher."
    let launcherAINote = "AI in the launcher is optional. It uses Apple Intelligence or Ollama on this Mac, or your own Anthropic key. Bento never downloads a model."
    let extrasTitle = "Optional extras"
    let extrasCaption = "Off unless you pick them. They rely on other software or downloads."
    let exactTitle = "Choose exact features"
    let exactCaption = "Fine-tune the list one feature at a time."
    let changeLater = "Everything else stays off. Turn features on or off later in Settings › Features."

    let permissionsLater = "Anything else can wait. Settings › Set Up Bento walks you through the rest whenever you like."

    let doneTitle = "You’re all set"
    let doneBody = "Bento is in your menu bar."
    let doneLauncherFormat = "Press %@ to open the launcher."
    let doneHint = "Click the Bento icon at the top right of the screen. Settings › Set Up Bento finishes any permissions you skipped."

    let launcher = Card(title: "Launcher",
                        detail: "The Command Bar: apps, files, quick math and every Bento command from the keyboard.")
    let menuBar = Card(title: "Menu bar essentials",
                       detail: "Overview and Today with calendar and weather, plus Wi-Fi, Bluetooth, sound and battery.")
    let batteryFans = Card(title: "Battery & fans",
                           detail: "A charge limit that protects the battery, and fan control.")
    let aiUsage = Card(title: "AI usage",
                       detail: "Your Claude and Codex limits, and when they reset.")
    let homeFocus = Card(title: "Home & focus",
                         detail: "Home routines and Hue lights, Focus sessions and Keep Awake.")
    let windows = Card(title: "Windows",
                       detail: "A window switcher, snapping and layouts, and Dock previews.")
    let filesLinks = Card(title: "Files & links",
                          detail: "Clipboard history, file tools, and links that open in the right browser.")

    let recall = Card(title: "Recall",
                      detail: "Search what was on your screen earlier.")
    let recallNote = "Recall reads screen history from screenpipe, a separate app you install and run yourself. screenpipe records your screen all the time and keeps it on this Mac, which can take several gigabytes. Bento downloads nothing for it, and you can turn it off any time in Settings › Features."
    let selectionActions = Card(title: "Selection actions",
                                detail: "A toolbar for selected text: translate, rewrite, copy and more.")
    let selectionActionsNote = "Translate uses Apple’s on-device language packs, and macOS asks before downloading each language. Rewrite uses Apple Intelligence, or Ollama if you install it. Bento downloads nothing itself, and you can turn this off any time in Settings › Features."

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

    static let english = OnboardingStrings()
}

extension FeatureStrings {
    static func onboarding(_ language: AppLanguage) -> OnboardingStrings {
        switch language {
        case .enUS:
            return .english
        }
    }
}
