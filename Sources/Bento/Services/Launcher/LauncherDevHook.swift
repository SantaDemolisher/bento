// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Drives the launcher from the command line, in Developer builds only, so
/// it can be opened, typed into and measured on a Mac where the global
/// shortcut cannot fire yet (no Accessibility grant). Release builds never
/// install the observer.
///
///     swift Tools/LauncherDev.swift launcher open
///     swift Tools/LauncherDev.swift launcher "type:safari"
///     swift Tools/LauncherDev.swift launcher "metrics:/tmp/launcher.json"
///
/// Commands arrive as the notification's object string, one per post:
/// `open`, `hide`, `query:<text>` (set at once), `type:<text>` (one keystroke
/// at a time, each measured to its frame), `down`, `up`, `actions`, `run`,
/// `back`, `category:<source>`, `metrics:<path>`, `reset`.
enum LauncherDevHook {
    static func notificationName(bundleID: String) -> Notification.Name {
        Notification.Name(bundleID + ".launcher")
    }

    private static var observer: NSObjectProtocol?

    static func installIfDeveloperBuild() {
        guard AppInfo.isDeveloperBuild, observer == nil,
              let bundleID = Bundle.main.bundleIdentifier else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: notificationName(bundleID: bundleID), object: nil, queue: .main
        ) { note in
            guard let command = note.object as? String else { return }
            NSLog("Bento launcher dev hook: %@", command)
            handle(command)
        }
        NSLog("Bento launcher dev hook listening on %@", notificationName(bundleID: bundleID).rawValue)
    }

    static func handle(_ command: String) {
        let service = CommandBarService.shared
        let (verb, argument) = split(command)
        switch verb {
        case "open":
            if !service.isVisible { service.show() }
        case "hide":
            service.hide()
        case "query":
            if !service.isVisible { service.show() }
            service.query = argument
        case "type":
            if !service.isVisible { service.show() }
            type(Array(argument), prefix: service.query, index: 0)
        case "down": service.moveSelection(1)
        case "up": service.moveSelection(-1)
        case "actions": service.openActions()
        case "run": service.runSelected()
        case "back": service.stepBack()
        case "category":
            service.setCategory(CommandBarSource(rawValue: argument))
        case "reset":
            LauncherMetrics.shared.reset()
        case "metrics":
            var report = LauncherMetrics.shared.report()
            report["rows"] = service.rows.prefix(12).map { "\($0.id) | \($0.title)" }
            guard !argument.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: report,
                                                         options: [.prettyPrinted, .sortedKeys])
            else { return }
            do {
                try data.write(to: URL(fileURLWithPath: argument))
            } catch {
                NSLog("Bento launcher dev hook: metrics write failed: %@", error.localizedDescription)
            }
        default:
            LauncherNavigator.shared.handleDevCommand(verb: verb, argument: argument)
        }
    }

    /// One character per main-loop turn, so each keystroke is ranked, drawn
    /// and committed before the next one arrives, as typing would.
    private static func type(_ characters: [Character], prefix: String, index: Int) {
        guard index < characters.count else { return }
        let service = CommandBarService.shared
        let text = prefix + String(characters[...index])
        let start = LauncherMetrics.now()
        service.query = text
        LauncherMetrics.afterNextCommit {
            LauncherMetrics.shared.recordKeystrokeFrame(since: start)
            // A short gap stands in for the time between two key presses.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                type(characters, prefix: prefix, index: index + 1)
            }
        }
    }

    static func split(_ command: String) -> (String, String) {
        guard let colon = command.firstIndex(of: ":") else { return (command, "") }
        return (String(command[..<colon]), String(command[command.index(after: colon)...]))
    }
}
