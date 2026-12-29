// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The launcher's new words. English only, for every language, until Bento
/// is translated.
struct LauncherFeatureStrings {
    // Sources
    let sourceBrowserTabs = "Browser Tabs"
    let sourceBookmarks = "Bookmarks"
    let sourceHistory = "Browser History"
    let sourceContacts = "Contacts"
    let sourceCalendar = "Calendar"
    let sourceRecentDocuments = "Recent Documents"
    let sourceScriptCommands = "Script Commands"
    let sourceAI = "AI"
    let sourceScreenHistory = "Screen History"
    let sourceRecentSearches = "Recent Searches"
    let clearRecentSearches = "Clear Recent Searches"

    // Row captions
    let tabCaptionFormat = "Open tab · %@"
    let bookmarkCaptionFormat = "Bookmark · %@"
    let historyCaptionFormat = "History · %@"
    let contactCaption = "Contact"
    let recentCaption = "Recent document"
    let scriptChanged = "Script command changed. Reopen the launcher."
    let scriptCaption = "Script command"
    let allowTabsFormat = "Allow Bento to Search %@ Tabs"
    let allowTabsCaption = "Asks macOS once for Automation access"

    // Fallbacks
    let fallbackHeadingFormat = "Use “%@” with…"
    let askAIFormat = "Ask AI “%@”"
    let searchWebFormat = "Search %@ for “%@”"
    let searchScreenHistoryFormat = "Search Screen History for “%@”"

    // AI
    let askAITitle = "Ask AI"
    let aiChatPlaceholder = "Ask a follow-up…"
    let aiThinking = "Thinking…"
    let aiStopped = "Stopped"
    let aiNoModel = "No local model is installed in Ollama. Run `ollama pull llama3.2` in Terminal, or add an Anthropic key in Settings › Launcher."
    let aiOllamaUnreachable = "Ollama is not answering on 127.0.0.1:11434. Start it, or switch to Anthropic in Settings › Launcher."
    let aiNeedsKey = "Add your Anthropic API key in Settings › Launcher, or switch to Ollama."
    let aiFixGrammar = "Fix Spelling and Grammar"
    let aiSummarize = "Summarize"
    let aiExplain = "Explain This"
    let aiImprove = "Improve Writing"
    let aiShorter = "Make Shorter"
    let aiTranslate = "Translate to English"
    let aiContextSelection = "on the selected text"
    let aiContextClipboard = "on the clipboard"
    let aiNoText = "Select some text or copy it first."
    let aiYou = "You"

    // Pages
    let pageBack = "Back"
    let pageLoading = "Loading…"
    let pageEmpty = "Nothing here"
    let actionCopy = "Copy"
    let actionPaste = "Paste"
    let actionOpen = "Open"
    let actionContinueChat = "Continue in Chat"
    let actionCopyURL = "Copy URL"
    let actionQuickLook = "Quick Look"
    let primaryRun = "Run"
    let primaryOpen = "Open"
    let primarySwitch = "Switch to Tab"
    let primaryPaste = "Paste"
    let primaryCopy = "Copy"
    let primarySend = "Send"
    let primarySubmit = "Run"
    let formStepFormat = "%d of %d"

    // Answers
    let currencyCaption = "Currency · rates from the European Central Bank"
    let currencyStale = "Currency · offline rates"
    let currencyRetry = "Rates unavailable. Press Return to retry."
    let timeZoneCaptionFormat = "%@ · %@"
    let defineFormat = "Define “%@”"
    let defineCaption = "Dictionary"

    // Built-ins
    let restartFinder = "Restart Finder"
    let restartDock = "Restart Dock"
    let mySchedule = "My Schedule"
    let myScheduleEmpty = "Nothing on your calendar today or tomorrow"
    let calendarNeedsAccess = "Calendar access is off. Allow it in System Settings › Privacy & Security › Calendars."
    let contactsNeedsAccess = "Contacts access is off. Allow it in System Settings › Privacy & Security › Contacts."
    let searchScreenHistory = "Search Screen History"
    let screenHistoryUnavailable = "Screen history (screenpipe) is not running on localhost:3030."
    let startTimerFormat = "Start a %@ Timer"
    let timerCaption = "Timer"
    let systemCaption = "System"

    // Settings
    let settingsSection = "Launcher"
    let settingsAIProvider = "AI provider"
    let settingsOllama = "Ollama (on this Mac)"
    let settingsAnthropic = "Anthropic API"
    let settingsModel = "Model"
    let settingsRefreshModels = "Refresh"
    let settingsAPIKey = "Anthropic API key"
    let settingsAPIKeySaved = "Saved in your Keychain"
    let settingsAPIKeyRemove = "Remove Key"
    let settingsAINetworkNote = "Settings asks Ollama on this Mac for its model list. Ollama commands use local models. Anthropic sends the prompt and the text you chose to api.anthropic.com when you run a command."
    let settingsScriptFolders = "Script command folders"
    let settingsScriptFoldersNote = "Raycast-compatible script commands (@raycast.title, mode, arguments) in these folders show up in the launcher."
    let settingsAddFolder = "Add Folder…"
    let settingsSearchEngine = "Web search"
    let settingsRememberQuery = "Reopen with the last search"
    let settingsBrowsers = "Browsers"
    let settingsBrowsersNote = "Bookmarks and history are read from the browsers’ own files on this Mac. Open tabs need Automation access per browser; Safari also needs Full Disk Access."
    let settingsCurrencyNote = "Currency rates are fetched from frankfurter.app at most twice a day, only after you type a conversion."
}

extension LauncherFeatureStrings {
    static let enUS = LauncherFeatureStrings()
}

extension FeatureStrings {
    static func launcher(_ language: AppLanguage) -> LauncherFeatureStrings {
        // English for every language until Bento is translated.
        _ = language
        return .enUS
    }
}
