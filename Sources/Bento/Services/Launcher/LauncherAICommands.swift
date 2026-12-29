// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// "Ask AI" and the quick AI commands: fix grammar, summarize, explain,
/// improve, shorten, translate. They work on the text selected when the bar
/// opened, or on the clipboard when nothing was selected. Each one opens a
/// chat page that streams the answer; Return pastes it, ⌘C copies it, and
/// typing asks a follow-up.
enum LauncherAICommands {
    struct QuickCommand: Equatable {
        let id: String
        let title: String
        let symbol: String
        let instruction: String
        let keywords: String
    }

    static func quickCommands(_ text: LauncherFeatureStrings) -> [QuickCommand] {
        [
            QuickCommand(id: "fixGrammar", title: text.aiFixGrammar, symbol: "checkmark.seal",
                         instruction: "Fix the spelling and grammar of the text. Keep its meaning, tone, language and formatting. Reply with the corrected text only.",
                         keywords: "ai spelling grammar proofread correct typo"),
            QuickCommand(id: "summarize", title: text.aiSummarize, symbol: "text.append",
                         instruction: "Summarize the text in a few short bullet points. Reply with the summary only.",
                         keywords: "ai summary tldr bullets"),
            QuickCommand(id: "explain", title: text.aiExplain, symbol: "lightbulb",
                         instruction: "Explain the text simply and briefly, as to a smart friend outside the field.",
                         keywords: "ai explain what does this mean"),
            QuickCommand(id: "improve", title: text.aiImprove, symbol: "wand.and.stars",
                         instruction: "Rewrite the text to read more clearly and naturally, in the same language and tone. Reply with the rewritten text only.",
                         keywords: "ai rewrite improve writing polish"),
            QuickCommand(id: "shorter", title: text.aiShorter, symbol: "arrow.down.right.and.arrow.up.left",
                         instruction: "Make the text shorter without losing anything important. Reply with the shorter text only.",
                         keywords: "ai shorten concise trim"),
            QuickCommand(id: "translate", title: text.aiTranslate, symbol: "character.bubble",
                         instruction: "Translate the text to English. Reply with the translation only.",
                         keywords: "ai translate english language"),
        ]
    }

    static let systemPrompt = "You are the assistant inside Bento, a Mac launcher. Answer directly and concisely. Use Markdown only when it helps."

    /// The prompt a quick command sends: the instruction, then the text.
    static func prompt(for command: QuickCommand, text: String) -> String {
        command.instruction + "\n\nText:\n\"\"\"\n" + text + "\n\"\"\""
    }

    /// Pushes a chat and sends the first message.
    static func openChat(prompt: String, displayAs label: String? = nil, title: String? = nil) {
        let service = CommandBarService.shared
        if !service.isVisible { service.show() }
        let text = FeatureStrings.launcher(L10n.shared.language)
        let session = LauncherChatSession(system: systemPrompt)
        let page = LauncherPage(title: title ?? text.askAITitle, icon: .symbol("sparkles"),
                                placeholder: text.aiChatPlaceholder, content: .chat(session))
        LauncherNavigator.shared.push(page)
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        session.send(prompt, displayAs: label)
    }

    private static func clipboardText() -> String? {
        let board = NSPasteboard.general
        let change = board.changeCount
        guard let types = board.types?.map(\.rawValue),
              !ClipboardHistorySensitiveText.isConcealed(types),
              !ClipboardHistorySensitiveText.isTransient(types),
              let text = board.string(forType: .string), board.changeCount == change,
              !ClipboardHistorySensitiveText.looksSensitive(text) else { return nil }
        return text
    }

    /// Runs one quick command on the selection, or the clipboard.
    static func run(_ command: QuickCommand) {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let selected = CommandBarService.shared.selectedTextForCommands
        let source: String
        let context: String
        if !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            source = selected
            context = text.aiContextSelection
        } else if let copied = clipboardText(),
                  !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            source = copied
            context = text.aiContextClipboard
        } else {
            QuickToolHUD.show(icon: "text.cursor", message: text.aiNoText)
            return
        }
        openChat(prompt: prompt(for: command, text: source),
                 displayAs: command.title + " " + context + ": “" + CommandBarText.preview(source, limit: 80) + "”",
                 title: command.title)
    }
}

/// The `.ai` source: Ask AI and the quick commands, as ordinary rows.
final class LauncherAIProviderRows: LauncherProvider {
    let source = CommandBarSource.ai
    private(set) var searchableEntries: [CommandBarEntry] = []

    init() {
        searchableEntries = Self.build()
    }

    func launcherWillOpen() {
        // Rebuilt for the current language and provider name; no I/O.
        searchableEntries = Self.build()
    }

    static func build() -> [CommandBarEntry] {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let provider = LauncherAIProvider.current == .ollama ? "Ollama" : "Anthropic"
        var rows: [CommandBarEntry] = []
        var ask = CommandBarEntry(
            id: "ai.ask", title: text.askAITitle, subtitle: "AI · " + provider,
            keywords: "chat ai assistant question llm ollama claude gpt",
            icon: .symbol("sparkles"), keepsBarOpen: true,
            run: { _ in LauncherAICommands.openChat(prompt: "") })
        ask.launcher = LauncherRowDetail(primaryActionTitle: text.askAITitle)
        rows.append(ask)
        for command in LauncherAICommands.quickCommands(text) {
            var row = CommandBarEntry(
                id: "ai.\(command.id)", title: command.title, subtitle: "AI · " + provider,
                keywords: command.keywords, icon: .symbol(command.symbol), keepsBarOpen: true,
                run: { _ in LauncherAICommands.run(command) })
            row.launcher = LauncherRowDetail(primaryActionTitle: text.primaryRun)
            rows.append(row)
        }
        return rows
    }
}
