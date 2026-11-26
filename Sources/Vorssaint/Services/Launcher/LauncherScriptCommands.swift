// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Runs one script with a time limit, off the main thread.
enum LauncherScriptRunner {
    static func run(_ command: LauncherScriptCommand, arguments: [String], timeout: TimeInterval,
                    completion: @escaping (_ output: String, _ status: Int32) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            let fileManager = FileManager.default
            let launch = fileManager.isExecutableFile(atPath: command.path)
                ? (command.path, [String]())
                : LauncherScriptCommandParser.launch(for: command.path)
            process.executableURL = URL(fileURLWithPath: launch.0)
            process.arguments = launch.1 + arguments
            let directory = command.currentDirectory.map { ($0 as NSString).expandingTildeInPath }
                ?? (command.path as NSString).deletingLastPathComponent
            process.currentDirectoryURL = URL(fileURLWithPath: directory)
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                + (environment["PATH"].map { ":" + $0 } ?? "")
            process.environment = environment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            var output = Data()
            let lock = NSLock()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                lock.lock()
                if output.count < 512 * 1024 { output.append(chunk) }
                lock.unlock()
            }
            do {
                try process.run()
            } catch {
                DispatchQueue.main.async { completion(error.localizedDescription, -1) }
                return
            }
            let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            process.waitUntilExit()
            killer.cancel()
            // A background child can keep the pipe open after the script
            // exits, so take what arrives in a moment instead of waiting for EOF.
            Thread.sleep(forTimeInterval: 0.15)
            pipe.fileHandleForReading.readabilityHandler = nil
            lock.lock()
            let text = String(decoding: output, as: UTF8.self)
            lock.unlock()
            DispatchQueue.main.async { completion(text, process.terminationStatus) }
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
    private var signature = ""
    private var scanning = false

    static func folders() -> [String] {
        (UserDefaults.standard.string(forKey: DefaultsKey.launcherScriptFolders) ?? "")
            .split(whereSeparator: \.isNewline)
            .map { ($0.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath }
            .filter { !$0.isEmpty }
    }

    func launcherWillOpen() {
        let folders = Self.folders()
        // Adding or removing a script changes its folder's modification date.
        let signature = folders.map { folder in
            let modified = (try? FileManager.default.attributesOfItem(atPath: folder)[.modificationDate] as? Date)
                .map { String($0.timeIntervalSinceReferenceDate) } ?? ""
            return folder + "@" + modified
        }.joined(separator: "\n")
        guard !folders.isEmpty else {
            commands = []
            searchableEntries = []
            return
        }
        if signature != self.signature || commands.isEmpty, !scanning {
            self.signature = signature
            scanning = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let found = Self.scan(folders)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.scanning = false
                    self.commands = found
                    self.rebuild()
                    self.refreshInline()
                }
            }
        } else {
            refreshInline()
        }
    }

    static func scan(_ folders: [String]) -> [LauncherScriptCommand] {
        let manager = FileManager.default
        var found: [LauncherScriptCommand] = []
        for folder in folders {
            guard let names = try? manager.contentsOfDirectory(atPath: folder) else { continue }
            for name in names.sorted() where !name.hasPrefix(".") {
                let path = (folder as NSString).appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                guard manager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
                      let attributes = try? manager.attributesOfItem(atPath: path),
                      ((attributes[.size] as? NSNumber)?.intValue ?? 0) < 512 * 1024,
                      let contents = try? String(contentsOfFile: path, encoding: .utf8),
                      let command = LauncherScriptCommandParser.parse(contents, path: path) else { continue }
                found.append(command)
            }
        }
        return found
    }

    private func refreshInline() {
        let now = Date()
        for command in commands where command.mode == .inline && command.arguments.isEmpty
            && !command.needsConfirmation {
            let interval = command.refreshSeconds ?? 60
            if let last = inlineOutput[command.path], now.timeIntervalSince(last.at) < interval { continue }
            inlineOutput[command.path] = (inlineOutput[command.path]?.text ?? "", now)
            LauncherScriptRunner.run(command, arguments: [], timeout: 10) { [weak self] output, _ in
                guard let self else { return }
                self.inlineOutput[command.path] = (LauncherScriptCommandParser.lastLine(output), Date())
                self.rebuild()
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
