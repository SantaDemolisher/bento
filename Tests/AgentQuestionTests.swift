// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Questions answered from the island: what is shown, what is sent back, and
/// every way a waiting hook is let go without an answer.
enum AgentQuestionTests {
    static func run(_ suite: TestSuite) {
        reading(suite)
        queue(suite)
        installing(suite)
        waiting(suite)
    }

    static func payload(_ event: String = "PermissionRequest", session: String = "s1", tool: String = AgentQuestionRequest.tool,
                        questions: [[String: Any]]? = nil, extra: [String: Any] = [:]) -> [String: Any] {
        let one: [String: Any] = ["question": "Which color?", "header": "Color", "multiSelect": false,
                                  "options": [["label": "Red", "description": "Warm"], ["label": "Blue", "description": "Cool", "preview": ""]]]
        var payload: [String: Any] = ["hook_event_name": event, "session_id": session, "cwd": "/Users/dev/Code/Bento",
                                      "tool_name": tool, "tool_input": ["questions": questions ?? [one], "metadata": ["source": "x"]]]
        payload.merge(extra) { _, new in new }
        return payload
    }

    static func line(_ payload: [String: Any], at time: TimeInterval = 100) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["v": 1, "t": time, "env": ["CLAUDE_PID": "4242"], "payload": payload])) ?? Data()
    }

    static func request(_ id: Int = 1, session: String = "s1", at time: TimeInterval = 100,
                        questions: [[String: Any]]? = nil) -> AgentQuestionRequest {
        AgentQuestionRequest(line: line(payload(session: session, questions: questions), at: time), id: id)!
    }

    static func event(_ name: String, session: String = "s1", tool: String = AgentQuestionRequest.tool, at time: TimeInterval = 101,
                      answers: [String: String]? = nil, extra: [String: Any] = [:]) -> AgentHookEvent {
        var extra = extra
        if let answers { extra["tool_input"] = ["answers": answers] }
        return AgentHookEvent.parse(line(payload(name, session: session, tool: tool, extra: extra), at: time))!
    }

    static func reading(_ suite: TestSuite) {
        var one = request()
        suite.expect(one.project == "Bento" && one.pid == 4242 && one.question.options.map(\.label) == ["Red", "Blue"]
                        && one.question.options[0].detail == "Warm", "a question is read with its choices")
        suite.expect(one.answers == nil && one.drafts[0].isEmpty, "nothing is answered at first")
        one.drafts[0].picked = [1]
        let reply = one.answers.flatMap(one.reply).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let output = reply?["hookSpecificOutput"] as? [String: Any]
        let decision = output?["decision"] as? [String: Any]
        let input = decision?["updatedInput"] as? [String: Any]
        let sent = input?["questions"] as? [[String: Any]]
        suite.expect(output?["hookEventName"] as? String == "PermissionRequest" && decision?["behavior"] as? String == "allow"
                        && input?["answers"] as? [String: String] == ["Which color?": "Blue"], "the reply answers by question text")
        suite.expect((sent?[0]["options"] as? [[String: Any]])?[1]["preview"] as? String == "" && sent?[0]["header"] as? String == "Color" && input?["metadata"] != nil
                        && sent?[0]["multiSelect"] as? Bool == false, "the questions go back whole, unshown fields included")

        let two: [[String: Any]] = [
            ["question": "Which?", "multiSelect": true, "options": [["label": "A"], ["label": "B"], ["label": "C"]]],
            ["question": "Why?", "options": [["label": "X"], ["label": "Y"]]],
        ]
        var several = request(questions: two)
        several.drafts[0].picked = [2, 0]
        suite.expect(several.answers == nil, "an open question keeps the rest from going")
        several.drafts[1].text = "  because \n"
        suite.expect(several.answers == ["Which?": "A, C", "Why?": "because"], "several labels join in order; own words are trimmed")
        several.drafts[0].text = "D"
        suite.expect(several.answers?["Which?"] == "A, C, D", "own words join the labels")
        several.drafts[1].text = "   "
        suite.expect(several.answers == nil, "blank words are no answer")

        func refused(_ payload: [String: Any]) -> Bool { AgentQuestionRequest(line: line(payload), id: 1) == nil }
        suite.expect(refused(payload(tool: "Bash")) && refused(payload("PreToolUse")), "only a question's request is held")
        suite.expect(refused(payload(extra: ["agent_id": "a1"])), "a subagent's question is left to its session")
        suite.expect(refused(payload(questions: [["question": "Which layout?", "options": [["label": "A", "preview": "[ ]"], ["label": "B"]]]])),
                     "choices with previews to compare are left to the session, which shows them")
        suite.expect(refused(payload(questions: [two[1], two[1]])), "two questions worded the same can't be answered by text")
        suite.expect(refused(payload(questions: [])) && refused(payload(questions: [["question": "Hm?"]]))
                        && refused(payload(questions: [["question": "Hm?", "options": [["name": "A"]]]])),
                     "a shape Bento does not know is left alone")
        suite.expect(refused(["hook_event_name": "PermissionRequest", "session_id": "s", "tool_name": AgentQuestionRequest.tool]),
                     "a payload cut off for size is left alone")
    }

    static func queue(_ suite: TestSuite) {
        func fresh() -> AgentQuestionQueue {
            var queue = AgentQuestionQueue()
            _ = queue.add(request())
            return queue
        }
        func released(_ event: AgentHookEvent) -> Bool {
            var queue = fresh()
            return queue.apply(event) == [1] && queue.requests.isEmpty
        }
        suite.expect(released(event("PostToolUse", answers: ["Which color?": "Red"])), "an answer in the session ends the wait")
        suite.expect(released(event("PostToolUseFailure")), "a failed question ends the wait")
        suite.expect(released(event("PreToolUse", tool: "Bash")), "the next tool call ends the wait, as after a denial")
        for name in ["UserPromptSubmit", "Stop", "StopFailure", "SessionEnd", "SessionStart"] {
            suite.expect(released(event(name)), "\(name) ends the wait")
        }
        suite.expect(!released(event("PostToolUse", tool: "Read")), "another call finishing beside it does not")
        suite.expect(!released(event("PreToolUse", tool: "Bash", extra: ["agent_id": "a1"])), "a subagent at work does not")
        suite.expect(!released(event("Stop", session: "s2")), "another session does not")
        suite.expect(!released(event("PreToolUse", at: 99)), "an event from before the question does not")
        suite.expect(!released(event("PermissionRequest")) && !released(event("Notification")), "its own events do not")

        var queue = fresh()
        suite.expect(queue.add(request(2, session: "s2", at: 90)) == [] && queue.waiting.map(\.id) == [2, 1], "oldest first")
        suite.expect(queue.add(request(3)) == [1, 3] && queue.waiting.map(\.id) == [2],
                     "two in one session can't be told apart, so both are let go")

        queue = fresh()
        suite.expect(queue.add(request(2, session: "s2"), locked: true) == [2] && queue.waiting.map(\.id) == [1],
                     "a question asked while the Mac is locked is not kept")
        suite.expect(queue.prune(now: Date(timeIntervalSince1970: 699), alive: { _ in true }) == [], "a question waits ten minutes")
        suite.expect(queue.prune(now: Date(timeIntervalSince1970: 700), alive: { _ in true }) == [1] && queue.requests.isEmpty,
                     "and no longer")
        queue = fresh()
        suite.expect(queue.prune(now: Date(timeIntervalSince1970: 101), alive: { $0 != 4242 }) == [1], "nor past its Claude Code")

        // Sending: success only once Claude Code reports the same answer.
        func sending() -> AgentQuestionQueue {
            var queue = fresh()
            queue.update(1) { $0.drafts[0].picked = [1] }
            suite.expect(queue.send(1, now: Date(timeIntervalSince1970: 100)) != nil && queue.waiting.isEmpty, "an answer is sent")
            return queue
        }
        queue = fresh()
        suite.expect(queue.send(1, now: Date()) == nil && queue.requests[0].state == .waiting, "no choice sends nothing")
        queue = sending()
        suite.expect(queue.send(1, now: Date()) == nil, "an answer is sent once")
        queue.closed(1, delivered: true)
        suite.expect(!queue.requests[0].state.isOutcome, "a delivered answer is not yet called a success")
        _ = queue.apply(event("PreToolUse", tool: "Bash"))
        suite.expect(!queue.requests[0].state.isOutcome, "a call beside it does not settle it")
        _ = queue.apply(event("PostToolUse", answers: ["Which color?": "Blue"]))
        suite.expect(queue.requests[0].state == .answered, "Claude Code reporting it is")
        queue = sending()
        _ = queue.apply(event("PostToolUse", answers: ["Which color?": "Red"]))
        suite.expect(queue.requests[0].state == .tooLate, "another answer won")
        queue = sending()
        _ = queue.apply(event("Stop"))
        suite.expect(queue.requests[0].state == .tooLate, "the turn ended without it")
        queue = sending()
        queue.closed(1, delivered: false)
        suite.expect(queue.requests[0].state == .tooLate, "a connection already gone says so")
        queue = sending()
        queue.confirmationPassed(1, now: Date(timeIntervalSince1970: 104))
        suite.expect(!queue.requests[0].state.isOutcome, "Claude Code gets a moment to report")
        queue.confirmationPassed(1, now: Date(timeIntervalSince1970: 105))
        suite.expect(queue.requests[0].state == .unconfirmed, "without a report nothing is claimed")
        suite.expect(queue.add(request(2)) == [] && queue.waiting.map(\.id) == [2], "the session's next question replaces the note")
        queue = fresh()
        queue.closed(1, delivered: false)
        suite.expect(queue.requests.isEmpty, "a card goes with its connection")
    }

    static func installing(_ suite: TestSuite) {
        let paths = AgentHookInstallerTests.paths
        func settings(_ answers: Bool) -> OrderedJSON? {
            AgentHookInstaller.adding(command: paths.command, marker: paths.marker, answers: answers, to: .object([]))
        }
        func status(_ settings: OrderedJSON?, _ answers: Bool) -> AgentHookInstaller.Status {
            AgentHookInstaller.status(of: settings, command: paths.command, marker: paths.marker, answers: answers)
        }
        func timeout(_ event: String) -> Int? {
            settings(true)?["hooks"]?[event]?.elements?.first?["hooks"]?.elements?.first?["timeout"]?.intValue
        }
        suite.expect(timeout("PermissionRequest") == 660 && timeout("PreToolUse") == 10, "only the question's hook may wait")
        suite.expect(TimeInterval(660) > AgentQuestionRequest.limit, "Claude Code outlasts Bento's own limit")
        suite.expect(status(settings(false), true) == .outdated, "older hooks need an update before a question can wait")
        suite.expect(status(settings(false), false) == .installed && status(settings(true), true) == .installed
                        && status(settings(true), false) == .installed, "each setting's own hooks, or longer ones, are current")
    }

    /// The compiled helper against the real socket server: what it prints,
    /// and that every way out but an answer prints nothing.
    static func waiting(_ suite: TestSuite) {
        let built = URL(fileURLWithPath: "build/bento-agent-hook")
        guard FileManager.default.isExecutableFile(atPath: built.path) else {
            suite.expect(false, "the hook's helper is built for its tests")
            return
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bento-ask-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = AgentHookPaths(folder: home.appendingPathComponent("AgentHooks"))
        try? FileManager.default.createDirectory(at: paths.folder, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: built, to: paths.helper)

        final class Log {
            let lock = NSLock()
            var asked: [AgentQuestionRequest] = [], closed: [(Int, Bool)] = [], lines = 0
            func read<T>(_ body: (Log) -> T) -> T { lock.withLock { body(self) } }
        }
        // Long, because a busy Mac can hold a helper up for seconds; a pass never waits for it.
        func until(_ seconds: TimeInterval = 30, _ done: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !done() { if Date() > end { return false }; Thread.sleep(forTimeInterval: 0.005) }
            return true
        }
        func server(_ log: Log, holds: Bool = true) -> AgentHookServer {
            let server = AgentHookServer(paths: paths) { _ in log.read { $0.lines += 1 } }
            server.onQuestion = { line, id in
                guard let request = AgentQuestionRequest(line: line, id: id) else { return false }
                log.read { $0.asked.append(request) }
                return true
            }
            server.onClosed = { id, delivered in log.read { $0.closed.append((id, delivered)) } }
            suite.expect(server.start(), "the question server listens")
            server.setHolds(holds)
            return server
        }
        func helper(_ payload: [String: Any]) -> (process: Process, output: () -> String) {
            // From a file, so a busy Mac cannot hold the event itself up.
            let event = home.appendingPathComponent(UUID().uuidString)
            try? (try? JSONSerialization.data(withJSONObject: payload))?.write(to: event)
            let process = Process(), output = Pipe()
            process.executableURL = paths.helper
            process.standardInput = try? FileHandle(forReadingFrom: event)
            process.standardOutput = output
            process.standardError = output
            try? process.run()
            return (process, {
                let printed = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                suite.expect(process.terminationStatus == 0, "the helper always exits 0")
                return String(decoding: printed, as: UTF8.self)
            })
        }

        var log = Log()
        var hooks = server(log)
        // A long question, so the reply takes more than one write.
        let long: [[String: Any]] = [["question": String(repeating: "Why? ", count: 20_000), "options": [["label": "A"], ["label": "B"]]]]
        let first = helper(payload(questions: long)), second = helper(payload(session: "s2"))
        suite.expect(until { log.read { $0.asked.count } == 2 } && first.process.isRunning && second.process.isRunning,
                     "two questions wait at once")
        guard var asked = log.read({ $0.asked }).first(where: { $0.sessionID == "s1" }),
              let other = log.read({ $0.asked }).first(where: { $0.sessionID == "s2" }) else {
            [first, second].forEach { $0.process.terminate() }
            return hooks.stop()
        }
        asked.drafts[0].picked = [0]
        let reply = asked.reply(asked.answers!)!
        hooks.answer(asked.id, with: reply)
        suite.expect(first.output() == String(decoding: reply, as: UTF8.self) + "\n", "the helper prints the whole reply")
        suite.expect(until { log.read { $0.closed.contains { $0 == (asked.id, true) } } }, "and says it did")
        suite.expect(second.process.isRunning, "the other question still waits")
        hooks.answer(asked.id, with: reply)
        suite.expect(until { log.read { $0.closed.contains { $0 == (asked.id, false) } } }, "a second answer finds the connection gone")
        hooks.release([other.id])
        suite.expect(second.output().isEmpty, "a question let go prints nothing")

        // Anything but one whole reply line prints nothing.
        for bad in ["", "yes", "{\"cut\": "] {
            let hook = helper(payload())
            let before = log.read { $0.asked.count }
            _ = until { log.read { $0.asked.count } > before || !hook.process.isRunning }
            hooks.answer(log.read { $0.asked.last!.id }, with: Data(bad.utf8))
            suite.expect(hook.output().isEmpty, "a malformed reply prints nothing: \(bad)")
        }

        // Claude Code stopping the hook closes the card.
        let count = log.read { $0.asked.count }
        let stopped = helper(payload())
        suite.expect(until { log.read { $0.asked.count } > count }, "a question waits")
        let stoppedID = log.read { $0.asked.last!.id }
        stopped.process.terminate()
        suite.expect(stopped.output().isEmpty && until { log.read { $0.closed.contains { $0 == (stoppedID, false) } } },
                     "a stopped hook is silent, and Bento hears of it")

        // Many other events never push a waiting question out.
        let kept = helper(payload(session: "kept"))
        suite.expect(until { log.read { $0.asked.last?.sessionID == "kept" } }, "a question waits")
        var idle: [Int32] = []
        for _ in 0..<70 {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(paths.boundSocket.path.utf8)) }
            _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            } }
            idle.append(fd)
            usleep(500)
        }
        suite.expect(kept.process.isRunning, "a flood of connections leaves the question waiting")
        idle.forEach { close($0) }
        // Turned off, every wait ends at once.
        hooks.setHolds(false)
        suite.expect(kept.output().isEmpty, "turning it off lets the hook go")
        let lines = log.read { $0.lines }
        suite.expect(helper(payload()).output().isEmpty && until { log.read { $0.lines } == lines + 1 },
                     "turned off, a question is only an event")

        // Bento quitting ends the wait too.
        hooks.setHolds(true)
        let quit = helper(payload(session: "quit"))
        suite.expect(until { log.read { $0.asked.last?.sessionID == "quit" } }, "a question waits")
        hooks.stop()
        suite.expect(quit.output().isEmpty, "Bento quitting lets the hook go")

        // A Bento that is stuck never says it holds the question.
        log = Log()
        hooks = server(log)
        let stuck = DispatchSemaphore(value: 0)
        hooks.onQuestion = { _, _ in stuck.wait(); return false }
        let started = Date()
        let silent = helper(payload())
        suite.expect(silent.output().isEmpty && (1.5...3.5).contains(Date().timeIntervalSince(started)),
                     "a stuck Bento is given up on after two seconds")
        let large: [String: Any] = ["hook_event_name": "PreToolUse", "session_id": "s1", "tool_name": "Write",
                                    "tool_input": ["content": String(repeating: "x", count: 200_000)]]
        suite.expect(helper(large).output().isEmpty, "a large event prints nothing")
        stuck.signal()
        suite.expect(until { log.read { $0.lines } == 2 }, "and is there, whole, once Bento reads again")
        hooks.stop()
        let cut = helper(payload(questions: [["question": String(repeating: "x", count: 300_000), "options": [["label": "A"]]]]))
        suite.expect(cut.output().isEmpty, "a question too long to send whole never waits")
        AgentHookServer.drainSpool(paths).forEach { line in
            suite.expect(!String(decoding: line, as: UTF8.self).contains("question\""), "no question reaches a file")
        }
    }
}
