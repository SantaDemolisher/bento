// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Bento: cues — a routine's own button in the menu bar: one click runs it.
/// It owns nothing until someone turns a routine's button on.
@MainActor
final class HomeRoutineMenuBar: NSObject {
    static let shared = HomeRoutineMenuBar()

    private var items: [UUID: NSStatusItem] = [:]
    private var routines: [UUID: HomeRoutine] = [:]

    func sync(_ all: [HomeRoutine]) {
        let shown = all.filter { $0.menuBar == true && !$0.steps.isEmpty }
        routines = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, item) in items where routines[id] == nil {
            NSStatusBar.system.removeStatusItem(item)
            items[id] = nil
        }
        for routine in shown {
            guard let button = (items[routine.id] ?? install(routine.id)).button else { continue }
            button.image = NSImage(systemSymbolName: routine.symbolName, accessibilityDescription: routine.title)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
            button.image?.isTemplate = true
            button.toolTip = routine.runTitle
            button.setAccessibilityLabel(routine.runTitle)
        }
    }

    private func install(_ id: UUID) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "BentoRoutine.\(id.uuidString)"
        // Removed from its own menu or Settings, so the routine and the bar agree.
        item.behavior = []
        item.button?.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
        item.button?.imagePosition = .imageOnly
        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        items[id] = item
        return item
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let id = sender.identifier.flatMap({ UUID(uuidString: $0.rawValue) }), let routine = routines[id] else { return }
        guard NSApp.currentEvent?.type == .rightMouseUp else {
            HomeRoutineService.shared.runSaved(routine, announcing: true)
            return
        }
        let menu = NSMenu()
        for (title, action) in [(routine.runTitle, #selector(run(_:))), ("Edit in Settings…", #selector(edit(_:))),
                                ("Remove from Menu Bar", #selector(remove(_:)))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = id
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    private func routine(_ item: NSMenuItem) -> HomeRoutine? {
        (item.representedObject as? UUID).flatMap { routines[$0] }
    }

    @objc private func run(_ item: NSMenuItem) {
        if let routine = routine(item) { HomeRoutineService.shared.runSaved(routine, announcing: true) }
    }

    @objc private func edit(_ item: NSMenuItem) {
        SettingsRouter.shared.request(AppFeature.homeRoutines.settingsDestination)
        appDelegate()?.openSettingsWindow()
    }

    @objc private func remove(_ item: NSMenuItem) {
        if let routine = routine(item) { HomeRoutineService.shared.setMenuBar(false, for: routine.id) }
    }
}
