// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The text snippets page: the enable toggle, the snippet list and a simple
/// editor sheet. Edits persist to defaults and nudge the service, so a change
/// works on the very next keystroke.
struct TextSnippetsSettings: View {
    @ObservedObject private var library = SnippetLibraryService.shared
    @ObservedObject private var secureInput = SecureInputMonitor.shared
    @AppStorage(DefaultsKey.textSnippetsEnabled) private var enabled = false
    @AppStorage(DefaultsKey.snippetLibraryEnabled) private var libraryEnabled = false
    @AppStorage(DefaultsKey.snippetSoundEnabled) private var soundEnabled = false
    @AppStorage(DefaultsKey.snippetSoundName) private var soundName = Defaults.defaultSnippetSoundName
    @State private var snippets = TextSnippetSupport.decode(
        UserDefaults.standard.data(forKey: DefaultsKey.textSnippets))
    @State private var editing: TextSnippet?
    private let service = TextSnippetService.shared
    private let text = FeatureStrings.snippets(L10n.shared.language)

    var body: some View {
        Form {
            Section {
                SettingsToggle(text.enable, DefaultsKey.textSnippetsEnabled, caption: text.enableCaption,
                               changed: service.syncWithPreferences)
                NeededPermission(.accessibility, when: enabled, in: .row)
                if enabled {
                    SettingsToggle(text.soundToggle, DefaultsKey.snippetSoundEnabled, caption: text.soundCaption,
                                   changed: { service.syncExpansionSound() })
                    if soundEnabled { soundPicker }
                }
            }
            Section(text.libraryTitle) {
                SettingsToggle(text.libraryToggle, DefaultsKey.snippetLibraryEnabled, caption: text.libraryCaption,
                               changed: library.syncWithPreferences)
                if libraryEnabled {
                    ShortcutPreferenceRow(role: .snippetLibrary, onChange: library.syncWithPreferences)
                    if library.shortcutRegistrationFailed { ShortcutUnavailable() }
                }
            }
            // The library beeps under secure input whether or not trigger
            // expansion is on, so either toggle earns the explanation. It
            // answers to both, so it sits under both rather than inside the
            // section for one of them.
            if enabled || libraryEnabled, secureInput.holder != .off {
                Section { SecureInputRow() }
            }
            Section {
                if snippets.isEmpty { Caption(text.emptyList) }
                ForEach(TextSnippetSupport.sortedForDisplay(snippets), content: row)
                Button { editing = TextSnippet() } label: { Label(text.addButton, systemImage: "plus") }
            } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.variablesHint)
                    Text(text.variablesCaption)
                    Text(text.variablesFormatCaption)
                }
                .captionStyle()
            }
        }
        .formStyle(.grouped)
        .observesSecureInput(isActive: enabled || libraryEnabled)
        .sheet(item: $editing) { snippet in
            let isNew = !snippets.contains { $0.id == snippet.id }
            SnippetEditor(text: text, snippet: snippet, isNew: isNew,
                          others: snippets.filter { $0.id != snippet.id },
                          save: { replace(snippet.id, with: $0) },
                          delete: isNew ? nil : { replace(snippet.id, with: nil) })
        }
    }

    private var soundPicker: some View {
        let language = L10n.shared.language
        return Picker(text.soundPickerLabel, selection: $soundName) {
            ForEach(AlertSoundStrings.sortedNames(TextSnippetSupport.alertSoundNames, language: language),
                    id: \.self) { name in
                Text(AlertSoundStrings.displayName(for: name, language: language)).tag(name)
            }
            // A name stored on another Mac, or dropped by a macOS update,
            // needs a row of its own or the picker shows an empty selection.
            // Asked through the same resolver the service arms the sound with,
            // so the row cannot call a name usable that an expansion would
            // substitute away from.
            if TextSnippetSupport.resolvedSoundName(stored: soundName) != soundName {
                Text(text.soundUnavailable).tag(soundName)
            }
        }
        .onChange(of: soundName) { _, _ in
            service.syncExpansionSound()
            service.previewExpansionSound()
        }
    }

    private func row(_ snippet: TextSnippet) -> some View {
        HStack(spacing: 10) {
            Button { editing = snippet } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(snippet.name.isEmpty ? snippet.trigger : snippet.name).fontWeight(.medium)
                        Text(snippet.trigger)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.07)))
                        if !snippet.folder.isEmpty {
                            Label(snippet.folder, systemImage: "folder")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Text(snippet.replacement.replacingOccurrences(of: "\n", with: " ")).captionStyle().lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            Text(snippet.expansion == .immediate ? text.expansionImmediate : text.expansionDelimiter)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Toggle(snippet.name.isEmpty ? snippet.trigger : snippet.name,
                   isOn: Binding(get: { snippet.enabled }, set: { on in
                var switched = snippet
                switched.enabled = on
                replace(snippet.id, with: switched)
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.vertical, 1)
    }

    /// Saves an edited or new snippet, or removes one.
    private func replace(_ id: UUID, with snippet: TextSnippet?) {
        if let index = snippets.firstIndex(where: { $0.id == id }) {
            snippets.replaceSubrange(index...index, with: snippet.map { [$0] } ?? [])
        } else if let snippet {
            snippets.append(snippet)
        }
        UserDefaults.standard.set(TextSnippetSupport.encode(snippets), forKey: DefaultsKey.textSnippets)
        service.syncWithPreferences()
        library.syncWithPreferences()
    }
}

/// Holds the replacement field's text view so the date/time builder can
/// edit through it. Weak, since the view belongs to the editor sheet.
private final class EditorHandle {
    weak var view: NSTextView?
}

private struct SnippetEditor: View {
    let text: SnippetFeatureStrings
    @State var snippet: TextSnippet
    let isNew: Bool
    let others: [TextSnippet]
    let save: (TextSnippet) -> Void
    let delete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var replacementSelection: Range<Int>?
    @State private var showingDateBuilder = false
    @State private var dateBuilderInitial: TextSnippetSupport.DetectedDateToken?
    /// @State so the handle outlives a view rebuild, and a class so the
    /// text view can be stored into it while it is being made without
    /// publishing a change from inside a view update.
    @State private var replacementEditor = EditorHandle()

    private var trigger: String { TextSnippetSupport.sanitizedTrigger(snippet.trigger) }

    private var duplicateTrigger: Bool {
        others.contains { other in
            TextSnippetSupport.isSameTrigger(other.trigger, trigger,
                                             ignoresCase: snippet.ignoresCase || other.ignoresCase)
        }
    }

    private var detectedTokenAtCursor: TextSnippetSupport.DetectedDateToken? {
        TextSnippetSupport.dateToken(in: snippet.replacement, at: TextSnippetSupport.selectionRange(
            in: snippet.replacement, offsets: replacementSelection).lowerBound)
    }

    /// Splices the built token into the replacement text, replacing an
    /// existing token in edit mode or the current selection otherwise.
    /// Edits through the text view rather than the binding so the insert
    /// joins its undo stack and leaves the caret after the token; going
    /// through the binding replaces the whole string, which drops the
    /// caret at the end and discards everything the user could undo.
    private func insertDateToken(_ tokenText: String) {
        let text = snippet.replacement
        let range = TextSnippetSupport.selectionRange(
            in: text, offsets: dateBuilderInitial?.offsets ?? replacementSelection)
        guard let textView = replacementEditor.view else {
            snippet.replacement.replaceSubrange(range, with: tokenText)
            return
        }
        let target = NSRange(range, in: text)
        guard textView.shouldChangeText(in: target, replacementString: tokenText) else { return }
        textView.replaceCharacters(in: target, with: tokenText)
        textView.didChangeText()
        textView.setSelectedRange(
            NSRange(location: target.location + (tokenText as NSString).length, length: 0))
    }

    var body: some View {
        let triggerTooShort = trigger.count < 2
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? text.newTitle : text.editTitle).font(.headline)
            Form {
                TextField(text.nameLabel, text: $snippet.name, prompt: Text(text.namePlaceholder))
                TextField(text.triggerLabel, text: $snippet.trigger, prompt: Text(text.triggerPlaceholder))
                    .font(.body.monospaced())
                ChoicePicker(text.expansionLabel, $snippet.expansion, [
                    (text.expansionDelimiter, .afterDelimiter), (text.expansionImmediate, .immediate),
                ])
                Toggle(text.ignoreCaseLabel, isOn: $snippet.ignoresCase)
                HStack(spacing: 6) {
                    TextField(text.folderLabel, text: $snippet.folder, prompt: Text(text.folderPlaceholder))
                    let folders = TextSnippetSupport.folderSuggestions(others)
                    if !folders.isEmpty {
                        Menu {
                            ForEach(folders, id: \.self) { name in Button(name) { snippet.folder = name } }
                        } label: {
                            Image(systemName: "folder")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
                Toggle(text.showInLibraryLabel, isOn: $snippet.showsInLibrary)
                replacementField
            }
            .formStyle(.columns)
            if triggerTooShort, !snippet.trigger.isEmpty { Text(text.triggerTooShort).captionStyle(.orange) }
            if duplicateTrigger { Text(text.duplicateTrigger).captionStyle(.orange) }
            HStack {
                if let delete {
                    Button(text.deleteButton, role: .destructive) {
                        delete()
                        dismiss()
                    }
                }
                Spacer()
                Button(L10n.shared.s.uninstallerCancel) { dismiss() }
                Button(text.saveButton) {
                    var saved = snippet
                    saved.trigger = trigger
                    saved.name = snippet.name.trimmingCharacters(in: .whitespaces)
                    saved.folder = TextSnippetSupport.sanitizedFolder(snippet.folder)
                    save(saved)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(triggerTooShort || duplicateTrigger || snippet.replacement.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 440)
    }

    private var replacementField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(text.replacementLabel)
                Spacer()
                Button {
                    dateBuilderInitial = detectedTokenAtCursor
                    showingDateBuilder = true
                } label: {
                    Label(detectedTokenAtCursor == nil ? text.dateTimeInsertButton : text.dateTimeEditButton,
                          systemImage: "calendar.badge.plus")
                }
                .popover(isPresented: $showingDateBuilder) {
                    DateVariableBuilder(text: text, cancelLabel: L10n.shared.s.uninstallerCancel, locale: .current,
                                        initial: dateBuilderInitial,
                                        confirm: { tokenText in
                                            insertDateToken(tokenText)
                                            showingDateBuilder = false
                                        },
                                        cancel: { showingDateBuilder = false })
                        .frame(width: 340)
                }
            }
            PlainTextEditor(text: $snippet.replacement, selectedRange: $replacementSelection,
                            onCreate: { replacementEditor.view = $0 })
                .frame(minHeight: 76)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12)))
            Text(text.variablesHint).captionStyle()
            Text(text.editorFormatCaption).captionStyle()
        }
    }
}
