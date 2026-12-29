// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

struct DeskStrings {
    let title = "Desks"
    let remember = "Remember windows for each display setup"
    let rememberCaption = "When displays come back, or the Mac wakes, windows return to where you had them on those displays. A notice offers Undo. Full-screen, minimized and hidden windows, and windows on other Spaces, stay as they are. Window titles are kept only on this Mac, and turning this off deletes what it remembered."
    let desksCaption = "A desk is an arrangement you name and open yourself, from here, the panel or the launcher."
    let empty = "No desks yet. Arrange your windows and save one."
    let namePlaceholder = "Desk name"
    let save = "Save"
    let update = "Update"
    let updateHelp = "Save the windows as they are now"
    let open = "Open"
    let delete = "Delete"
    let nameTaken = "Another desk has that name."
    let saveDesk = "Save Desk"
    let saveDeskHint = "Type “save desk” and a name, such as School"
    let putBack = "Put Windows Back"
    let undo = "Undo Moving Windows"
    let nothingRemembered = "Nothing is remembered for these displays yet."
    let nothingToSave = "There are no windows to save here."
    let needsAccess = "Moving windows needs Accessibility, in System Settings."

    func windows(_ count: Int) -> String { count == 1 ? "1 window" : "\(count) windows" }
    func openDesk(_ name: String) -> String { "Open Desk: \(name)" }
    func deskSummary(_ desk: DeskLayout) -> String {
        "\(windows(desk.windows.count)) on \(desk.displays.count == 1 ? "1 display" : "\(desk.displays.count) displays")"
    }
    func saveAs(_ name: String, exists: Bool) -> String { exists ? "Update Desk “\(name)”" : "Save Desk “\(name)”" }
    func saved(_ name: String, _ count: Int) -> String { "Saved \(name): \(windows(count))" }

    func restored(_ count: Int, name: String?, refused: [String]) -> String {
        let lead = name.map { "\($0): " } ?? ""
        let apps = refused.reduce(into: [String]()) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
        let trouble = refused.isEmpty ? ""
            : ". \(windows(refused.count)) wouldn’t move" + (apps.isEmpty ? "" : " (\(apps.joined(separator: ", ")))")
        if count == 0 { return lead + (refused.isEmpty ? "Every window is already in place" : String(trouble.dropFirst(2))) }
        return lead + "\(windows(count)) put back" + trouble
    }
}
