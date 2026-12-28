// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The rule that keeps the Mac awake while Claude or Codex works, and above
/// all everything that has to end it. No test touches a power setting: the
/// manager runs on the fixture's stand-ins, the guard on fake commands.
enum KeepAwakeAgentsTests {
    private typealias C = KeepAwakeLidSleepContract

    static func run(_ suite: TestSuite) {
        let name = "com.sachinmitra.bento.tests.agents-awake"
        guard let defaults = UserDefaults(suiteName: name) else { return suite.expect(false, "test defaults open") }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        tracking(suite, defaults)
        sessions(suite, defaults)
        grace(suite)
        closedLid(suite)
        crash(suite)
    }

    private static func tracking(_ suite: TestSuite, _ defaults: UserDefaults) {
        defaults.set(true, forKey: AppFeature.keepAwake.availabilityKey)
        for feature in [AppFeature.agentUsage, .notch, .notchAgents] { defaults.set(false, forKey: feature.availabilityKey) }
        suite.expect(!NotchAgentSupport.monitorsUsage(in: defaults), "nothing reads sessions while the rule is off")
        defaults.set(true, forKey: DefaultsKey.keepAwakeAgents)
        suite.expect(NotchAgentSupport.monitorsUsage(in: defaults) && NotchAgentSupport.monitorsBehindIsland(in: defaults)
                        && !NotchAgentSupport.showsUsage(in: defaults) && !NotchAgentSupport.isEnabled(in: defaults),
                     "the rule reads sessions behind a closed lid, without turning the AI page on")
        defaults.set(false, forKey: DefaultsKey.notchAgentsClaude)
        suite.expect(KeepAwakeAgents.tracked(in: defaults) == [.codex], "an agent turned off is not followed")
        defaults.set(false, forKey: DefaultsKey.notchAgentsCodex)
        suite.expect(!NotchAgentSupport.monitorsUsage(in: defaults), "with both off there is nothing to read")
        defaults.removeObject(forKey: DefaultsKey.notchAgentsClaude)
        defaults.removeObject(forKey: DefaultsKey.notchAgentsCodex)
        defaults.set(false, forKey: AppFeature.keepAwake.availabilityKey)
        suite.expect(!NotchAgentSupport.monitorsUsage(in: defaults), "removing Keep Awake stops the reading")
        defaults.set(true, forKey: AppFeature.keepAwake.availabilityKey)
        suite.expect(SettingsBackupSupport.exportKeys().isSuperset(of: [DefaultsKey.keepAwakeAgents, DefaultsKey.keepAwakeAgentsGrace]),
                     "the rule is part of a settings backup")
        suite.expect(KeepAwakeAutomationSupport.enabledConditions(externalDisplayEnabled: false, powerEnabled: true,
                                                                  runningAppsEnabled: false, agentsTracked: false) == [.power],
                     "All does not wait for an agent rule that cannot follow anything")
    }

    private static func sessions(_ suite: TestSuite, _ defaults: UserDefaults) {
        func working(_ tracker: AgentSessionTracker, live: [AgentLiveSession] = [], at now: TimeInterval) -> [AgentWork] {
            let sessions = Array(tracker.sessions.values), now = Date(timeIntervalSince1970: now)
            return KeepAwakeAgents.working(rows: AgentSessionList.rows(sessions: sessions, live: live, now: now),
                                           sessions: sessions, live: live, in: defaults)
        }
        func session(_ events: [String]) -> AgentSessionTracker {
            var tracker = AgentSessionTracker()
            for (second, name) in events.enumerated() {
                _ = AgentSessionTests.event(name, at: TimeInterval(second)).map { tracker.apply($0) }
            }
            return tracker
        }
        func pruned(_ tracker: AgentSessionTracker, at now: TimeInterval, alive: Bool = true) -> [AgentWork] {
            var tracker = tracker
            tracker.prune(now: Date(timeIntervalSince1970: now)) { _ in alive }
            return working(tracker, at: now)
        }
        let thinking = session(["user-prompt-submit"])
        suite.expect(working(thinking, at: 1).map(\.provider) == [.claude], "a running turn counts")
        suite.expect(pruned(thinking, at: 590).count == 1 && pruned(thinking, at: 610).isEmpty,
                     "a session that stops updating is dropped after ten minutes")
        let command = session(["user-prompt-submit", "pre-tool-bash"])
        suite.expect(pruned(command, at: 44 * 60).count == 1 && pruned(command, at: 46 * 60).isEmpty,
                     "a silent command is dropped after 45 minutes")
        suite.expect(pruned(command, at: 5, alive: false).isEmpty, "an agent that crashed is dropped at once")
        suite.expect(working(session(["user-prompt-submit", "pre-tool-bash", "permission-request"]), at: 3).isEmpty,
                     "a permission waiting for an answer does not count")
        suite.expect(working(session(["user-prompt-submit", "ask-user-question"]), at: 3).isEmpty,
                     "a question waiting for an answer does not count")

        func stop(_ tasks: [[String: Any]], at seconds: TimeInterval) -> AgentHookEvent? {
            var payload = AgentSessionTests.payload("stop")
            payload["background_tasks"] = tasks
            var context = AgentHookContext()
            context.env["CLAUDE_PID"] = "4242"
            return AgentHookEvent.event(payload, time: Date(timeIntervalSince1970: seconds), context: context)
        }
        func stopped(_ tasks: [[String: Any]], then more: [String] = []) -> AgentSessionTracker {
            var tracker = thinking
            _ = stop(tasks, at: 60).map { tracker.apply($0) }
            for name in more { _ = AgentSessionTests.event(name, at: 61).map { tracker.apply($0) } }
            return tracker
        }
        let shell: [String: Any] = ["id": "task-001", "type": "shell", "status": "running", "command": "swift build"]
        let left = stopped([shell])
        suite.expect(pruned(left, at: 61 + 44 * 60).count == 1 && pruned(left, at: 60 + 45 * 60).isEmpty,
                     "a command a finished turn left running counts for 45 minutes")
        var server = left
        for minute in [20, 40, 60] {
            _ = AgentSessionTests.event("user-prompt-submit", at: TimeInterval(minute * 60)).map { server.apply($0) }
            _ = stop([shell], at: TimeInterval(minute * 60 + 1)).map { server.apply($0) }
        }
        suite.expect(pruned(server, at: 61 * 60).isEmpty, "a server left on for many turns counts only from the first")
        suite.expect(left.sessions.values.allSatisfy { $0.phase == .finished }, "the turn itself is still shown as finished")
        suite.expect(pruned(left, at: 70, alive: false).isEmpty && working(stopped([shell], then: ["session-end"]), at: 62).isEmpty,
                     "work left running ends with its session")
        suite.expect(working(stopped([shell], then: ["stop"]), at: 62).isEmpty && working(stopped([]), at: 61).isEmpty
                        && working(stopped([["type": "cloud session", "status": "running"], ["type": "shell", "status": "completed"]]), at: 61).isEmpty,
                     "only work still running on this Mac counts")

        func compacted(after names: [String], then more: [String] = []) -> AgentSessionTracker {
            var tracker = session(names + ["pre-compact"])
            suite.expect(tracker.sessions.values.first?.phase == .working, "compacting shows as work")
            for name in more { _ = AgentSessionTests.event(name, at: 8).map { tracker.apply($0) } }
            var start = AgentSessionTests.event("session-start", at: 9)!
            start.source = "compact"
            tracker.apply(start)
            return tracker
        }
        let idle = compacted(after: ["user-prompt-submit", "stop"]).sessions.values.first
        suite.expect(idle?.phaseSince == Date(timeIntervalSince1970: 1) && idle?.lastOutcome == idle?.phaseSince,
                     "and its last turn as old as it was")
        suite.expect(idle?.phase == .finished
                        && compacted(after: ["session-start"]).sessions.values.first?.phase == .ready,
                     "compacting between turns leaves the session where it stood")
        suite.expect(compacted(after: ["user-prompt-submit"]).sessions.values.first?.phase == .working
                        && compacted(after: ["session-start"], then: ["user-prompt-submit"]).sessions.values.first?.phase == .working,
                     "compacting inside a turn is still that turn")

        func replayed(_ names: [String], alive: Bool) -> Bool {
            var tracker = AgentSessionTracker()
            tracker.replay(names.enumerated().compactMap { AgentSessionTests.event($1, at: TimeInterval($0)) },
                           now: Date(timeIntervalSince1970: 60)) { _ in alive }
            return !working(tracker, at: 60).isEmpty
        }
        suite.expect(replayed(["user-prompt-submit"], alive: true) && !replayed(["user-prompt-submit"], alive: false)
                        && !replayed(["user-prompt-submit", "stop"], alive: true),
                     "of what was saved while Bento was away, only a turn still running counts")

        func turn(_ provider: AgentProvider) -> AgentLiveSession {
            AgentLiveSession(id: "/logs/\(provider.rawValue).jsonl", provider: provider, started: Date(timeIntervalSince1970: 0),
                             lastActivity: Date(timeIntervalSince1970: 0), model: "", project: "bento", tokens: AgentTokens(), cost: 0)
        }
        suite.expect(working(AgentSessionTracker(), live: [turn(.codex), turn(.gemini)], at: 1).map(\.provider) == [.codex],
                     "a Codex turn known only from its log counts, and other agents do not")
        var child = AgentSessionTracker()
        if let event = AgentHookEvent.parse(AgentSessionTests.data("envelope-t3-delegate")) {
            var prompt = AgentHookEvent(kind: .userPromptSubmit, sessionID: event.sessionID, time: event.time)
            prompt.context = event.context
            child.apply(prompt)
            suite.expect(working(child, at: event.time.timeIntervalSince1970).count == 1,
                         "a delegated session whose thread is unknown still counts")
        } else { suite.expect(false, "the delegated fixture parses") }

        let strings = FeatureStrings.keepAwakeAutomation(.enUS)
        let work = [AgentWork(provider: .codex, project: "site", since: Date(timeIntervalSince1970: 60)),
                    AgentWork(provider: .claude, project: "bento", since: Date(timeIntervalSince1970: 0))]
        suite.expect(strings.activeStatus(for: [.agents, .power], waitingForPower: false, agents: work)
                        .hasPrefix("Awake for bento: Claude and 1 more, since "), "the status names the longest-running work")
        suite.expect(strings.activeStatus(for: [], waitingForPower: false, waitingForAgents: true) == strings.agentsWaiting,
                     "the grace time is not called work")
    }

    private static func grace(_ suite: TestSuite) {
        let start = ContinuousClock.now
        let delays: [KeepAwakeAutomationCondition: Int] = [.agents: 300, .power: 10]
        var grace = KeepAwakeGrace()
        func deadlines(_ previous: Set<KeepAwakeAutomationCondition>, _ matching: Set<KeepAwakeAutomationCondition>,
                       _ seconds: Int) -> [KeepAwakeAutomationCondition: ContinuousClock.Instant] {
            grace.deadlines(enabled: [.agents, .power], previous: previous, matching: matching, seconds: delays,
                            now: start + .seconds(seconds))
        }
        suite.expect(deadlines([], [], 0).isEmpty, "agents that never worked earn no grace time")
        suite.expect(deadlines([.agents, .power], [], 0) == [.agents: start + .seconds(300), .power: start + .seconds(10)],
                     "each condition keeps its own time")
        suite.expect(deadlines([], [], 299).keys.sorted { $0.rawValue < $1.rawValue } == [.agents], "agents outlast power's shorter time")
        suite.expect(deadlines([], [], 300).isEmpty && deadlines([], [], 301).isEmpty, "the grace time ends once and for all")
        suite.expect(KeepAwakeAgents.sanitizedGrace(0) == 5 && KeepAwakeAgents.sanitizedGrace(100_000) == 5,
                     "a damaged setting cannot mean forever")
    }

    /// A closed-lid session the agent rule started.
    private static func agentSession() -> C.Service {
        let service = C.reset()
        service.recoveryCompleted = true
        service.enabledConditions = [.agents]
        service.matchingConditions = [.agents]
        service.evaluateAutomation()
        C.drain()
        return service
    }

    private static func ended(_ service: C.Service) -> Bool {
        C.drain()
        return !service.isActive && !service.assertionsHeld && !service.clamshellActive && !service.lidGuard.armed
            && C.Sudoers.calls == [true, false] && C.calls == 1
    }

    private static func closedLid(_ suite: TestSuite) {
        let finished = agentSession()
        suite.expect(finished.isActive && finished.clamshellActive && finished.lidGuard.armed && C.Sudoers.calls == [true],
                     "working agents start a closed-lid session with its guard")
        finished.matchingConditions = []
        finished.evaluateAutomation()
        suite.expect(finished.isActive && finished.waitingFor == [.agents] && finished.graceEvaluation != nil,
                     "the last turn ending leaves the grace time")
        // The same loss, six minutes ago.
        finished.grace = KeepAwakeGrace()
        _ = finished.grace.deadlines(enabled: [.agents], previous: [.agents], matching: [], seconds: [.agents: 300],
                                     now: .now - .seconds(360))
        finished.evaluateAutomation()
        suite.expect(ended(finished), "after it lid sleep is back on and the closed Mac goes to sleep")

        let hot = agentSession()
        var reason: C.EndReason?
        hot.onSessionEnded = { reason = $0 }
        C.ProcessInfo.processInfo.thermalState = .fair
        hot.checkBattery()
        C.ProcessInfo.processInfo.thermalState = .serious
        C.BrightnessService.lid = false
        hot.checkBattery()
        suite.expect(hot.isActive, "warmth, or heat with the lid open, ends nothing")
        C.BrightnessService.lid = true
        hot.checkBattery()
        suite.expect(ended(hot) && reason == .heat, "heat with the lid closed ends the session and says why")
        C.ProcessInfo.processInfo.thermalState = .nominal
        hot.evaluateAutomation()
        suite.expect(!hot.isActive, "agents still working do not start it again once the Mac has cooled")

        let desk = agentSession()
        C.externalDisplay = true
        C.SystemInfo.battery = (isOnBattery: false, percent: 80)
        C.ProcessInfo.processInfo.thermalState = .serious
        desk.checkBattery()
        suite.expect(desk.isActive, "heat ends nothing on a docked Mac, which macOS keeps on anyway")
        C.SystemInfo.battery = (isOnBattery: true, percent: 80)
        desk.checkBattery()
        suite.expect(!desk.isActive, "unplugged from the desk, it does")

        let off = agentSession()
        off.toggle()
        off.matchingConditions = []
        off.evaluateAutomation()
        off.matchingConditions = [.agents]
        off.evaluateAutomation()
        suite.expect(!off.isActive && off.automationStop != nil, "turned off by hand, a question answered does not turn it on again")
        off.automationStop?.idleSince = .now - .seconds(360)
        off.evaluateAutomation()
        suite.expect(off.isActive && off.automationStop == nil, "work begun after a real pause does")

        let desks = agentSession()
        desks.enabledConditions = [.agents, .power]
        desks.matchingConditions = [.agents, .power]
        desks.toggle()
        for matching: Set<KeepAwakeAutomationCondition> in [[.power], [.agents, .power], [.power]] {
            desks.matchingConditions = matching
            desks.evaluateAutomation()
        }
        suite.expect(!desks.isActive, "power that never left does not turn it on again")
        desks.requireAll = true
        for matching: Set<KeepAwakeAutomationCondition> in [[.power], [.agents, .power]] {
            desks.matchingConditions = matching
            desks.evaluateAutomation()
        }
        suite.expect(!desks.isActive, "nor does a question answered while All also asks for power")
        desks.requireAll = false
        for matching: Set<KeepAwakeAutomationCondition> in [[], [.power]] {
            desks.matchingConditions = matching
            desks.evaluateAutomation()
        }
        suite.expect(desks.isActive, "plugging in again does")

        let waiting = agentSession()
        waiting.matchingConditions = []
        waiting.evaluateAutomation()
        waiting.toggle()
        waiting.matchingConditions = [.agents]
        waiting.evaluateAutomation()
        suite.expect(!waiting.isActive, "turned off just after a turn, the next one does not turn it on again")

        let manual = C.reset()
        manual.activate(minutes: 60)
        C.drain()
        C.ProcessInfo.processInfo.thermalState = .critical
        manual.checkBattery()
        suite.expect(ended(manual), "heat ends a closed-lid session started by hand too")

        let low = agentSession()
        C.UserDefaults.standard.set(10, forKey: C.DefaultsKey.batteryLimit)
        C.SystemInfo.battery = (isOnBattery: true, percent: 10)
        low.checkBattery()
        low.evaluateAutomation()
        suite.expect(ended(low), "the battery floor ends it while agents still work")

        let quit = agentSession()
        quit.deactivate(reason: .quit)
        suite.expect(ended(quit), "quitting with the lid closed restores lid sleep first")

        let refused = agentSession()
        C.Sudoers.results = [false]
        refused.deactivate(reason: .quit)
        suite.expect(refused.lidGuard.armed, "a quit that could not restore sleep leaves that to the guard")

        let unguarded = C.reset()
        unguarded.lidGuard.spawns = false
        unguarded.activate(minutes: 60)
        C.drain()
        suite.expect(!unguarded.clamshellActive && C.Sudoers.calls.isEmpty, "lid sleep is never turned off without the guard")
    }

    /// The real guard process with commands that only write down their arguments.
    private static func crash(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "bento-lid-guard-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func log(_ test: String) -> String { (try? String(contentsOf: folder.appending(path: test), encoding: .utf8)) ?? "" }
        func tool(_ name: String, _ body: String) -> String {
            let url = folder.appending(path: name)
            try? "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url.path
        }
        func lidGuard(_ test: String, closed: String, sleeps: String) -> ClosedLidGuard {
            let log = folder.appending(path: test).path
            return ClosedLidGuard(script: ClosedLidGuard.script(
                sudo: tool("sudo-" + test, "echo \"sudo $1 ${3} ${4}\" >> '\(log)'"),
                pmset: tool("pmset-" + test, "echo \"pmset $1\" >> '\(log)'"),
                ioreg: tool("ioreg-" + test, "echo '\"AppleClamshellState\" = \(closed)'; echo '\"AppleClamshellCausesSleep\" = \(sleeps)'"),
                pause: "0.05"))
        }
        let restored = "sudo -n disablesleep 0\n"
        let guards = [("shut", "Yes", "Yes"), ("open", "No", "Yes"), ("docked", "Yes", "No"), ("ended", "Yes", "Yes")]
            .map { ($0.0, lidGuard($0.0, closed: $0.1, sleeps: $0.2)) }
        suite.expect(guards.allSatisfy { $0.1.arm() && $0.1.arm() }, "a guard starts once")
        Thread.sleep(forTimeInterval: 0.3)
        suite.expect(guards.allSatisfy { log($0.0).isEmpty }, "it does nothing while Bento runs")
        for (name, lid) in guards { if name == "ended" { lid.disarm() } else { lid.letGo() } }
        let limit = Date().addingTimeInterval(10)
        while Date() < limit, log("shut") != restored + "pmset sleepnow\n" || log("open") != restored || log("docked") != restored {
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 0.6)
        suite.expect(log("shut") == restored + "pmset sleepnow\n", "Bento gone with the lid shut: lid sleep returns and the Mac sleeps")
        suite.expect(log("open") == restored && log("docked") == restored,
                     "an open lid or a docked Mac gets lid sleep back without being put to sleep")
        suite.expect(log("ended").isEmpty, "a session that ended properly leaves the guard nothing to do")
    }
}
