// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import Foundation

/// What the closed island shows about sessions: which agents work, how many
/// sessions run, and how many wait on the person.
struct AgentSessionStrip: Equatable {
    var providers: [AgentProvider] = []
    /// One mark per agent and app pair still at work, as the strip draws them.
    var marks: [AgentMarkSource] = []
    var sessions = 0
    var needsYou = 0
    /// The earliest running turn, for the elapsed reading.
    var earliest: Date?

    var isEmpty: Bool { sessions == 0 }

    init() {}

    init(rows: [AgentSessionRow]) {
        let active = rows.filter { $0.group != .finished }
        providers = AgentProvider.allCases.filter { provider in active.contains { $0.provider == provider } }
        marks = AgentMarkSource.distinct(active.map(\.markSource))
        sessions = active.count
        needsYou = active.filter { $0.group == .needsYou }.count
        earliest = active.filter { $0.group == .working }.map(\.since).min()
    }
}

/// The person's alert choices, read once per change.
struct AgentSessionAlertPreferences: Equatable {
    var permission = true
    var input = true
    var failed = true
    /// Nil while finish alerts are off.
    var finishMinimum: TimeInterval? = NotchAgentSupport.defaultFinishMinimum
    var sound = false
    var muted: Set<String> = []

    static func current(in defaults: UserDefaults = .standard) -> AgentSessionAlertPreferences {
        AgentSessionAlertPreferences(
            permission: defaults.object(forKey: DefaultsKey.agentSessionsAlertPermission) as? Bool ?? true,
            input: defaults.object(forKey: DefaultsKey.agentSessionsAlertInput) as? Bool ?? true,
            failed: defaults.object(forKey: DefaultsKey.agentSessionsAlertFailed) as? Bool ?? true,
            finishMinimum: NotchAgentSupport.finishMinimum(in: defaults),
            sound: defaults.bool(forKey: DefaultsKey.agentSessionsSound),
            muted: Set(defaults.stringArray(forKey: DefaultsKey.agentSessionsMuted) ?? []))
    }

    func isMuted(_ session: AgentSession) -> Bool {
        if let path = session.projectPath, muted.contains(path) { return true }
        return muted.contains(session.project)
    }

    /// Whether a change earns an island alert; a sound plays only for waits.
    func alerts(_ change: AgentSessionChange) -> Bool {
        guard !isMuted(change.session) else { return false }
        switch change {
        case .needsPermission: return permission
        case .needsInput: return input
        case .failed: return failed
        case .finished(_, let duration):
            guard let finishMinimum else { return false }
            return duration >= finishMinimum
        }
    }

    func playsSound(_ change: AgentSessionChange) -> Bool {
        guard sound, alerts(change) else { return false }
        switch change {
        case .needsPermission, .needsInput: return true
        case .finished, .failed: return false
        }
    }
}

/// Every agent session the island lists: Claude Code sessions from their
/// hooks once installed, and every agent's live turns from its logs. Runs
/// while the AI section does; the hook socket only while hooks are installed.
final class AgentSessionCenter: ObservableObject {
    static let shared = AgentSessionCenter()

    @Published private(set) var rows: [AgentSessionRow] = []
    @Published private(set) var strip = AgentSessionStrip()
    /// Bento: agents-awake. The turns the Keep Awake rule stays up for.
    @Published private(set) var working: [AgentWork] = []
    /// Whether Bento is taking hook events now.
    @Published private(set) var listening = false
    @Published private(set) var hookStatus: AgentHookInstaller.Status = .notInstalled
    /// Questions the person can answer from the island.
    @Published private(set) var questions = AgentQuestionQueue()
    /// The question the island shows; the oldest unless another was chosen.
    @Published private var chosenQuestion: Int?

    /// Alerts the island shows; the center has already applied the choices.
    let alerts = PassthroughSubject<AgentSessionChange, Never>()

    private var tracker = AgentSessionTracker()
    private var server: AgentHookServer?
    private var holding = false
    private var timer: Timer?
    private var usage: AnyCancellable?
    private var live: [AgentLiveSession] = []
    private var delegated: Set<String> = []
    /// The app each log names at its start, by path, read once per log.
    private var logApps: [String: AgentSourceApp] = [:]
    private var logAppsRead: Set<String> = []
    private var running = false
    private let io = DispatchQueue(label: "com.sachinmitra.bento.agent-sessions", qos: .utility)
    /// Spooled events older than this describe sessions long gone.
    private static let spoolHorizon: TimeInterval = 6 * 3600
    private static let tick: TimeInterval = 5

    private init() {}

    var paths: AgentHookPaths? { AgentHookPaths.standard }

    func syncWithPreferences() {
        let wanted = NotchAgentSupport.monitorsUsage()
        if wanted && !running {
            running = true
            usage = AgentUsageService.shared.$snapshot
                .map(\.live)
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] in
                    self?.live = $0
                    self?.rebuild()
                }
        } else if !wanted && running {
            running = false
            usage = nil
            live = []
            stopListening()
            tracker = AgentSessionTracker()
            rebuild()
            return
        }
        guard running else { return }
        refreshHookStatus()
        rebuild()
    }

    /// Reads whether the hooks are in Claude Code's settings and listens to
    /// match. Called at start and after Install or Remove.
    func refreshHookStatus() {
        guard let paths else { return }
        let answers = UserDefaults.standard.bool(forKey: DefaultsKey.agentSessionsAnswer)
        let status = AgentHookInstaller(paths: paths, answers: answers).status()
        if hookStatus != status { hookStatus = status }
        let listens = running && NotchAgentSupport.providers().contains(.claude) && status != .notInstalled
        if listens { startListening(paths) } else { stopListening() }
        holdQuestions(listens && NotchAgentSupport.answersQuestions() && status == .installed)
    }

    private func startListening(_ paths: AgentHookPaths) {
        guard server == nil else { return }
        // Keep the copied helper current with this build of Bento.
        AgentHookInstaller(paths: paths).refreshHelper()
        let server = AgentHookServer(paths: paths) { [weak self] line in
            guard let event = AgentHookEvent.parse(line) else { return }
            DispatchQueue.main.async { self?.apply(event) }
        }
        server.onQuestion = { [weak self] line, id in
            guard let request = AgentQuestionRequest(line: line, id: id) else { return false }
            DispatchQueue.main.async { self?.ask(request) }
            return true
        }
        server.onClosed = { [weak self] id, delivered in
            DispatchQueue.main.async { self?.questionClosed(id, delivered: delivered) }
        }
        guard server.start() else { return }
        self.server = server
        listening = true
        io.async { [weak self] in
            let horizon = Date().addingTimeInterval(-Self.spoolHorizon)
            let events = AgentHookServer.drainSpool(paths).compactMap { AgentHookEvent.parse($0) }
                .filter { $0.time > horizon }.sorted { $0.time < $1.time }
            guard !events.isEmpty else { return }
            DispatchQueue.main.async {
                // Old news makes no alert; only where each session stands now.
                guard let self, self.running else { return }
                events.forEach { self.release(self.questions.apply($0)) }
                self.tracker.replay(events, now: Date(), alive: Self.processIsAlive)
                self.rebuild()
                self.scheduleTimer()
            }
        }
    }

    private func stopListening() {
        holdQuestions(false)
        server?.stop()
        server = nil
        if listening { listening = false }
    }

    // MARK: Events

    private func apply(_ event: AgentHookEvent) {
        guard running else { return }
        release(questions.apply(event))
        let change = tracker.apply(event)
        rebuild()
        scheduleTimer()
        guard let change else { return }
        let preferences = AgentSessionAlertPreferences.current()
        guard preferences.alerts(change) else { return }
        if NotchAgentSupport.showsUsage(), preferences.playsSound(change) { NSSound(named: "Glass")?.play() }
        alerts.send(change)
    }

    private func scheduleTimer() {
        guard timer == nil, !tracker.sessions.isEmpty else { return }
        let timer = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in self?.tickTimer() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tickTimer() {
        let now = Date()
        release(questions.prune(now: now, alive: Self.processIsAlive))
        tracker.prune(now: now, alive: Self.processIsAlive)
        for session in tracker.quietSessions(now: now) {
            guard let path = session.transcriptPath else { continue }
            tracker.noteQuietCheck(session.id, at: now, interrupted: false)
            io.async { [weak self] in
                // An older note is from a turn a subagent's request outlived.
                let since = session.phase.needsYou ? session.phaseSince : nil
                let interrupted = AgentTranscriptTail.read(path)
                    .map { AgentTranscriptTail.endsInterrupted($0, after: since) } ?? false
                guard interrupted else { return }
                DispatchQueue.main.async {
                    // Anything heard since is newer than what was read.
                    guard self?.tracker.sessions[session.id]?.lastEvent == session.lastEvent else { return }
                    self?.tracker.noteQuietCheck(session.id, at: Date(), interrupted: true)
                    self?.rebuild()
                }
            }
        }
        rebuild(now: now)
        if tracker.sessions.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Reads, off the main thread, which app wrote each new log: the live
    /// turns' logs, and the transcripts of hook sessions whose context named
    /// no app. Rebuilds once a log names one.
    private func readLogApps() {
        var wanted: [(path: String, provider: AgentProvider)] = live
            .filter { $0.provider == .claude || $0.provider == .codex }
            .map { ($0.id, $0.provider) }
        for session in tracker.sessions.values where session.app == nil {
            if let path = session.transcriptPath { wanted.append((path, session.provider)) }
        }
        let fresh = wanted.filter { !logAppsRead.contains($0.path) }
        guard !fresh.isEmpty else { return }
        if logAppsRead.count > 2000 {
            logAppsRead.removeAll()
            logApps.removeAll()
        }
        fresh.forEach { logAppsRead.insert($0.path) }
        io.async { [weak self] in
            let found = fresh.compactMap { log in
                AgentSourceApp.read(logPath: log.path, provider: log.provider).map { (log.path, $0) }
            }
            guard !found.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                found.forEach { self.logApps[$0.0] = $0.1 }
                self.rebuild()
            }
        }
    }

    static func processIsAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    private func rebuild(now: Date = Date()) {
        let shown = Set(NotchAgentSupport.providers())
        let muted = Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.agentSessionsMuted) ?? [])
        readLogApps()
        let next = AgentSessionList.rows(sessions: Array(tracker.sessions.values), live: live, now: now, muted: muted,
                                         apps: logApps)
            .filter { shown.contains($0.provider) }
        if rows != next { rows = next }
        let nextWork = KeepAwakeAgents.working(rows: next, sessions: Array(tracker.sessions.values), live: live)
        if working != nextWork { working = nextWork }
        let nextStrip = AgentSessionStrip(rows: next)
        if strip != nextStrip { strip = nextStrip }
        let children = Set(tracker.sessions.values.filter(\.isDelegate).map(\.id))
        if children != delegated {
            delegated = children
            AgentUsageService.shared.setDelegatedSessions(children)
        }
    }

    // MARK: Questions

    /// The question on screen, and its place among those still waiting.
    var shownQuestion: AgentQuestionRequest? {
        questions.requests.first { $0.id == chosenQuestion } ?? questions.requests.first
    }

    /// Says when the card's size may have changed; typing does not.
    var questionLayout: AnyPublisher<Void, Never> {
        $questions.combineLatest($chosenQuestion)
            .map { queue, chosen in
                let shown = queue.requests.first { $0.id == chosen } ?? queue.requests.first
                return [shown?.id ?? 0, shown?.step ?? 0, shown?.state.isOutcome == true ? 1 : 0]
            }
            .removeDuplicates().dropFirst().map { _ in }.eraseToAnyPublisher()
    }

    /// The rows beside the question's card, which stands for its session.
    var pageRows: [AgentSessionRow] {
        guard let shown = shownQuestion else { return rows }
        return rows.filter { $0.sessionID != shown.sessionID }
    }

    private func holdQuestions(_ holds: Bool) {
        holding = holds
        server?.setHolds(holds)
        if !holds { releaseQuestions() }
    }

    /// What was asked is not kept once held no more, or while the Mac is locked.
    func releaseQuestions() {
        guard !questions.requests.isEmpty else { return }
        release(questions.removeAll())
    }

    private func release(_ ids: [Int]) {
        guard !ids.isEmpty else { return }
        server?.release(ids)
        ids.forEach(clearOutcome)
    }

    private func ask(_ request: AgentQuestionRequest) {
        // Turned off, or the socket closed, since the hook was held.
        guard holding else { server?.release([request.id]); return }
        let locked = KeepAwakeAutomationSupport.isScreenLocked(sessionDictionary: CGSessionCopyCurrentDictionary() as? [String: Any])
        release(questions.add(request, locked: locked))
    }

    private func questionClosed(_ id: Int, delivered: Bool) {
        questions.closed(id, delivered: delivered)
        clearOutcome(id)
        guard delivered else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + AgentQuestionRequest.confirmation) { [weak self] in
            self?.questions.confirmationPassed(id, now: Date())
            self?.clearOutcome(id)
        }
    }

    /// How a question ended shows for a moment, then its card goes.
    private func clearOutcome(_ id: Int) {
        guard questions.requests.contains(where: { $0.id == id && $0.state.isOutcome }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.questions.remove(id) }
    }

    func updateQuestion(_ id: Int, _ change: (inout AgentQuestionRequest) -> Void) { questions.update(id, change) }

    func sendAnswer(_ id: Int) {
        guard let reply = questions.send(id, now: Date()) else { return }
        chosenQuestion = id
        guard let server else { questionClosed(id, delivered: false); return }
        server.answer(id, with: reply)
    }

    /// Brings one question forward: the next after `id`, or a session's own.
    func showQuestion(after id: Int) {
        let ids = questions.waiting.map(\.id)
        guard let index = ids.firstIndex(of: id) else { return }
        chosenQuestion = ids[(index + 1) % ids.count]
    }

    func showQuestion(sessionID: String?) -> Bool {
        guard let request = questions.waiting.first(where: { sessionID == nil || $0.sessionID == sessionID }) else { return false }
        chosenQuestion = request.id
        return true
    }

    // MARK: Actions

    func session(_ id: String?) -> AgentSession? { id.flatMap { tracker.sessions[$0] } }

    func dismiss(_ row: AgentSessionRow) {
        guard row.canDismiss, let id = row.sessionID else { return }
        tracker.dismiss(id)
        rebuild()
    }

    /// The AI page's agents: those the logs found, then any only a listed
    /// session shows, finished ones included. The page and the island's
    /// sizing both use this.
    func pageProviders(_ found: [AgentProvider]) -> [AgentProvider] {
        found + AgentProvider.allCases.filter { provider in
            !found.contains(provider) && rows.contains { $0.provider == provider }
        }
    }

    /// Redraws the rows after a choice that changes them, like unmuting.
    func refreshRows() { rebuild() }

    func setMuted(_ muted: Bool, row: AgentSessionRow) {
        let key = row.projectPath ?? row.project
        var list = UserDefaults.standard.stringArray(forKey: DefaultsKey.agentSessionsMuted) ?? []
        list.removeAll { $0 == key || $0 == row.project }
        if muted { list.append(key) }
        UserDefaults.standard.set(list, forKey: DefaultsKey.agentSessionsMuted)
        rebuild()
    }

    func jump(_ row: AgentSessionRow) {
        AgentSessionJumper.jump(session: session(row.sessionID), row: row)
    }

    /// An alert's click: to the session's question when it can be answered
    /// here, else to the session.
    func jump(sessionID: String) {
        if showQuestion(sessionID: sessionID) { NotchService.shared.open(.agents) } else { leave(for: sessionID) }
    }

    func leave(for sessionID: String) {
        guard let row = rows.first(where: { $0.sessionID == sessionID }) else {
            if let session = session(sessionID) {
                AgentSessionJumper.jump(session: session, row: nil)
            }
            return
        }
        jump(row)
    }

    /// Whether a finish the logs noticed is one a hook already reported, so
    /// the island says it once: a hook session in that project whose turn
    /// just ended. A finish no hook saw still alerts from the logs.
    func coversLogFinish(project: String, now: Date = Date()) -> Bool {
        guard listening else { return false }
        return tracker.sessions.values.contains { session in
            // The logs name a session by its folder, hooks by its checkout.
            let folder = session.cwd.map(AgentLogParser.projectName)
            return (session.project == project || folder == project)
                && session.lastOutcome.map { now.timeIntervalSince($0) < 2 * 60 } == true
        }
    }
}
