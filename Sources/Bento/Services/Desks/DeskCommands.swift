// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Desks in the launcher: open one, save one by name, put windows back.
enum DeskCommands {
    static let saveID = "action.desk.save"
    private static var service: DeskService { .shared }
    private static let text = DeskStrings()

    static func register() {
        LauncherCommands.register(id: "desks") {
            AppFeature.windowLayout.isAvailable
                ? entries(service.saved.desks, remembers: service.isRunning, canUndo: !service.undoable.isEmpty) : []
        }
    }

    static func entries(_ desks: [DeskLayout], remembers: Bool, canUndo: Bool) -> [CommandBarEntry] {
        func row(_ id: String, _ title: String, _ subtitle: String, _ keywords: String, _ symbol: String,
                 _ run: @escaping () -> Void) -> CommandBarEntry {
            CommandBarEntry(id: id, title: title, subtitle: subtitle, keywords: keywords, icon: .symbol(symbol),
                            trouble: Permissions.shared.accessibility ? nil : .needsPermission) { _ in
                // The launcher goes away first.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: run)
            }
        }
        var rows = [row(saveID, text.saveDesk, text.saveDeskHint, "windows arrangement layout workspace new", "plus.rectangle.on.rectangle") {
            SettingsRouter.shared.request(AppFeature.windowLayout.settingsDestination)
            (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
        }]
        rows += desks.map { desk in
            row("action.desk.open.\(desk.id)", text.openDesk(desk.name ?? ""), text.deskSummary(desk),
                "restore windows arrangement layout workspace", "macwindow.on.rectangle") { service.open(desk) }
        }
        if remembers {
            rows.append(row("action.desk.putBack", text.putBack, text.title,
                            "restore windows displays monitors dock remembered arrangement", "arrow.uturn.left.square") { service.putBack() })
        }
        if canUndo {
            rows.append(row("action.desk.undo", text.undo, text.title, "restore windows back desk", "arrow.uturn.backward") { service.undo() })
        }
        return rows
    }

    /// The name in "save desk School", if that is what was typed.
    static func name(in typed: String) -> String? {
        let words = typed.split(whereSeparator: \.isWhitespace)
        guard words.count > 2, words[0].lowercased() == "save", words[1].lowercased() == "desk" else { return nil }
        return DeskService.cleanName(words.dropFirst(2).joined(separator: " "))
    }

    static func saveEntry(for typed: String) -> CommandBarEntry? {
        guard let name = name(in: typed), AppFeature.windowLayout.isAvailable else { return nil }
        let known = service.desk(named: name)
        return CommandBarEntry(id: saveID + ".named", title: text.saveAs(known?.name ?? name, exists: known != nil),
                               subtitle: text.title, icon: .symbol("plus.rectangle.on.rectangle"),
                               trouble: Permissions.shared.accessibility ? nil : .needsPermission, countsUsage: false) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { service.saveDesk(named: known?.name ?? name) }
        }
    }
}
