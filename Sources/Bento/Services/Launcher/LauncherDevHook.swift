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
/// at a time, each measured to its frame), `keys:<text>` (real key events in
/// the panel, one every 60 ms, each timed from when it was due, so waiting
/// behind other main-thread work counts; `\n` is Return, `\b` Backspace, `\t` Tab), `down`, `up`, `actions`, `run`,
/// `back`, `category:<source>`, `metrics:<path>`, `reset`.
enum LauncherDevHook {
    static func notificationName(bundleID: String) -> Notification.Name {
        Notification.Name(bundleID + ".launcher")
    }

    private static var observer: NSObjectProtocol?
    private static var mainThreadCPUAtReset = 0.0

    private static func mainThreadCPU() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000
    }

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
        case "keys":
            if !service.isVisible { service.show() }
            pressKeys(argument.replacingOccurrences(of: "\\n", with: "\r")
                .replacingOccurrences(of: "\\b", with: "\u{7f}")
                .replacingOccurrences(of: "\\t", with: "\t"))
        #if BENTO_DEVELOPMENT
        case "panelstate":
            write(MenuBarClickProbe.report(), to: argument)
        case "openpanel":
            if let section = PanelSectionID(rawValue: argument) { appDelegate()?.openPanel(focusing: section) }
        case "closepanel":
            appDelegate()?.closePanelForProbe()
        case "notes":
            ScratchpadStatusController.shared.toggleDropdown()
        case "island":
            switch argument {
            case "timer": _ = NotchTimerService.shared.start(mode: .timer, minutes: 15)
            case "timerstop": NotchTimerService.shared.cancel()
            case "notice": NotchService.shared.show(NotchNotice(event: .accessory, title: "Connected",
                                                                detail: "Studio Headphones", symbol: "headphones"))
            case "open": NotchService.shared.open()
            case "close": NotchService.shared.collapse()
            default: break
            }
        case "clickreset":
            MenuBarClickProbe.reset()
        #endif
        case "down": service.moveSelection(1)
        case "up": service.moveSelection(-1)
        case "actions": service.openActions()
        case "run": service.runSelected()
        case "back": service.stepBack()
        case "category":
            service.setCategory(CommandBarSource(rawValue: argument))
        case "reset":
            LauncherMetrics.shared.reset()
            mainThreadCPUAtReset = mainThreadCPU()
        case "metrics":
            var report = LauncherMetrics.shared.report()
            // What the main thread worked since the last reset. Unlike the
            // latencies, it holds still while the rest of the Mac is busy.
            report["main_thread_cpu_ms"] = ((mainThreadCPU() - mainThreadCPUAtReset) * 10).rounded() / 10
            report["query"] = service.query
            report["field"] = service.fieldTextForDevHook ?? "none"
            report["siteScope"] = service.siteScope?.id ?? "none"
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

    /// Due times are fixed up front, as a hand's are: a busy main thread
    /// delivers late keys and their wait counts.
    private static func pressKeys(_ text: String) {
        let start = LauncherMetrics.now() + 0.01
        for (index, character) in text.enumerated() {
            let due = start + Double(index) * 0.06
            DispatchQueue.main.asyncAfter(deadline: .now() + (due - LauncherMetrics.now())) {
                guard let window = NSApp.keyWindow, CommandBarService.shared.isVisible,
                      let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, characters: String(character), charactersIgnoringModifiers: String(character),
                        isARepeat: false,
                        keyCode: character == "\r" ? 36 : character == "\u{7f}" ? 51
                            : character == "\t" ? 48 : 0) else {
                    NSLog("Bento launcher dev hook: key dropped")
                    return
                }
                NSApp.sendEvent(event)
                LauncherMetrics.afterNextCommit { LauncherMetrics.shared.recordKeystrokeFrame(since: due) }
            }
        }
    }

    private static func write(_ report: [String: Any], to path: String) {
        guard !path.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    static func split(_ command: String) -> (String, String) {
        guard let colon = command.firstIndex(of: ":") else { return (command, "") }
        return (String(command[..<colon]), String(command[command.index(after: colon)...]))
    }
}
