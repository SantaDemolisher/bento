// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// One thing Claude Code asks, with the choices it offers.
struct AgentQuestion: Equatable {
    struct Option: Equatable {
        let label: String
        let detail: String
    }

    let text: String
    let options: [Option]
    let multiSelect: Bool
}

/// A question the island can answer: what the hook said, whose connection
/// waits, and how far the person got. Lives in memory only.
struct AgentQuestionRequest: Identifiable, Equatable {
    static let tool = "AskUserQuestion"
    /// How long a question waits here; the helper keeps the same limit.
    static let limit: TimeInterval = 10 * 60
    /// How long Claude Code has to report the answer it took.
    static let confirmation: TimeInterval = 5

    enum State: Equatable {
        case waiting
        /// Handed over, until Claude Code reports which answer it took.
        case sending([String: String], since: Date)
        case answered
        /// Another answer won, or the question was withdrawn.
        case tooLate
        /// Handed over, but Claude Code never said it took it.
        case unconfirmed

        var isOutcome: Bool { self == .answered || self == .tooLate || self == .unconfirmed }
    }

    /// One question's choice so far.
    struct Draft: Equatable {
        var picked: Set<Int> = []
        /// The person's own words; nil until they choose to write some.
        var text: String?

        var typed: String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var isEmpty: Bool { picked.isEmpty && typed.isEmpty }
    }

    /// The hook connection that waits, which is all that tells two apart.
    let id: Int
    let sessionID: String
    let time: Date
    let project: String
    let app: AgentSourceApp?
    /// T3 Code runs this session for another one.
    let isDelegate: Bool
    let pid: Int32?
    let questions: [AgentQuestion]
    /// The tool's input as Claude Code sent it, given back with the answers.
    let input: Data
    var drafts: [Draft]
    var step = 0
    var state = State.waiting

    /// Nil for anything the island can't show and answer in full: a
    /// subagent's question, choices with previews to compare, two questions
    /// worded the same, or a shape Claude Code does not use today.
    init?(line: Data, id: Int) {
        guard let event = AgentHookEvent.parse(line), event.kind == .permissionRequest, event.toolName == Self.tool,
              event.agentID == nil,
              let envelope = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let input = (envelope["payload"] as? [String: Any])?["tool_input"] as? [String: Any],
              let items = input["questions"] as? [[String: Any]], !items.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: input) else { return nil }
        var questions: [AgentQuestion] = []
        for item in items {
            guard let text = item["question"] as? String, !text.isEmpty,
                  let options = item["options"] as? [[String: Any]],
                  !options.contains(where: { ($0["preview"] as? String)?.isEmpty == false }) else { return nil }
            let read = options.compactMap { option in
                (option["label"] as? String).map { AgentQuestion.Option(label: $0, detail: option["description"] as? String ?? "") }
            }
            guard read.count == options.count, !read.isEmpty else { return nil }
            questions.append(AgentQuestion(text: text, options: read, multiSelect: item["multiSelect"] as? Bool ?? false))
        }
        guard Set(questions.map(\.text)).count == questions.count else { return nil }
        let session = {
            var session = AgentSession(id: event.sessionID, at: event.time)
            session.cwd = event.cwd
            session.context = event.context
            return session
        }()
        self.id = id
        sessionID = session.id
        time = event.time
        project = session.project
        app = session.app
        isDelegate = session.isDelegate
        pid = session.context.agentPID
        self.questions = questions
        self.input = data
        drafts = questions.map { _ in Draft() }
    }

    var question: AgentQuestion { questions[step] }
    var isLast: Bool { step == questions.count - 1 }

    /// Every question's answer by its text: the option's label, several
    /// joined by commas, or the person's own words. Nil while one is open.
    var answers: [String: String]? {
        var answers: [String: String] = [:]
        for (question, draft) in zip(questions, drafts) {
            guard !draft.isEmpty else { return nil }
            let labels = question.options.indices.filter(draft.picked.contains).map { question.options[$0].label }
            answers[question.text] = (labels + [draft.typed].filter { !$0.isEmpty }).joined(separator: ", ")
        }
        return answers
    }

    /// What the hook prints: the questions as they came, with the answers.
    func reply(_ answers: [String: String]) -> Data? {
        guard var input = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else { return nil }
        input["answers"] = answers
        return try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": [
            "hookEventName": "PermissionRequest",
            "decision": ["behavior": "allow", "updatedInput": input],
        ]])
    }
}

/// The questions waiting on the person, oldest first. Pure: it says which
/// connections to let go, and the center does it.
struct AgentQuestionQueue: Equatable {
    private(set) var requests: [AgentQuestionRequest] = []

    var waiting: [AgentQuestionRequest] { requests.filter { $0.state == .waiting } }

    /// Adds a question. Two in one session can't be told apart by the events
    /// that end them, so both are let go and the normal prompts carry on.
    /// One asked while the Mac is locked is let go too.
    mutating func add(_ request: AgentQuestionRequest, locked: Bool = false) -> [Int] {
        guard !locked else { return [request.id] }
        let twins = requests.filter { $0.sessionID == request.sessionID && !$0.state.isOutcome }.map(\.id)
        requests.removeAll { $0.sessionID == request.sessionID }
        guard twins.isEmpty else { return twins + [request.id] }
        requests.append(request)
        requests.sort { ($0.time, $0.id) < ($1.time, $1.id) }
        return []
    }

    /// Lets go of what a later event shows to be over: Claude Code leaves
    /// the hook waiting when its own prompt is answered.
    mutating func apply(_ event: AgentHookEvent) -> [Int] {
        guard let index = requests.firstIndex(where: { $0.sessionID == event.sessionID && !$0.state.isOutcome }),
              event.time > requests[index].time else { return [] }
        let answered = event.toolName == AgentQuestionRequest.tool
        switch event.kind {
        case .postToolUse, .postToolUseFailure: guard event.agentID == nil, answered || event.isInterrupt else { return [] }
        // A subagent working beside the question says nothing about it.
        case .preToolUse: guard event.agentID == nil, requests[index].state == .waiting else { return [] }
        case .sessionStart, .userPromptSubmit, .stop, .stopFailure, .sessionEnd: break
        default: return []
        }
        let id = requests[index].id
        if case .sending(let answers, _) = requests[index].state {
            let known = event.kind == .postToolUse && answered ? event.answers : [:]
            requests[index].state = known.map { $0 == answers ? .answered : .tooLate } ?? .unconfirmed
        } else {
            requests.remove(at: index)
        }
        return [id]
    }

    /// The connection is over: at once a question nobody can answer here any
    /// more, unless Claude Code was just handed the answer.
    mutating func closed(_ id: Int, delivered: Bool) {
        guard !delivered, let index = requests.firstIndex(where: { $0.id == id }), !requests[index].state.isOutcome else { return }
        if requests[index].state == .waiting { requests.remove(at: index) } else { requests[index].state = .tooLate }
    }

    /// Lets go of questions past the limit or whose Claude Code is gone.
    mutating func prune(now: Date, alive: (Int32) -> Bool) -> [Int] {
        let over = requests.filter {
            now.timeIntervalSince($0.time) >= AgentQuestionRequest.limit || $0.pid.map { !alive($0) } ?? false
        }.map(\.id)
        requests.removeAll { over.contains($0.id) }
        return over
    }

    /// The answer to hand over, once every question has one.
    mutating func send(_ id: Int, now: Date) -> Data? {
        guard let index = requests.firstIndex(where: { $0.id == id }), requests[index].state == .waiting,
              let answers = requests[index].answers, let reply = requests[index].reply(answers) else { return nil }
        requests[index].state = .sending(answers, since: now)
        return reply
    }

    /// Says so when Claude Code took too long to report the answer it took.
    mutating func confirmationPassed(_ id: Int, now: Date) {
        guard let index = requests.firstIndex(where: { $0.id == id }), case .sending(_, let since) = requests[index].state,
              now.timeIntervalSince(since) >= AgentQuestionRequest.confirmation else { return }
        requests[index].state = .unconfirmed
    }

    mutating func update(_ id: Int, _ change: (inout AgentQuestionRequest) -> Void) {
        guard let index = requests.firstIndex(where: { $0.id == id }), requests[index].state == .waiting else { return }
        change(&requests[index])
    }

    mutating func remove(_ id: Int) { requests.removeAll { $0.id == id } }

    mutating func removeAll() -> [Int] {
        defer { requests = [] }
        return requests.map(\.id)
    }
}
