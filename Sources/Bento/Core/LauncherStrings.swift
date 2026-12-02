// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The launcher's new words. English only, for every language, until Bento
/// is translated.
struct LauncherFeatureStrings {
    // Sources
    let sourceBrowserTabs: String
    let sourceBookmarks: String
    let sourceHistory: String
    let sourceContacts: String
    let sourceCalendar: String
    let sourceRecentDocuments: String
    let sourceScriptCommands: String
    let sourceAI: String
    let sourceScreenHistory: String
    let sourceRecentSearches: String
    let clearRecentSearches: String

    // Row captions
    let tabCaptionFormat: String
    let bookmarkCaptionFormat: String
    let historyCaptionFormat: String
    let contactCaption: String
    let recentCaption: String
    let scriptChanged = "Script command changed. Reopen the launcher."
    let scriptCaption: String
    let allowTabsFormat: String
    let allowTabsCaption: String

    // Fallbacks
    let fallbackHeadingFormat: String
    let askAIFormat: String
    let searchWebFormat: String
    let searchScreenHistoryFormat: String

    // AI
    let askAITitle: String
    let aiChatPlaceholder: String
    let aiThinking: String
    let aiStopped: String
    let aiNoModel: String
    let aiOllamaUnreachable: String
    let aiNeedsKey: String
    let aiFixGrammar: String
    let aiSummarize: String
    let aiExplain: String
    let aiImprove: String
    let aiShorter: String
    let aiTranslate: String
    let aiContextSelection: String
    let aiContextClipboard: String
    let aiNoText: String
    let aiYou: String

    // Pages
    let pageBack: String
    let pageLoading: String
    let pageEmpty: String
    let actionCopy: String
    let actionPaste: String
    let actionOpen: String
    let actionContinueChat: String
    let actionCopyURL: String
    let actionQuickLook: String
    let primaryRun: String
    let primaryOpen: String
    let primarySwitch: String
    let primaryPaste: String
    let primaryCopy: String
    let primarySend: String
    let primarySubmit: String
    let formStepFormat: String

    // Answers
    let currencyCaption: String
    let currencyStale: String
    let timeZoneCaptionFormat: String
    let defineFormat: String
    let defineCaption: String

    // Built-ins
    let restartFinder: String
    let restartDock: String
    let mySchedule: String
    let myScheduleEmpty: String
    let calendarNeedsAccess: String
    let contactsNeedsAccess: String
    let searchScreenHistory: String
    let screenHistoryUnavailable: String
    let startTimerFormat: String
    let timerCaption: String
    let systemCaption: String

    // Settings
    let settingsSection: String
    let settingsAIProvider: String
    let settingsOllama: String
    let settingsAnthropic: String
    let settingsModel: String
    let settingsRefreshModels: String
    let settingsAPIKey: String
    let settingsAPIKeySaved: String
    let settingsAPIKeyRemove: String
    let settingsAINetworkNote: String
    let settingsScriptFolders: String
    let settingsScriptFoldersNote: String
    let settingsAddFolder: String
    let settingsSearchEngine: String
    let settingsRememberQuery: String
    let settingsBrowsers: String
    let settingsBrowsersNote: String
    let settingsCurrencyNote: String
}

extension LauncherFeatureStrings {
    static let enUS = LauncherFeatureStrings(
        sourceBrowserTabs: "Browser Tabs",
        sourceBookmarks: "Bookmarks",
        sourceHistory: "Browser History",
        sourceContacts: "Contacts",
        sourceCalendar: "Calendar",
        sourceRecentDocuments: "Recent Documents",
        sourceScriptCommands: "Script Commands",
        sourceAI: "AI",
        sourceScreenHistory: "Screen History",
        sourceRecentSearches: "Recent Searches",
        clearRecentSearches: "Clear Recent Searches",
        tabCaptionFormat: "Open tab · %@",
        bookmarkCaptionFormat: "Bookmark · %@",
        historyCaptionFormat: "History · %@",
        contactCaption: "Contact",
        recentCaption: "Recent document",
        scriptCaption: "Script command",
        allowTabsFormat: "Allow Bento to Search %@ Tabs",
        allowTabsCaption: "Asks macOS once for Automation access",
        fallbackHeadingFormat: "Use “%@” with…",
        askAIFormat: "Ask AI “%@”",
        searchWebFormat: "Search %@ for “%@”",
        searchScreenHistoryFormat: "Search Screen History for “%@”",
        askAITitle: "Ask AI",
        aiChatPlaceholder: "Ask a follow-up…",
        aiThinking: "Thinking…",
        aiStopped: "Stopped",
        aiNoModel: "No local model is installed in Ollama. Run `ollama pull llama3.2` in Terminal, or add an Anthropic key in Settings › Launcher.",
        aiOllamaUnreachable: "Ollama is not answering on 127.0.0.1:11434. Start it, or switch to Anthropic in Settings › Launcher.",
        aiNeedsKey: "Add your Anthropic API key in Settings › Launcher, or switch to Ollama.",
        aiFixGrammar: "Fix Spelling and Grammar",
        aiSummarize: "Summarize",
        aiExplain: "Explain This",
        aiImprove: "Improve Writing",
        aiShorter: "Make Shorter",
        aiTranslate: "Translate to English",
        aiContextSelection: "on the selected text",
        aiContextClipboard: "on the clipboard",
        aiNoText: "Select some text or copy it first.",
        aiYou: "You",
        pageBack: "Back",
        pageLoading: "Loading…",
        pageEmpty: "Nothing here",
        actionCopy: "Copy",
        actionPaste: "Paste",
        actionOpen: "Open",
        actionContinueChat: "Continue in Chat",
        actionCopyURL: "Copy URL",
        actionQuickLook: "Quick Look",
        primaryRun: "Run",
        primaryOpen: "Open",
        primarySwitch: "Switch to Tab",
        primaryPaste: "Paste",
        primaryCopy: "Copy",
        primarySend: "Send",
        primarySubmit: "Run",
        formStepFormat: "%d of %d",
        currencyCaption: "Currency · rates from the European Central Bank",
        currencyStale: "Currency · offline rates",
        timeZoneCaptionFormat: "%@ · %@",
        defineFormat: "Define “%@”",
        defineCaption: "Dictionary",
        restartFinder: "Restart Finder",
        restartDock: "Restart Dock",
        mySchedule: "My Schedule",
        myScheduleEmpty: "Nothing on your calendar today or tomorrow",
        calendarNeedsAccess: "Calendar access is off. Allow it in System Settings › Privacy & Security › Calendars.",
        contactsNeedsAccess: "Contacts access is off. Allow it in System Settings › Privacy & Security › Contacts.",
        searchScreenHistory: "Search Screen History",
        screenHistoryUnavailable: "Screen history (screenpipe) is not running on localhost:3030.",
        startTimerFormat: "Start a %@ Timer",
        timerCaption: "Timer",
        systemCaption: "System",
        settingsSection: "Launcher",
        settingsAIProvider: "AI provider",
        settingsOllama: "Ollama (on this Mac)",
        settingsAnthropic: "Anthropic API",
        settingsModel: "Model",
        settingsRefreshModels: "Refresh",
        settingsAPIKey: "Anthropic API key",
        settingsAPIKeySaved: "Saved in your Keychain",
        settingsAPIKeyRemove: "Remove Key",
        settingsAINetworkNote: "Settings asks Ollama on this Mac for its model list. Ollama commands use local models. Anthropic sends the prompt and the text you chose to api.anthropic.com when you run a command.",
        settingsScriptFolders: "Script command folders",
        settingsScriptFoldersNote: "Raycast-compatible script commands (@raycast.title, mode, arguments) in these folders show up in the launcher.",
        settingsAddFolder: "Add Folder…",
        settingsSearchEngine: "Web search",
        settingsRememberQuery: "Reopen with the last search",
        settingsBrowsers: "Browsers",
        settingsBrowsersNote: "Bookmarks and history are read from the browsers’ own files on this Mac. Open tabs need Automation access per browser; Safari also needs Full Disk Access.",
        settingsCurrencyNote: "Currency rates are fetched from frankfurter.app at most twice a day, only after you type a conversion.")
}

extension FeatureStrings {
    static func launcher(_ language: AppLanguage) -> LauncherFeatureStrings {
        // English for every language until Bento is translated.
        _ = language
        return .enUS
    }
}
