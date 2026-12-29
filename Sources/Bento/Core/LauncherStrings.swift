// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The launcher's new words.
struct LauncherFeatureStrings {
    // Sources
    let sourceContacts = "Contacts"
    let sourceAI = "AI"

    // Row captions
    let tabCaptionFormat = "Open tab · %@"
    let bookmarkCaptionFormat = "Bookmark · %@"
    let historyCaptionFormat = "History · %@"
    let allowTabsFormat = "Allow Bento to Search %@ Tabs"

    // Fallbacks
    let fallbackHeadingFormat = "Use “%@” with…"
    let askAIFormat = "Ask AI “%@”"
    let searchWebFormat = "Search %@ for “%@”"
    let searchScreenHistoryFormat = "Search Screen History for “%@”"

    // AI
    let askAITitle = "Ask AI"
    let aiChatPlaceholder = "Ask a follow-up…"
    let aiStopped = "Stopped"
    let aiNoModel = "Ollama has no local model yet. Run `ollama pull llama3.2` in Terminal, or choose another AI model in Bento’s settings."
    let aiOllamaUnreachable = "Ollama isn’t running on this Mac. Install or start it, or choose another AI model in Bento’s settings."
    let aiNeedsKey = "Add your Anthropic API key in Bento’s settings, or choose another AI model there."
    let aiFixGrammar = "Fix Spelling and Grammar"
    let aiSummarize = "Summarize"
    let aiExplain = "Explain This"
    let aiImprove = "Improve Writing"
    let aiShorter = "Make Shorter"
    let aiTranslate = "Translate to English"
    let aiContextSelection = "on the selected text"
    let aiContextClipboard = "on the clipboard"
    let aiNoText = "Select some text or copy it first."
    let aiHiddenClipboard = "The clipboard looks like it holds a password or key. Select the text to use it."
    // Bento: built-in-ai
    let aiNoAnswer = "The model returned nothing. Try again or use another model."
    let aiRetryFormat = "Try Again with %@"
    let aiRetryRemoteFormat = "Try Again with %@ · Sends All of This to Anthropic"
    let aiOpenAppleSettings = "Open Apple Intelligence Settings…"

    // Pages
    let pageLoading = "Loading…"
    let pageEmpty = "Nothing here"
    let actionCopy = "Copy"
    let actionPaste = "Paste"
    let actionOpen = "Open"
    let primaryRun = "Run"
    let primaryOpen = "Open"
    let primaryCopy = "Copy"
    let formStepFormat = "%d of %d"

    // Answers
    let currencyCaption = "Currency · rates from the European Central Bank"
    let currencyRetry = "Rates unavailable. Press Return to retry."
    let timeZoneCaptionFormat = "%@ · %@"

    // Built-ins
    let restartFinder = "Restart Finder"
    let restartDock = "Restart Dock"
    let mySchedule = "My Schedule"
    let calendarNeedsAccess = "Calendar access is off. Allow it in System Settings › Privacy & Security › Calendars."
    let startTimerFormat = "Start a %@ Timer"
    let timerCaption = "Timer"
    let systemCaption = "System"

    // Settings
    let settingsAIProvider = "AI model"
    let settingsAIAutomaticNote = "Uses Apple Intelligence, or Ollama where that isn’t available. Your text stays on this Mac."
    let settingsAILocalNote = "Your text stays on this Mac."
    let settingsAIRemoteNote = "Claude is online: the text you use it on, and the rest of that chat, go to Anthropic."
    let settingsAISplitFormat = "Ask AI uses %@, as you chose. Fix, Shorten, Summarize and Rewrite use %@."
    let settingsAIRewriteFormat = "The selection toolbar’s Rewrite uses %@, as before."
    let settingsAIUseForAllFormat = "Use %@ for All"
    let settingsModel = "Model"
    let settingsOllamaModel = "Ollama model"
    let settingsRefreshModels = "Refresh"
    let settingsAPIKey = "Anthropic API key"
    let settingsAPIKeySaved = "Saved in your Keychain"
    let settingsAPIKeyRemove = "Remove Key"
    let settingsScriptFoldersNote = "Raycast-compatible script commands (@raycast.title, mode, arguments) in these folders show up in the launcher."
    let settingsAddFolder = "Add Folder…"
    let settingsBrowsersNote = "Bookmarks and history are read from the browsers’ own files on this Mac. Open tabs need Automation access per browser; Safari also needs Full Disk Access."
    let settingsCurrencyNote = "Currency rates are fetched from frankfurter.app at most twice a day, only after you type a conversion."
}
