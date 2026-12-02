// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// How Bento gets back to a session, worked out from where its hook ran.
enum AgentJumpTests {
    static func context(_ env: [String: String], apps: [String] = [], tty: String? = "ttys004",
                        git: String? = "/Users/dev/Code/Bento") -> AgentHookContext {
        var context = AgentHookContext()
        context.env = env
        var processes = [AgentHookProcess(pid: 10, ppid: 9, path: "/bin/zsh", tty: tty),
                         AgentHookProcess(pid: 9, ppid: 8, path: "/Users/dev/.local/bin/claude", tty: tty)]
        for (index, app) in apps.enumerated() {
            processes.append(AgentHookProcess(pid: Int32(8 - index), ppid: Int32(7 - index), path: app, tty: nil))
        }
        context.processes = processes
        context.git = git.map { AgentHookGit(root: $0, branch: "main", commit: nil, linked: false) }
        return context
    }

    static func run(_ suite: TestSuite) {
        let iterm = AgentJumpPlan.steps(context: context(["__CFBundleIdentifier": "com.googlecode.iterm2",
                                                          "ITERM_SESSION_ID": "w0t2p1:ABC-123"],
                                                         apps: ["/Applications/iTerm.app/Contents/MacOS/iTerm2"]), cwd: nil)
        suite.expect(iterm == [.iTermSession(tty: "/dev/ttys004", id: "ABC-123"),
                               .activate(bundleID: "com.googlecode.iterm2", appPath: "/Applications/iTerm.app")],
                     "iTerm2 sessions are found by tty or session id: \(iterm)")

        let terminal = AgentJumpPlan.steps(context: context(["TERM_PROGRAM": "Apple_Terminal"],
                                                            apps: ["/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"]),
                                           cwd: nil)
        suite.expect(terminal.first == .terminalTab(tty: "/dev/ttys004"), "Terminal tabs are found by tty")

        let tmux = AgentJumpPlan.steps(context: context(["TERM_PROGRAM": "tmux", "TMUX": "/private/tmp/tmux-501/default,1234,0",
                                                         "TMUX_PANE": "%7", "__CFBundleIdentifier": "com.googlecode.iterm2"],
                                                        tty: "ttys009"), cwd: nil)
        suite.expect(tmux.first == .tmux(socket: "/private/tmp/tmux-501/default", pane: "%7"),
                     "a tmux pane is selected first, through its server's socket")
        suite.expect(tmux.contains(.activate(bundleID: "com.googlecode.iterm2", appPath: nil)),
                     "then the terminal holding tmux comes forward")
        suite.expect(AgentJumpPlan.tmuxCommands(socket: "/s", pane: "%7").first == ["-S", "/s", "switch-client", "-t", "%7"],
                     "tmux switches the attached client to the pane")

        let vscode = AgentJumpPlan.steps(context: context(["TERM_PROGRAM": "vscode", "__CFBundleIdentifier": "com.microsoft.VSCode"],
                                                          apps: ["/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper"]),
                                         cwd: "/Users/dev/Code/Bento/Sources")
        suite.expect(vscode.first == .openFolder(path: "/Users/dev/Code/Bento", bundleID: "com.microsoft.VSCode"),
                     "VS Code opens the checkout's folder, which brings its window forward")
        suite.expect(vscode.last == .activate(bundleID: "com.microsoft.VSCode", appPath: "/Applications/Visual Studio Code.app"),
                     "a helper nested in an editor names the editor")

        let cursor = AgentJumpPlan.steps(context: context(["TERM_PROGRAM": "vscode"],
                                                          apps: ["/Applications/Cursor.app/Contents/MacOS/Cursor"]), cwd: nil)
        suite.expect(cursor.first == .openFolder(path: "/Users/dev/Code/Bento", bundleID: AgentSessionHost.cursorID),
                     "Cursor's terminal, which also says vscode, is told apart by its app")

        let t3 = AgentJumpPlan.steps(context: context(["__CFBundleIdentifier": "com.t3tools.t3code",
                                                       "T3CODE_THREAD_ID": "5fd7a92f-7269-47d7-a0cb-8ebf55f913f1"],
                                                      apps: ["/Users/dev/Applications/T3 Code (Nightly).app/Contents/MacOS/T3 Code (Nightly)"],
                                                      tty: nil), cwd: nil)
        suite.expect(t3 == [.activate(bundleID: "com.t3tools.t3code", appPath: "/Users/dev/Applications/T3 Code (Nightly).app")],
                     "a T3 Code session brings T3 Code forward: \(t3)")

        let claude = AgentJumpPlan.steps(context: context(["__CFBundleIdentifier": "com.anthropic.claudefordesktop"],
                                                          apps: ["/Applications/Claude.app/Contents/MacOS/Claude"], tty: nil), cwd: nil)
        suite.expect(claude == [.activate(bundleID: "com.anthropic.claudefordesktop", appPath: "/Applications/Claude.app")],
                     "a session in the Claude app brings Claude forward")

        let unknown = AgentJumpPlan.steps(context: context([:], tty: nil), cwd: "/Users/dev/Code/Bento")
        suite.expect(unknown == [.revealInFinder(path: "/Users/dev/Code/Bento")],
                     "with no known app, the session's folder shows in Finder")

        let script = AgentJumpPlan.iTermScript(tty: "/dev/ttys004", id: "A\"B")
        suite.expect(script.contains("tty of s is \"/dev/ttys004\"") && script.contains("unique id of s is \"A\\\"B\""),
                     "values in scripts are quoted safely")
    }
}
