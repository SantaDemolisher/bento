// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Foundation

/// Carries out a jump. Apple Events and tmux run off the main thread; a step
/// that cannot be done is skipped for the next.
enum AgentSessionJumper {
    private static let queue = DispatchQueue(label: "com.sachinmitra.bento.agent-jump", qos: .userInitiated)

    static func jump(session: AgentSession?, row: AgentSessionRow?) {
        let steps: [AgentJumpStep]
        if let session {
            steps = AgentJumpPlan.steps(context: session.context, cwd: session.cwd)
        } else if let path = row?.projectPath {
            steps = [.revealInFinder(path: path)]
        } else {
            steps = []
        }
        perform(steps)
    }

    static func perform(_ steps: [AgentJumpStep]) {
        guard !steps.isEmpty else { return }
        NotchService.shared.dismissForJump()
        queue.async { run(steps) }
    }

    private static func run(_ steps: [AgentJumpStep]) {
        var focusedTab = false
        for step in steps {
            switch step {
            case .tmux(let socket, let pane):
                guard let tmux = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux"]
                    .first(where: FileManager.default.isExecutableFile(atPath:)) else { continue }
                for arguments in AgentJumpPlan.tmuxCommands(socket: socket, pane: pane) {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: tmux)
                    process.arguments = arguments
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = FileHandle.nullDevice
                    try? process.run()
                    process.waitUntilExit()
                }
            case .iTermSession(let tty, let id):
                guard running(AgentSessionHost.iTermID) else { continue }
                focusedTab = AppleScriptRunner.run(AgentJumpPlan.iTermScript(tty: tty, id: id)).output == "found"
            case .terminalTab(let tty):
                guard running(AgentSessionHost.terminalID) else { continue }
                focusedTab = AppleScriptRunner.run(AgentJumpPlan.terminalScript(tty: tty)).output == "found"
            case .openFolder(let path, let bundleID):
                DispatchQueue.main.async {
                    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = true
                    NSWorkspace.shared.open([URL(fileURLWithPath: path, isDirectory: true)], withApplicationAt: app,
                                            configuration: configuration)
                }
                focusedTab = true
            case .activate(let bundleID, let appPath):
                // A script that found the tab already brought its app forward.
                guard !focusedTab else { continue }
                DispatchQueue.main.async { activate(bundleID: bundleID, appPath: appPath) }
            case .revealInFinder(let path):
                DispatchQueue.main.async {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path, isDirectory: true)])
                }
            }
        }
    }

    private static func running(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private static func activate(bundleID: String?, appPath: String?) {
        let byID = bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        let byPath = appPath.flatMap { path in
            NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == path }
        }
        if let app = byPath ?? byID {
            app.activate()
            return
        }
        let url = appPath.map { URL(fileURLWithPath: $0) }
            ?? bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        if let url { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) }
    }
}
