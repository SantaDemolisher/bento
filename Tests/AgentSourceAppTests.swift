// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Which app a session runs in: from its hooks' context, or from the first
/// lines of its log, in the shapes Claude Code and Codex write them.
enum AgentSourceAppTests {
    static func context(_ env: [String: String], apps: [String] = []) -> AgentHookContext {
        var context = AgentHookContext()
        context.env = env.merging(["CLAUDE_PID": "9"]) { current, _ in current }
        var processes = [AgentHookProcess(pid: 10, ppid: 9, path: "/bin/zsh", tty: nil),
                         AgentHookProcess(pid: 9, ppid: 8, path: "/Users/dev/.local/bin/claude", tty: nil)]
        for (index, app) in apps.enumerated() {
            processes.append(AgentHookProcess(pid: Int32(8 - index), ppid: Int32(7 - index), path: app, tty: nil))
        }
        context.processes = processes
        return context
    }

    static func run(_ suite: TestSuite) {
        hooks(suite)
        logs(suite)
        rows(suite)
    }

    static func hooks(_ suite: TestSuite) {
        suite.expect(AgentSourceApp(context: context(["CLAUDE_CODE_ENTRYPOINT": "t3-code",
                                                      "T3CODE_THREAD_ID": "4b8c0f8e-1111-4222-8333-444455556666"])) == .t3Code,
                     "a T3 Code thread is T3 Code")
        suite.expect(AgentSourceApp(context: context(["T3CODE_THREAD_ID": "thread:delegated-task:command%3Amcp"])) == .t3Code,
                     "a T3 Code delegate with no entrypoint is still T3 Code")
        suite.expect(AgentSourceApp(context: context(["CLAUDE_CODE_ENTRYPOINT": "claude-desktop"])) == .claude,
                     "Claude Code inside the Claude app is the Claude app")
        suite.expect(AgentSourceApp(context: context(["CLAUDE_CODE_ENTRYPOINT": "cli",
                                                      "__CFBundleIdentifier": "com.google.antigravity",
                                                      "TERM_PROGRAM": "vscode"])) == .antigravity,
                     "the CLI in Antigravity's terminal is Antigravity, by its bundle identifier")
        suite.expect(AgentSourceApp(context: context(["CLAUDE_CODE_ENTRYPOINT": "claude-vscode", "TERM_PROGRAM": "vscode"],
                                                     apps: ["/Applications/Antigravity.app/Contents/MacOS/Electron"])) == .antigravity,
                     "the editor extension in Antigravity is Antigravity, by the app above it")
        suite.expect(AgentSourceApp(context: context(["CLAUDE_CODE_ENTRYPOINT": "cli",
                                                      "__CFBundleIdentifier": "com.googlecode.iterm2"],
                                                     apps: ["/Applications/iTerm.app/Contents/MacOS/iTerm2"])) == nil,
                     "a terminal names no app, so the agent keeps its own mark")
        suite.expect(AgentSourceApp(context: context(["CLAUDE_CODE_ENTRYPOINT": "claude-vscode",
                                                      "__CFBundleIdentifier": "com.microsoft.VSCode"])) == nil,
                     "VS Code is not mistaken for Antigravity")
        suite.expect(AgentSourceApp(appPath: "/Applications/T3 Code.app") == .t3Code
                        && AgentSourceApp(appPath: "/Users/dev/Applications/T3 Code (Nightly).app") == .t3Code
                        && AgentSourceApp(appPath: "/Applications/Codex.app") == .codex
                        && AgentSourceApp(appPath: "/Applications/Claude.app") == .claude
                        && AgentSourceApp(appPath: "/Applications/Cursor.app") == nil,
                     "app bundles are known by name")
    }

    static func logs(_ suite: TestSuite) {
        func codex(_ originator: String, source: String = #""vscode""#) -> Data {
            Data(("""
            {"timestamp":"2026-12-02T19:18:51.000Z","type":"session_meta","payload":{"id":"01a23944","cwd":"/Users/dev/Code/site",\
            "originator":"\(originator)","cli_version":"0.171.0","source":\(source)}}
            {"timestamp":"2026-12-02T19:18:52.000Z","type":"event_msg","payload":{"type":"task_started"}}

            """).utf8)
        }
        suite.expect(AgentSourceApp(logHead: codex("codex_work_desktop"), provider: .codex) == .codex,
                     "the Codex app's own threads are the Codex app")
        suite.expect(AgentSourceApp(logHead: codex("Codex Desktop"), provider: .codex) == .codex,
                     "the Codex app's older originator is the Codex app")
        suite.expect(AgentSourceApp(logHead: codex("T3 Code"), provider: .codex) == .t3Code,
                     "Codex threads T3 Code starts are T3 Code")
        suite.expect(AgentSourceApp(logHead: codex("codex_cli_rs", source: #""cli""#), provider: .codex) == nil,
                     "the Codex CLI names no app")
        suite.expect(AgentSourceApp(logHead: Data("not json\n".utf8), provider: .codex) == nil,
                     "a log that does not start with its metadata names no app")
        let cut = codex("T3 Code").prefix(150)
        suite.expect(AgentSourceApp(logHead: Data(cut), provider: .codex) == .t3Code,
                     "a first line longer than the head read still names its app")
        suite.expect(AgentSourceApp(logHead: Data(#"{"type":"event_msg","originator":"T3 Code""#.utf8), provider: .codex) == nil,
                     "a cut line that is not the session's metadata names no app")

        func claude(_ entrypoint: String) -> Data {
            Data(("""
            {"type":"file-history-snapshot","messageId":"m1","snapshot":{}}
            {"parentUuid":null,"isSidechain":false,"userType":"external","cwd":"/Users/dev/Code/Bento","sessionId":"s1",\
            "version":"2.9.0","entrypoint":"\(entrypoint)","type":"user","message":{"role":"user","content":"hi"}}

            """).utf8)
        }
        suite.expect(AgentSourceApp(logHead: claude("claude-desktop"), provider: .claude) == .claude,
                     "a Claude app transcript is the Claude app")
        suite.expect(AgentSourceApp(logHead: claude("t3-code"), provider: .claude) == .t3Code,
                     "a T3 Code transcript is T3 Code")
        suite.expect(AgentSourceApp(logHead: claude("cli"), provider: .claude) == nil,
                     "a CLI transcript names no app")
        suite.expect(AgentSourceApp(logHead: claude("t3-code"), provider: .cursor) == nil,
                     "only Claude Code and Codex logs are read for an app")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bento-source-app-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("rollout.jsonl")
        try? codex("T3 Code").write(to: file)
        suite.expect(AgentSourceApp.read(logPath: file.path, provider: .codex) == .t3Code, "a log on disk is read for its app")
        suite.expect(AgentSourceApp.read(logPath: folder.appendingPathComponent("gone.jsonl").path, provider: .codex) == nil,
                     "a missing log names no app")
    }

    static func rows(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_000)
        let codexLog = "/Users/dev/.codex/sessions/2026/12/02/rollout-1.jsonl"
        let codex = AgentLiveSession(id: codexLog, provider: .codex, started: Date(timeIntervalSince1970: 900),
                                     lastActivity: now, model: "gpt-5.5", project: "site", tokens: AgentTokens(), cost: 0)
        let claudeLog = "/Users/dev/.claude/projects/-Users-dev-Code-cli/abc.jsonl"
        let claude = AgentLiveSession(id: claudeLog, provider: .claude, started: Date(timeIntervalSince1970: 950),
                                      lastActivity: now, model: "claude-opus-5-5", project: "cli", tokens: AgentTokens(), cost: 0)
        var session = AgentSession(id: "s1", at: Date(timeIntervalSince1970: 800))
        session.phase = .working
        session.turnStarted = Date(timeIntervalSince1970: 800)
        session.cwd = "/Users/dev/Code/Bento"
        session.context = context(["CLAUDE_CODE_ENTRYPOINT": "t3-code", "T3CODE_THREAD_ID": "4b8c0f8e"])
        let rows = AgentSessionList.rows(sessions: [session], live: [codex, claude], now: now,
                                         apps: [codexLog: .t3Code])
        let apps = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.app) })
        suite.expect(apps["s1"] == .t3Code, "a hook session takes its app from its context")
        suite.expect(apps["log:" + codexLog] == .t3Code, "a log-only turn takes the app its log names")
        suite.expect(apps["log:" + claudeLog] == AgentSourceApp?.none, "a log that names no app leaves the row without one")

        let marks = AgentMarkSource.distinct(rows.map(\.markSource) + rows.map(\.markSource))
        suite.expect(marks == [AgentMarkSource(provider: .claude, app: .t3Code), AgentMarkSource(provider: .claude),
                               AgentMarkSource(provider: .codex, app: .t3Code)],
                     "the strip draws one mark per agent and app, in a steady order: \(marks.map(\.id))")

        suite.expect(AgentMarkSource(provider: .claude, app: .claude).displayName == "Claude"
                        && AgentMarkSource(provider: .codex, app: .codex).displayName == "Codex"
                        && AgentMarkSource(provider: .claude, app: .t3Code).displayName == "T3 Code · Claude"
                        && AgentMarkSource(provider: .codex, app: .t3Code).displayName == "T3 Code · Codex"
                        && AgentMarkSource(provider: .claude, app: .antigravity).displayName == "Antigravity · Claude"
                        && AgentMarkSource(provider: .claude).displayName == "Claude",
                     "a source is named by its app, and its agent unless the app is the agent's own")
    }
}
