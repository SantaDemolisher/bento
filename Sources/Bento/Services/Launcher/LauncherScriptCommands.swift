// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Runs one script with a time limit, off the main thread.
enum LauncherScriptRunner {
    static func run(_ command: LauncherScriptCommand, arguments: [String], timeout: TimeInterval,
                    completion: @escaping (_ output: String, _ status: Int32) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard LauncherScriptCommandsProvider.isCurrent(command) else {
                DispatchQueue.main.async {
                    completion(FeatureStrings.launcher(L10n.shared.language).scriptChanged, -1)
                }
                return
            }
            let fileManager = FileManager.default
            let launch = fileManager.isExecutableFile(atPath: command.path)
                ? (command.path, [String]())
                : LauncherScriptCommandParser.launch(for: command.path)
            let directory = command.currentDirectory.map { ($0 as NSString).expandingTildeInPath }
                ?? (command.path as NSString).deletingLastPathComponent
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                + (environment["PATH"].map { ":" + $0 } ?? "")
            let result = BoundedProcessRunner.run(launch.0, launch.1 + arguments, timeout: timeout,
                                                  maxOutputBytes: 512 * 1024, environment: environment,
                                                  currentDirectory: URL(fileURLWithPath: directory))
            let text = result.launchError ?? String(decoding: result.output, as: UTF8.self)
            DispatchQueue.main.async { completion(text, result.status) }
        }
    }
}

/// The script commands in the person's folders, as launcher rows. Inline
/// commands show their latest output and refresh on their own schedule,
/// only while the bar is open.
final class LauncherScriptCommandsProvider: LauncherProvider {
    let source = CommandBarSource.scriptCommands
    private(set) var searchableEntries: [CommandBarEntry] = []
    private var commands: [LauncherScriptCommand] = []
    private var inlineOutput: [String: (text: String, at: Date)] = [:]
    private var inlineRefreshTimer: Timer?
    private var isOpen = false
    private var scanning = false
    private var generation = 0

    static func folders() -> [String] {
        (UserDefaults.standard.string(forKey: DefaultsKey.launcherScriptFolders) ?? "")
            .split(whereSeparator: \.isNewline)
            .map { ($0.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath }
            .filter { !$0.isEmpty }
    }

    func launcherWillOpen() {
        let folders = Self.folders()
        generation &+= 1
        let current = generation
        commands = []
        searchableEntries = []
        isOpen = !folders.isEmpty
        guard isOpen else { launcherDidClose(); return }
        // Rescan on every open, off the main thread: a script edited in place
        // (a new needsConfirmation, a changed mode) must never run on stale
        // metadata, and a slow volume must never stall the bar. The previous
        // metadata is not actionable until the new scan lands.
        startInlineRefreshTimer()
        scanning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Self.scan(folders)
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.scanning = false
                self.commands = found
                let inlinePaths = Set(found.filter { $0.mode == .inline }.map(\.path))
                self.inlineOutput = self.inlineOutput.filter { inlinePaths.contains($0.key) }
                self.rebuild()
                if self.isOpen { self.refreshInline() }
            }
        }
    }

    func launcherDidClose() {
        generation &+= 1
        isOpen = false
        inlineRefreshTimer?.invalidate()
        inlineRefreshTimer = nil
    }

    /// Inline commands keep their own refresh interval while the bar stays open.
    private func startInlineRefreshTimer() {
        guard inlineRefreshTimer == nil else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, !self.scanning else { return }
            self.refreshInline()
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        inlineRefreshTimer = timer
    }

    static func scan(_ folders: [String]) -> [LauncherScriptCommand] {
        let manager = FileManager.default
        var seen = Set<String>()
        var found: [LauncherScriptCommand] = []
        for folder in folders {
            guard let names = try? manager.contentsOfDirectory(atPath: folder) else { continue }
            for name in names.sorted() where !name.hasPrefix(".") {
                let path = (folder as NSString).appendingPathComponent(name)
                guard seen.insert(path).inserted, let command = read(at: path) else { continue }
                found.append(command)
            }
        }
        return found
    }

    private static func read(at path: String) -> LauncherScriptCommand? {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
              let attributes = try? manager.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber, size.intValue < 512 * 1024,
              let contents = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return LauncherScriptCommandParser.parse(contents, path: path)
    }

    // A row, form or confirmation can outlive a folder or metadata edit.
    static func isCurrent(_ command: LauncherScriptCommand) -> Bool {
        let folder = URL(fileURLWithPath: command.path).deletingLastPathComponent().standardizedFileURL
        return folders().contains { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL == folder }
            && read(at: command.path) == command
    }

    private func refreshInline() {
        guard isOpen else { return }
        let now = Date()
        let current = generation
        for command in commands where command.mode == .inline && command.arguments.isEmpty
            && !command.needsConfirmation {
            let interval = command.refreshSeconds ?? 60
            if let last = inlineOutput[command.path], now.timeIntervalSince(last.at) < interval { continue }
            inlineOutput[command.path] = (inlineOutput[command.path]?.text ?? "", now)
            // Read the script again right before it runs on its own: an edit
            // made while the bar is open (needsConfirmation, a changed mode)
            // must win over what the last scan saw.
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let fresh = Self.read(at: command.path),
                      fresh.mode == .inline, fresh.arguments.isEmpty, !fresh.needsConfirmation else { return }
                DispatchQueue.main.async {
                    guard let self, self.isOpen, self.generation == current else { return }
                    LauncherScriptRunner.run(fresh, arguments: [], timeout: 10) { [weak self] output, _ in
                        guard let self, self.generation == current else { return }
                        self.inlineOutput[command.path] = (LauncherScriptCommandParser.lastLine(output), Date())
                        self.rebuild()
                    }
                }
            }
        }
    }

    private func rebuild() {
        let text = FeatureStrings.launcher(L10n.shared.language)
        searchableEntries = commands.map { command in
            let inline = command.mode == .inline ? inlineOutput[command.path]?.text : nil
            // An emoji icon leads the title, the way Raycast shows it.
            let emoji = command.icon.flatMap { $0.count <= 2 && !$0.contains(".") && !$0.contains("/") ? $0 : nil }
            var row = CommandBarEntry(
                id: "rscript.\(command.path)",
                title: emoji.map { $0 + "  " + command.title } ?? command.title,
                subtitle: inline.flatMap { $0.isEmpty ? nil : $0 }
                    ?? command.packageName ?? command.description ?? text.scriptCaption,
                keywords: [command.packageName ?? "", command.description ?? "", "script"].joined(separator: " "),
                icon: Self.icon(command),
                confirmationPrompt: command.needsConfirmation ? command.title + "?" : nil,
                matchTitle: command.title,
                keepsBarOpen: command.mode == .fullOutput || !command.arguments.isEmpty,
                revealPath: command.path,
                run: { _ in LauncherScriptCommandsProvider.start(command) })
            row.launcher = LauncherRowDetail(filePath: command.path, primaryActionTitle: text.primaryRun,
                                             accessory: command.mode == .inline ? nil : command.packageName)
            return row
        }
        LauncherRegistry.shared.providerDidChange()
    }

    private static func icon(_ command: LauncherScriptCommand) -> CommandBarEntry.Icon {
        guard let icon = command.icon, !icon.isEmpty else { return .symbol("terminal") }
        if icon.hasPrefix("/") || icon.hasPrefix("~") || icon.contains(".png") || icon.contains(".icns") {
            let path = icon.hasPrefix("/") || icon.hasPrefix("~")
                ? (icon as NSString).expandingTildeInPath
                : ((command.path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(icon)
            return .filePath(path)
        }
        // An emoji icon: show it as the row's glyph through the symbol slot
        // is not possible, so a terminal glyph stands in and the emoji leads
        // the title instead.
        return .symbol("terminal")
    }

    /// Runs a command: asks for its arguments first when it has any.
    static func start(_ command: LauncherScriptCommand) {
        guard !command.arguments.isEmpty else { return execute(command, arguments: []) }
        let form = LauncherFormModel(fields: command.arguments.map {
            .init(placeholder: $0.placeholder, isOptional: $0.isOptional, isSecure: $0.isSecure)
        }) { values in
            DispatchQueue.main.async { execute(command, arguments: values) }
        }
        LauncherNavigator.shared.push(LauncherPage(title: command.title, icon: .symbol("terminal"),
                                                   placeholder: command.arguments[0].placeholder,
                                                   content: .form(form)))
    }

    static func execute(_ command: LauncherScriptCommand, arguments: [String]) {
        let text = FeatureStrings.launcher(L10n.shared.language)
        switch command.mode {
        case .fullOutput:
            let model = LauncherDetailModel(body: "", isLoading: true, monospaced: true,
                                            icon: .symbol("terminal"))
            LauncherNavigator.shared.push(.detail(command.title, icon: .symbol("terminal"), model: model))
            LauncherScriptRunner.run(command, arguments: arguments, timeout: 60) { output, status in
                let clean = LauncherScriptCommandParser.strippingANSI(output)
                model.body = clean.isEmpty ? "(no output, exit \(status))" : clean
                model.isLoading = false
                model.actions = [
                    .init(id: "copy", title: text.actionCopy, symbolName: "doc.on.doc") {
                        LauncherActions.copyText(clean)
                    },
                    .init(id: "rerun", title: "Run Again", symbolName: "arrow.clockwise") {
                        LauncherNavigator.shared.pop()
                        execute(command, arguments: arguments)
                    },
                ]
            }
        case .silent, .compact, .inline:
            if CommandBarService.shared.isVisible { CommandBarService.shared.hide() }
            LauncherScriptRunner.run(command, arguments: arguments, timeout: 60) { output, status in
                let line = LauncherScriptCommandParser.lastLine(output)
                if command.mode == .silent && line.isEmpty && status == 0 { return }
                QuickToolHUD.show(icon: status == 0 ? "checkmark.circle" : "exclamationmark.triangle",
                                  message: line.isEmpty ? command.title : line)
            }
        }
    }
}
