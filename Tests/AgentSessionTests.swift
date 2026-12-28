// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Claude Code hook events, the session state they drive, and how sessions
/// merge with the log reader's live turns. Payloads are fixtures in the shape
/// Claude Code's hooks documentation gives.
enum AgentSessionTests {
    static let fixtures = "Tests/Fixtures/AgentHooks/"
    static let mainID = "7f1c2d3e-aaaa-4bbb-8ccc-000000000001"
    static let transcript = "/Users/dev/.claude/projects/-Users-dev-Code-Bento/7f1c2d3e-aaaa-4bbb-8ccc-000000000001.jsonl"

    static func data(_ name: String) -> Data {
        (try? Data(contentsOf: URL(fileURLWithPath: fixtures + name + ".json"))) ?? Data()
    }

    static func payload(_ name: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data(name)) as? [String: Any]) ?? [:]
    }

    static func event(_ name: String, at seconds: TimeInterval, pid: Int32? = 4242) -> AgentHookEvent? {
        var context = AgentHookContext()
        if let pid { context.env["CLAUDE_PID"] = String(pid) }
        return AgentHookEvent.event(payload(name), time: Date(timeIntervalSince1970: seconds), context: context)
    }

    static func run(_ suite: TestSuite) {
        parsing(suite)
        redaction(suite)
        transitions(suite)
        waits(suite)
        pruning(suite)
        merging(suite)
        delegates(suite)
        transcriptTail(suite)
        layout(suite)
        AgentHookInstallerTests.run(suite)
        AgentQuestionTests.run(suite)
        AgentJumpTests.run(suite)
    }

    static func layout(_ suite: TestSuite) {
        func row(_ id: String, _ group: AgentSessionRow.Group) -> AgentSessionRow {
            AgentSessionRow(id: id, provider: .claude, project: id, phase: .working, group: group,
                            line: "", symbol: "", since: Date(timeIntervalSince1970: 0))
        }
        let rows = (0..<8).map { row("w\($0)", .working) } + [row("n", .needsYou)]
        let sections = AgentSessionLayout.sections(rows)
        suite.expect(sections.map(\.group) == [.needsYou, .working] && sections[1].rows.count == 5
                        && sections[1].hidden == 3, "a long group shows its limit and counts the rest")
        let expected = AgentSessionLayout.chrome + (13 + 3 + 40) + (13 + 3 + 5 * 34 + 4 * 2 + 16) + 8
        suite.expect(abs(AgentSessionLayout.height(rows) - expected) < 0.01, "the card's height matches its drawing")
        let groups = AgentSessionRow.Group.allCases
        suite.expect(groups.map(AgentSessionLayout.rowHeight) == groups.map(AgentSessionLayout.rowHeight).sorted(by: >)
                        && groups.map(AgentSessionLayout.limit) == groups.map(AgentSessionLayout.limit).sorted(by: >)
                        && groups == [.needsYou, .working, .finished],
                     "the more a group matters, the more room it gets")
        let tiles = NotchAgentSupport.tiles(cards: [.limits, .live, .spend], providers: [.claude], sessions: rows)
        let live = tiles.first { $0.card == .live }
        suite.expect(live?.fullWidth == true && live?.sessionsHeight == AgentSessionLayout.height(rows),
                     "while sessions run the Now card spans the island")
        suite.expect(NotchAgentSupport.rows(tiles, width: 600).map(\.count) == [1, 1, 1],
                     "the sessions card takes a row of its own")
        let idle = NotchAgentSupport.tiles(cards: [.live], providers: [.claude], sessions: [])
        suite.expect(idle.first?.sessionsHeight == nil && idle.first?.fullWidth == false, "with no sessions the Now card stays small")
    }

    // MARK: Parsing

    static func parsing(_ suite: TestSuite) {
        let names = ["session-start", "user-prompt-submit", "pre-tool-edit", "pre-tool-bash", "permission-request",
                     "notification-permission", "notification-idle", "post-tool", "post-tool-failure-interrupt",
                     "ask-user-question", "subagent-pre-tool", "subagent-start", "subagent-stop", "pre-compact", "stop",
                     "stop-failure", "session-end"]
        for name in names {
            suite.expect(event(name, at: 1) != nil, "the \(name) fixture parses into an event")
        }
        suite.expect(event("session-start", at: 1)?.kind == .sessionStart, "SessionStart is read")
        suite.expect(event("permission-request", at: 1)?.kind == .permissionRequest, "PermissionRequest is read")
        suite.expect(event("stop-failure", at: 1)?.kind == .stopFailure, "StopFailure is read")
        suite.expect(AgentHookKind("TeammateIdle") == .other("TeammateIdle"), "an unknown event is kept as other")
        suite.expect(AgentHookEvent.event(["hook_event_name": "Stop"], time: Date()) == nil,
                     "a payload without a session is refused")
        suite.expect(AgentHookEvent.parse(Data("not json".utf8)) == nil, "a line that is not JSON is refused")

        let prompt = event("user-prompt-submit", at: 1)
        let described = String(describing: prompt)
        suite.expect(!described.contains("Refactor the notch") && !described.contains("sk-ant"),
                     "a prompt's text is never kept")
        suite.expect(prompt?.title == "Notch refactor", "a session's custom title is kept")

        let edit = event("pre-tool-edit", at: 1)
        suite.expect(edit?.action?.text() == "Editing NotchView.swift", "an edit names only the file")
        suite.expect(!String(describing: edit).contains("let a = 2"), "an edit's new text is never kept")
        let bash = event("pre-tool-bash", at: 1)?.action
        suite.expect(bash?.kind == .run && bash?.text().hasPrefix("Running: GITHUB_TOKEN=•••") == true
                        && bash?.text().contains("swift test --filter Notch") == true
                        && bash?.text().contains("echo done") == false,
                     "a command shows its first line with the token masked: \(bash?.text() ?? "nil")")
        let subagent = event("subagent-pre-tool", at: 1)
        suite.expect(subagent?.agentID == "agent-abc123" && subagent?.agentType == "Explore",
                     "a subagent's tool use says which subagent")
        suite.expect(event("stop", at: 1)?.summary == "I've moved the session list into its own card and added tests.",
                     "a finished turn keeps the reply's first line")
        suite.expect(event("post-tool-failure-interrupt", at: 1)?.isInterrupt == true, "an interrupted tool is read")

        let iterm = AgentHookEvent.parse(data("envelope-iterm"))
        suite.expect(iterm?.sessionID == mainID && iterm?.action?.text() == "Editing NotchView.swift",
                     "the helper's envelope carries the payload")
        suite.expect(iterm?.context.agentPID == 39990, "Claude Code is the first process above the hook's shell")
        suite.expect(iterm?.context.tty == "ttys004", "the session's terminal device is read from Claude Code's process")
        suite.expect(iterm?.context.hostAppPath == "/Applications/iTerm.app", "the host app is the first app above Claude Code")
        suite.expect(iterm?.context.git?.branch == "agent-sessions" && iterm?.context.git?.linked == false,
                     "the checkout's branch arrives with the event")
        suite.expect(iterm?.context.env["ITERM_SESSION_ID"]?.hasPrefix("w0t1p0:") == true, "iTerm's session id is kept")

        let t3 = AgentHookEvent.parse(data("envelope-t3"))
        suite.expect(t3?.context.agentPID == 40100, "Claude Code's own process id wins when it gives one")
        suite.expect(t3?.context.bundleID == "com.t3tools.t3code" && t3?.context.isT3Delegate == false,
                     "a T3 Code thread the person opened is a main session")
        suite.expect(t3?.context.hostAppPath == "/Users/dev/Applications/T3 Code (Nightly).app",
                     "T3 Code is found above Claude Code")
        suite.expect(!String(describing: t3).contains("secret prompt text"), "an envelope's prompt is dropped too")
        let child = AgentHookEvent.parse(data("envelope-t3-delegate"))
        suite.expect(child?.context.isT3Delegate == true, "a thread T3 Code delegated is recognised as a child")

        let prefix = AgentHookEvent.parse(data("envelope-prefix"))
        suite.expect(prefix?.kind == .preToolUse && prefix?.sessionID == "big-write-0001" && prefix?.toolName == "Write",
                     "a payload too big to embed still gives its session and tool")
        suite.expect(prefix?.context.tty == "ttys007", "a cut-off payload keeps its context")
    }

    // MARK: Redaction

    static func redaction(_ suite: TestSuite) {
        let cases: [(String, String, String)] = [
            ("export OPENAI_API_KEY=sk-proj-abcdefghijklmnop1234 && run", "sk-proj-abcdefghijklmnop1234", "an API key variable"),
            ("curl -H 'Authorization: Bearer abcdef0123456789abcdef'", "abcdef0123456789abcdef", "a bearer token"),
            ("git clone https://me:hunter2@example.com/repo.git", "hunter2", "a password in a URL"),
            ("mysql --password=s3cretpass -u root", "s3cretpass", "a password flag"),
            ("echo {\"password\": \"open sesame\"}", "open sesame", "a password field"),
            ("aws s3 ls # AKIAIOSFODNN7EXAMPLE", "AKIAIOSFODNN7EXAMPLE", "an AWS access key"),
            ("token xoxb-1234567890-abcdefghij", "xoxb-1234567890-abcdefghij", "a Slack token"),
            ("deploy 0123456789abcdef0123456789abcdef01234567", "0123456789abcdef0123456789abcdef01234567", "a long hex secret"),
        ]
        for (input, secret, label) in cases {
            let output = AgentRedaction.line(input, limit: 200)
            suite.expect(!output.contains(secret) && output.contains(AgentRedaction.mask),
                         "\(label) is masked: \(output)")
        }
        suite.expect(AgentRedaction.line("swift build -c release", limit: 80) == "swift build -c release",
                     "an ordinary command is left as it is")
        suite.expect(AgentRedaction.line(String(repeating: "word ", count: 40), limit: 20).count == 20,
                     "a long line is cut to its limit")
        let permission = event("permission-request", at: 1)?.action
        suite.expect(permission.map { !$0.detail.contains("hunter2") && !$0.detail.contains("abcdef0123456789abcdef") } == true,
                     "a permission's command is redacted: \(permission?.detail ?? "nil")")
    }

    // MARK: Transitions

    static func transitions(_ suite: TestSuite) {
        var tracker = AgentSessionTracker()
        func apply(_ name: String, _ seconds: TimeInterval) -> AgentSessionChange? {
            guard let event = event(name, at: seconds) else { return nil }
            return tracker.apply(event)
        }
        var phase: AgentSessionPhase? { tracker.sessions[mainID]?.phase }

        suite.expect(apply("session-start", 0) == nil && phase == .ready, "a new session is ready")
        _ = apply("user-prompt-submit", 10)
        suite.expect(phase == .working && tracker.sessions[mainID]?.action == .thinking
                        && tracker.sessions[mainID]?.turnStarted == Date(timeIntervalSince1970: 10),
                     "a prompt starts a turn")
        _ = apply("pre-tool-edit", 12)
        suite.expect(tracker.sessions[mainID]?.action?.text() == "Editing NotchView.swift" && tracker.sessions[mainID]?.toolRunning == true,
                     "a tool becomes the current action")
        _ = apply("post-tool", 13)
        _ = apply("pre-tool-bash", 14)
        let asked = apply("permission-request", 15)
        if case .needsPermission(let session)? = asked {
            suite.expect(session.tool == "Bash" && session.phase == .waitingPermission,
                         "a permission request alerts once, naming the tool")
        } else {
            suite.expect(false, "a permission request alerts: \(String(describing: asked))")
        }
        suite.expect(apply("notification-permission", 16) == nil && phase == .waitingPermission,
                     "Claude Code's permission notice after the request does not alert twice")
        _ = apply("subagent-pre-tool", 17)
        suite.expect(phase == .waitingPermission, "a subagent working on does not hide a pending permission")
        if var other = event("post-tool", at: 18) {
            other.toolUseID = "toolu_01READ"
            tracker.apply(other)
        }
        suite.expect(phase == .waitingPermission, "another tool call finishing beside the request does not end the wait")
        // Two Bash calls run; the request names the first one's command.
        var pair = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0).map { pair.apply($0) }
        if var first = event("pre-tool-bash", at: 1) {
            first.action = event("permission-request", at: 3)?.action
            pair.apply(first)
        }
        if var second = event("pre-tool-bash", at: 2) {
            second.toolUseID = "toolu_02BASH"
            second.action = .tool("Bash", input: ["command": "ls"], cwd: nil)
            pair.apply(second)
        }
        _ = event("permission-request", at: 3).map { pair.apply($0) }
        if var done = event("post-tool", at: 4) {
            done.toolUseID = "toolu_02BASH"
            pair.apply(done)
        }
        suite.expect(pair.sessions[mainID]?.phase == .waitingPermission,
                     "the request waits on the call it names, not the latest call of that tool")
        // Two identical calls: the wait could be either, so it lasts until both end.
        var twins = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0).map { twins.apply($0) }
        let twinAction = event("permission-request", at: 3)?.action
        for (index, id) in ["toolu_A", "toolu_B"].enumerated() {
            if var call = event("pre-tool-bash", at: 1 + Double(index) * 0.5) {
                call.toolUseID = id
                call.action = twinAction
                twins.apply(call)
            }
        }
        _ = event("permission-request", at: 3).map { twins.apply($0) }
        func finish(_ id: String, at seconds: TimeInterval) {
            if var done = event("post-tool", at: seconds) { done.toolUseID = id; twins.apply(done) }
        }
        finish("toolu_B", at: 4)
        suite.expect(twins.sessions[mainID]?.phase == .waitingPermission, "one of two identical calls ending keeps the wait")
        finish("toolu_A", at: 5)
        suite.expect(twins.sessions[mainID]?.phase == .working, "the wait ends when the other one does too")
        _ = apply("post-tool", 30)
        suite.expect(phase == .working && tracker.sessions[mainID]?.detail == nil, "an approved tool resumes the turn")
        _ = apply("pre-compact", 31)
        suite.expect(tracker.sessions[mainID]?.action == .compacting, "compaction shows as the current action")
        let finished = apply("stop", 70)
        if case .finished(let session, let duration)? = finished {
            suite.expect(duration == 60 && session.detail?.hasPrefix("I've moved") == true,
                         "a finished turn reports its length from the prompt and its summary")
        } else {
            suite.expect(false, "a stop finishes the turn: \(String(describing: finished))")
        }
        suite.expect(apply("notification-idle", 130) == nil && phase == .finished,
                     "the idle notice after a finished turn changes nothing")
        suite.expect(apply("stop", 131) == nil, "a repeated stop does not alert again")

        // An event replayed from the spool after newer ones only fills in.
        _ = apply("pre-tool-edit", 20)
        suite.expect(phase == .finished, "an older event does not move a session back")

        _ = apply("user-prompt-submit", 200)
        let failed = apply("stop-failure", 205)
        if case .failed(let session)? = failed {
            suite.expect(session.detail == "API Error: 529 Overloaded", "a failed turn says why")
        } else {
            suite.expect(false, "StopFailure fails the turn")
        }
        _ = apply("user-prompt-submit", 300)
        _ = apply("pre-tool-bash", 301)
        _ = apply("post-tool-failure-interrupt", 302)
        suite.expect(phase == .interrupted, "a tool the person interrupted ends the turn as interrupted")

        _ = apply("subagent-start", 400)
        suite.expect(tracker.sessions[mainID]?.subagents.count == 1 && phase == .working,
                     "a subagent starting keeps the session working and is counted")
        _ = apply("subagent-stop", 410)
        suite.expect(tracker.sessions[mainID]?.subagents.isEmpty == true, "a subagent stopping is no longer counted")
        _ = apply("session-end", 500)
        suite.expect(phase == .ended, "SessionEnd ends the session")
        _ = apply("session-start", 600)
        suite.expect(phase == .ready, "a resumed session starts again")
    }

    static func waits(_ suite: TestSuite) {
        var tracker = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0).map { tracker.apply($0) }
        let question = event("ask-user-question", at: 5).map { tracker.apply($0) } ?? nil
        if case .needsInput(let session)? = question {
            suite.expect(session.detail == "Which layout should the sessions card use?",
                         "a question waits for the person and says what it asks")
        } else {
            suite.expect(false, "AskUserQuestion waits for input: \(String(describing: question))")
        }
        // Without a PermissionRequest hook, the notice alone still names the tool.
        var bare = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0).map { bare.apply($0) }
        let notice = event("notification-permission", at: 3).map { bare.apply($0) } ?? nil
        suite.expect(notice.map { if case .needsPermission(let s) = $0 { return s.tool == "Bash" } else { return false } } == true,
                     "a permission notice alone names the tool")
        // A turn whose stop never arrived and that Claude Code calls idle waits.
        var lost = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0).map { lost.apply($0) }
        _ = event("notification-idle", at: 90).map { lost.apply($0) }
        suite.expect(lost.sessions[mainID]?.phase == .waitingInput, "an idle notice mid-turn means the session waits")
    }

    // MARK: Pruning

    static func pruning(_ suite: TestSuite) {
        var tracker = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0, pid: 111).map { tracker.apply($0) }
        tracker.prune(now: Date(timeIntervalSince1970: 30), alive: { _ in true })
        suite.expect(tracker.sessions[mainID]?.phase == .working, "a live, recent session is left alone")
        tracker.prune(now: Date(timeIntervalSince1970: 40), alive: { $0 != 111 })
        suite.expect(tracker.sessions[mainID]?.phase == .ended, "a session whose process is gone ends without SessionEnd")
        tracker.prune(now: Date(timeIntervalSince1970: 40 + AgentSessionTracker.endedRetention + 1), alive: { _ in false })
        suite.expect(tracker.sessions[mainID] == nil, "an ended session is forgotten after a short while")

        var quiet = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0, pid: 222).map { quiet.apply($0) }
        quiet.prune(now: Date(timeIntervalSince1970: AgentSessionTracker.staleWorking + 1), alive: { _ in true })
        suite.expect(quiet.sessions[mainID]?.phase == .ready, "a turn silent too long stops showing as working")

        var building = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0, pid: 333).map { building.apply($0) }
        _ = event("pre-tool-bash", at: 1, pid: 333).map { building.apply($0) }
        building.prune(now: Date(timeIntervalSince1970: AgentSessionTracker.staleWorking + 60), alive: { _ in true })
        suite.expect(building.sessions[mainID]?.phase == .working, "a long-running tool keeps its session working longer")

        var orphan = AgentSessionTracker()
        _ = event("stop", at: 0, pid: nil).map { orphan.apply($0) }
        orphan.prune(now: Date(timeIntervalSince1970: AgentSessionTracker.silentRetention + 1), alive: { _ in true })
        suite.expect(orphan.sessions.isEmpty, "a session with no process to check is forgotten after a long silence")

        // A headless run finishes and exits at once: the finish still shows.
        var headless = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0, pid: 555).map { headless.apply($0) }
        _ = event("stop", at: 30, pid: 555).map { headless.apply($0) }
        _ = event("session-end", at: 31, pid: 555).map { headless.apply($0) }
        let shown = AgentSessionList.rows(sessions: Array(headless.sessions.values), live: [], now: Date(timeIntervalSince1970: 40))
        suite.expect(headless.sessions[mainID]?.phase == .finished && shown.first?.group == .finished,
                     "a finish followed by SessionEnd stays as a recent finish")
        var exited = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0, pid: 666).map { exited.apply($0) }
        _ = event("stop", at: 30, pid: 666).map { exited.apply($0) }
        exited.prune(now: Date(timeIntervalSince1970: 60), alive: { _ in false })
        suite.expect(exited.sessions[mainID]?.phase == .finished && exited.sessions[mainID]?.closed == true,
                     "a finished session whose process left keeps its outcome")
        exited.prune(now: Date(timeIntervalSince1970: 31 + AgentSessionList.recentWindow), alive: { _ in false })
        suite.expect(exited.sessions.isEmpty, "a closed session leaves once its finish is no longer recent")

        var check = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0, pid: 444).map { check.apply($0) }
        suite.expect(check.quietSessions(now: Date(timeIntervalSince1970: 5)).isEmpty, "a busy session is not checked")
        suite.expect(check.quietSessions(now: Date(timeIntervalSince1970: 20)).count == 1, "a quiet working session is checked")
        check.noteQuietCheck(mainID, at: Date(timeIntervalSince1970: 20), interrupted: false)
        suite.expect(check.quietSessions(now: Date(timeIntervalSince1970: 25)).isEmpty, "a checked session waits for the next check")
        check.noteQuietCheck(mainID, at: Date(timeIntervalSince1970: 40), interrupted: true)
        suite.expect(check.sessions[mainID]?.phase == .interrupted, "an interruption found in the transcript ends the turn")

        // Turning a permission or a question down stops the turn with no hook.
        for request in ["permission-request", "ask-user-question"] {
            var declined = AgentSessionTracker()
            _ = event("user-prompt-submit", at: 0).map { declined.apply($0) }
            _ = event(request, at: 1).map { declined.apply($0) }
            suite.expect(declined.sessions[mainID]?.phase.needsYou == true, "precondition: the session waits")
            let later = Date(timeIntervalSince1970: 21)
            suite.expect(declined.quietSessions(now: later).count == 1, "a quiet wait is checked for an interruption")
            declined.noteQuietCheck(mainID, at: later, interrupted: false)
            suite.expect(declined.sessions[mainID]?.phase.needsYou == true, "a request still open keeps waiting")
            declined.noteQuietCheck(mainID, at: later, interrupted: true)
            suite.expect(declined.sessions[mainID]?.phase == .interrupted, "a request turned down stops waiting")
        }
        var idle = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0).map { idle.apply($0) }
        _ = event("permission-request", at: 1).map { idle.apply($0) }
        let alert = event("notification-idle", at: 90).flatMap { idle.apply($0) }
        suite.expect(alert == nil && idle.sessions[mainID]?.phase == .ready,
                     "Claude back at its prompt ends a permission wait without an alert")
    }

    // MARK: Merging

    static func live(_ id: String, provider: AgentProvider = .claude, project: String = "Bento",
                     started: TimeInterval = 0) -> AgentLiveSession {
        AgentLiveSession(id: id, provider: provider, started: Date(timeIntervalSince1970: started),
                         lastActivity: Date(timeIntervalSince1970: started + 5), model: "claude-opus-5-5", project: project,
                         tokens: AgentTokens(input: 100, output: 2_000), cost: 1.25)
    }

    static func merging(_ suite: TestSuite) {
        var tracker = AgentSessionTracker()
        _ = event("user-prompt-submit", at: 0).map { tracker.apply($0) }
        _ = event("pre-tool-edit", at: 2).map { tracker.apply($0) }
        let now = Date(timeIntervalSince1970: 60)
        let logs = [live(transcript), live("/Users/dev/.codex/sessions/2026/12/02/rollout-x.jsonl", provider: .codex,
                                           project: "site", started: 10)]
        let rows = AgentSessionList.rows(sessions: Array(tracker.sessions.values), live: logs, now: now)
        suite.expect(rows.count == 2, "a session with hooks and a log shows once, beside a log-only one: \(rows.map(\.id))")
        let claude = rows.first { $0.sessionID == mainID }
        suite.expect(claude?.tokens.output == 2_000 && claude?.cost == 1.25 && claude?.line == "Editing NotchView.swift",
                     "the merged row takes the hook's action and the log's usage")
        suite.expect(claude?.branch == nil && claude?.project == "Bento", "the row names the project folder")
        suite.expect(rows.contains { $0.id.hasPrefix("log:") && $0.provider == .codex && $0.group == .working },
                     "an agent without hooks still shows from its log")
        let private_ = AgentSessionList.rows(sessions: Array(tracker.sessions.values),
                                             live: [live("/private" + transcript)], now: now)
        suite.expect(private_.count == 1, "a transcript path through /private matches the same session")
        let subagentLog = AgentSessionList.rows(sessions: Array(tracker.sessions.values),
                                                live: [live("/Users/dev/.claude/projects/-Users-dev-Code-Bento/\(mainID)/subagents/agent-1.jsonl")],
                                                now: now)
        suite.expect(subagentLog.count == 1, "a subagent's transcript belongs to its session's row")

        // Grouping: needs-you first, then working, then recent finishes.
        var many = AgentSessionTracker()
        func add(_ id: String, _ names: [String], at start: TimeInterval) {
            for (offset, name) in names.enumerated() {
                var payload = payload(name)
                payload["session_id"] = id
                payload["transcript_path"] = "/t/\(id).jsonl"
                if let event = AgentHookEvent.event(payload, time: Date(timeIntervalSince1970: start + Double(offset))) {
                    many.apply(event)
                }
            }
        }
        add("a", ["user-prompt-submit", "stop"], at: 0)
        add("b", ["user-prompt-submit", "pre-tool-bash"], at: 10)
        add("c", ["user-prompt-submit", "permission-request"], at: 20)
        add("d", ["session-start"], at: 30)
        add("e", ["user-prompt-submit", "stop"], at: 40)
        many.dismiss("e")
        let grouped = AgentSessionList.rows(sessions: Array(many.sessions.values), live: [], now: Date(timeIntervalSince1970: 100))
        suite.expect(grouped.map(\.id) == ["c", "b", "a"],
                     "rows go needs-you, working, finished; idle and dismissed ones stay off: \(grouped.map(\.id))")
        suite.expect(grouped.first?.line.hasPrefix("Needs permission · Bash") == true, "a wait says what it is for")
        suite.expect(grouped.last?.canDismiss == true && grouped.first?.canDismiss == false, "only finished rows dismiss")
        let later = AgentSessionList.rows(sessions: Array(many.sessions.values), live: [],
                                          now: Date(timeIntervalSince1970: AgentSessionList.recentWindow + 10))
        suite.expect(!later.contains { $0.id == "a" }, "an old finish leaves the list")
        let muted = AgentSessionList.rows(sessions: Array(many.sessions.values), live: [],
                                          now: Date(timeIntervalSince1970: 100), muted: ["/Users/dev/Code/Bento"])
        suite.expect(muted.allSatisfy(\.muted), "a muted project's rows are marked")
    }

    static func delegates(_ suite: TestSuite) {
        var tracker = AgentSessionTracker()
        guard let main = AgentHookEvent.parse(data("envelope-t3")),
              let child = AgentHookEvent.parse(data("envelope-t3-delegate")) else {
            suite.expect(false, "the T3 envelopes parse")
            return
        }
        tracker.apply(main)
        let childChange = tracker.apply(child)
        suite.expect(childChange.map { if case .needsPermission = $0 { return true } else { return false } } == true,
                     "a delegated child's permission request is still reported")
        let logs = [live("/Users/dev/.claude/projects/-Users-dev-Code-Bento-ws/t3-main-0001.jsonl"),
                    live("/Users/dev/.claude/projects/-Users-dev-Code-Bento-ws/t3-child-0001.jsonl")]
        let rows = AgentSessionList.rows(sessions: Array(tracker.sessions.values), live: logs,
                                         now: Date(timeIntervalSince1970: 1796237880))
        suite.expect(rows.count == 1 && rows.first?.sessionID == "t3-main-0001",
                     "a T3 child never shows as a session of its own, from hooks or from its log: \(rows.map(\.id))")
        suite.expect(rows.first?.group == .needsYou && rows.first?.childNeedsYou == true
                        && rows.first?.line.hasPrefix("A subagent needs you") == true && rows.first?.subagents == 1,
                     "the parent shows that its child needs the person")
        suite.expect(rows.first?.isWorktree == true && rows.first?.branch == "agent-sessions" && rows.first?.project == "Bento-ws",
                     "a worktree session shows its folder and branch")

        var orphan = AgentSessionTracker()
        orphan.apply(child)
        let alone = AgentSessionList.rows(sessions: Array(orphan.sessions.values), live: [logs[1]],
                                          now: Date(timeIntervalSince1970: 1796237880))
        suite.expect(alone.count == 1 && alone.first?.line.hasPrefix("A subagent needs you") == true,
                     "a T3 child whose parent is unknown shows only while it needs the person, marked as a subagent: \(alone.map(\.line))")

        // Two T3 Code threads in the child's project: which one delegated is
        // unknown, so neither takes the child's request as its own.
        var two = AgentSessionTracker()
        let other = String(decoding: data("envelope-t3"), as: UTF8.self).replacingOccurrences(of: "t3-main-0001", with: "t3-main-0002")
        two.apply(main)
        if let second = AgentHookEvent.parse(Data(other.utf8)) { two.apply(second) }
        two.apply(child)
        let both = AgentSessionList.rows(sessions: Array(two.sessions.values), live: [],
                                         now: Date(timeIntervalSince1970: 1796237880))
        suite.expect(both.filter { $0.childNeedsYou }.isEmpty && both.count == 3,
                     "with two possible parents the child is not pinned on either: \(both.map(\.id))")
        // A Codex thread in the project may be the one that delegated.
        let codex = AgentLiveSession(id: "/Users/dev/.codex/sessions/rollout-1.jsonl", provider: .codex,
                                     started: Date(timeIntervalSince1970: 1796237800),
                                     lastActivity: Date(timeIntervalSince1970: 1796237870),
                                     model: "", project: "Bento-ws", tokens: AgentTokens(), cost: 0)
        let withCodex = AgentSessionList.rows(sessions: Array(tracker.sessions.values), live: logs + [codex],
                                              now: Date(timeIntervalSince1970: 1796237880))
        suite.expect(withCodex.first { $0.sessionID == "t3-main-0001" }?.childNeedsYou == false,
                     "with a Codex turn in the project, the Claude thread does not take the child as its own")
        var idle = AgentSessionTracker()
        idle.apply(child)
        var done = AgentHookEvent(kind: .postToolUse, sessionID: child.sessionID, time: Date(timeIntervalSince1970: 1796237900))
        done.context = child.context
        idle.apply(done)
        suite.expect(AgentSessionList.rows(sessions: Array(idle.sessions.values), live: [],
                                           now: Date(timeIntervalSince1970: 1796237900)).isEmpty,
                     "an unplaced child that does not need the person stays off the list")
    }

    // MARK: Transcript

    static func transcriptTail(_ suite: TestSuite) {
        let interrupted = """
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Running the build."}]}}
        {"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}
        """
        suite.expect(AgentTranscriptTail.endsInterrupted(Data(interrupted.utf8)), "an interruption note ends the transcript")
        // A subagent can ask after the main turn was stopped, so only a note
        // written since the request says it was turned down.
        let asked = Date(timeIntervalSince1970: 1796237880)
        for (seconds, turnedDown) in [(-60.0, false), (5, true)] {
            let time = asked.addingTimeInterval(seconds).ISO8601Format()
            let note = Data(#"{"type":"user","timestamp":"\#(time)","message":{"content":"[Request interrupted by user]"}}"#.utf8)
            suite.expect(AgentTranscriptTail.endsInterrupted(note, after: asked) == turnedDown && AgentTranscriptTail.endsInterrupted(note),
                         "a request outlives an interruption older than it")
        }
        suite.expect(!AgentTranscriptTail.endsInterrupted(Data(interrupted.utf8), after: asked), "a note with no time is not newer")
        let normal = """
        {"type":"user","message":{"role":"user","content":"Fix it"}}
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Fixed the crash in NotchView.\\nMore."}]}}
        {"type":"system","subtype":"turn_duration"}
        """
        suite.expect(!AgentTranscriptTail.endsInterrupted(Data(normal.utf8)), "a reply is not an interruption")
        // A partial first line, as from reading a file's tail, is skipped.
        suite.expect(!AgentTranscriptTail.endsInterrupted(Data(("t\":1}\n" + normal).utf8)), "a cut-off first line is ignored")
    }
}
