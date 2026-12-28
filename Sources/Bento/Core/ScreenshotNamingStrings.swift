// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

struct ScreenshotNamingStrings {
    let toggle = "Name screenshots by what they show"
    let caption = "A moment after a save, the file gets a name from the words in the picture, with Undo in the notice. It is read on this Mac and nothing is sent anywhere. Recent captures get the same names and can be searched. A picture that shows a password or a code keeps its dated name."
    let includeDate = "Put the date at the end"
    let includeApp = "Include the app’s name"
    let overPattern = "Also rename files that follow my pattern"
    let exampleTitle = "Example"
    let exampleName = "Chem lab grading rubric"
    let excludedTitle = "Never name screenshots of these apps"
    let excludedCaption = "Password managers are always left out, and so are private browser windows when the browser marks them as private."
    let addApp = "Add an app…"
    let removeApp = "Remove"
    let undo = "Undo"
    let nameRestored = "Name put back"
    let useDatedName = "Use Dated Name"
    let renamedFormat = "Screenshot named %@"
    let fileMoved = "The file was moved or renamed"
}

extension FeatureStrings {
    static func screenshotNaming(_ language: AppLanguage) -> ScreenshotNamingStrings { ScreenshotNamingStrings() }
}
