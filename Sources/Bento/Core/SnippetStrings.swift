// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the text snippets feature. Same contract as the other
/// FeatureStrings structs: memberwise init in declaration order, one static
/// per language, all in this file.
struct SnippetFeatureStrings {
    let pageTitle = "Text snippets"
    let hubDescription = "Short triggers expand into full text"
    let enable = "Expand snippets while typing"
    let enableCaption = "Type a trigger anywhere and it becomes its text. Everything stays on this Mac."
    let addButton = "Add snippet"
    let newTitle = "New snippet"
    let editTitle = "Edit snippet"
    let nameLabel = "Name"
    let namePlaceholder = "Personal email"
    let triggerLabel = "Trigger"
    let triggerPlaceholder = ";email"
    let replacementLabel = "Text"
    let replacementPlaceholder = "myemail@example.com"
    let expansionLabel = "Expand"
    let expansionImmediate = "Right away"
    let expansionDelimiter = "After space, Tab or Return"
    let variablesHint = "Variables: {{date}}, {{time}}, {{datetime}}, {{clipboard}}"
    let variablesCaption = "They become the date, the time and the copied text at the moment of expansion."
    let emptyList = "No snippets yet. Add the first one."
    let duplicateTrigger = "Another snippet already uses this trigger."
    let triggerTooShort = "The trigger needs at least 2 characters."
    let deleteButton = "Delete"
    let saveButton = "Save"
    let manageButton = "Manage snippets"
    let ignoreCaseLabel = "Ignore capitalization"
    let libraryTitle = "Quick snippet menu"
    let libraryToggle = "Open snippets from a menu"
    let libraryCaption = "The shortcut opens a searchable menu. Picking a snippet types it right where your cursor is."
    let librarySearchPlaceholder = "Search snippets"
    let libraryNoResults = "No snippet matches the search."
    let libraryEmpty = "Nothing to show yet. Add snippets, or turn on “Show in the quick menu” for the ones you use most."
    let libraryFooterHint = "↩ inserts · esc closes"
    let folderLabel = "Folder"
    let folderPlaceholder = "Work"
    let showInLibraryLabel = "Show in the quick menu"
    let variablesFormatCaption = "A format after a colon picks how they look, like {{date:yyyy-MM-dd}}. A -tz(...) part sets the timezone, like {{date-tz(America/New_York):yyyy-MM-dd}}."
    let editorFormatCaption = "A format after a colon picks how they look, like {{date:yyyy-MM-dd}}, or use the date/time button above. A -tz(...) part sets the timezone, like {{date-tz(America/New_York):yyyy-MM-dd}}."
    let dateTimeInsertButton = "Insert date/time"
    let dateTimeEditButton = "Edit date/time"
    let dateTimeTypeLabel = "Type"
    let dateTimeKindDate = "Date"
    let dateTimeKindTime = "Time"
    let dateTimeKindDateTime = "DateTime"
    let dateTimeStyleLabel = "Style"
    let dateTimeStyleShort = "Short"
    let dateTimeStyleMedium = "Medium"
    let dateTimeStyleLong = "Long"
    let dateTimeStyleFull = "Full"
    let dateTimeStyleISO8601 = "ISO 8601"
    let dateTimeStyleCustom = "Custom"
    let dateTimeStyleLocaleNote = "A named style saves the format your Mac’s region uses right now."
    let dateTimeTimezoneLabel = "Timezone"
    let dateTimeTimezoneDeviceDefault = "Device default"
    let dateTimeTimezoneValid = "Valid timezone"
    let dateTimeTimezoneInvalid = "Unrecognized timezone"
    let dateTimeTimezoneClear = "Clear timezone"
    let dateTimeTimezoneSearchPlaceholder = "Search timezones"
    let dateTimePatternLabel = "Pattern"
    let dateTimePreviewLabel = "Preview"
    let dateTimeConfirmInsert = "Insert"
    let dateTimeConfirmUpdate = "Update"
    let soundToggle = "Play a sound when a typed trigger expands"
    let soundCaption = "A short system sound plays each time a typed trigger expands."
    let soundPickerLabel = "Sound"
    let soundUnavailable = "Sound unavailable"
}

extension FeatureStrings {
    static func snippets(_ language: AppLanguage) -> SnippetFeatureStrings { .enUS }
}


extension SnippetFeatureStrings {
    static let enUS = SnippetFeatureStrings()
}
