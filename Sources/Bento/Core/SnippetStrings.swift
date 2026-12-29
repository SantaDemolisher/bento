// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the text snippets feature.
struct SnippetFeatureStrings {
    let pageTitle = "Text snippets"
    let hubDescription = "Short triggers expand into full text"
    let enable = "Expand snippets while typing"
    let enableCaption = "Type a trigger anywhere and it becomes its text. Everything stays on this Mac."
    let addButton = "Add snippet"
    let nameLabel = "Name"
    let namePlaceholder = "Personal email"
    let triggerLabel = "Trigger"
    let expansionImmediate = "Right away"
    let expansionDelimiter = "After space, Tab or Return"
    let variablesHint = "Variables: {{date}}, {{time}}, {{datetime}}, {{clipboard}}"
    let duplicateTrigger = "Another snippet already uses this trigger."
    let triggerTooShort = "The trigger needs at least 2 characters."
    let deleteButton = "Delete"
    let saveButton = "Save"
    let manageButton = "Manage snippets"
    let libraryTitle = "Quick snippet menu"
    let libraryToggle = "Open snippets from a menu"
    let libraryCaption = "The shortcut opens a searchable menu. Picking a snippet types it right where your cursor is."
    let folderLabel = "Folder"
    let variablesFormatCaption = "A format after a colon picks how they look, like {{date:yyyy-MM-dd}}. A -tz(...) part sets the timezone, like {{date-tz(America/New_York):yyyy-MM-dd}}."
    let editorFormatCaption = "A format after a colon picks how they look, like {{date:yyyy-MM-dd}}, or use the date/time button above. A -tz(...) part sets the timezone, like {{date-tz(America/New_York):yyyy-MM-dd}}."
    let dateTimeTimezoneClear = "Clear timezone"
    let dateTimePatternLabel = "Pattern"
    let soundToggle = "Play a sound when a typed trigger expands"
    let soundCaption = "A short system sound plays each time a typed trigger expands."
    let soundPickerLabel = "Sound"
}
