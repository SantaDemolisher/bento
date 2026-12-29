// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import Foundation

/// Ready to Check: every checkout agents left uncommitted or unpushed work
/// in. Git runs only when the list is opened, for the checkouts it shows, and
/// when a session finishes, for that session's checkout.
final class ReviewQueue: ObservableObject {
    static let shared = ReviewQueue()

    @Published private(set) var list = ReviewCheckoutList()
    @Published private(set) var results: [String: ReviewResult] = [:]
    @Published private(set) var needsGit = false
    /// How many checkouts are being read now; nil while none are.
    @Published private(set) var checking: Int?
    /// Checkouts not read yet, since macOS could ask about them.
    @Published private(set) var skipped = 0
    @Published var expanded = false
    @Published private(set) var showsOlder = false
    @Published private var working: Set<String> = []
    /// The session to go back to in each checkout.
    @Published private var sessionIDs: [String: String] = [:]

    private var sessions: [String: ReviewSession] = [:]
    private var rowsSubscription: AnyCancellable?
    private var lastCheck = Date.distantPast
    private var waiting: [() -> Void] = []
    private var loaded = false
    private let io = DispatchQueue(label: "com.sachinmitra.bento.review-queue", qos: .userInitiated)
    private let checks: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Costs nothing until a session shows up.
    func start() {
        guard rowsSubscription == nil else { return }
        rowsSubscription = AgentSessionCenter.shared.$rows
            .map(ReviewSession.sessions)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.follow($0) }
    }

    // MARK: What shows

    func rows(now: Date = Date()) -> [ReviewRow] {
        ReviewRow.rows(shown(now), results: results, working: working, sessions: sessionIDs)
    }

    private func shown(_ now: Date) -> [ReviewCheckout] {
        let providers = NotchAgentSupport.providers()
        return list.recent(now: now, providers: providers)
            + (showsOlder ? list.recent(now: now, providers: providers, older: true) : [])
    }

    var olderCount: Int {
        showsOlder ? 0 : list.recent(now: Date(), providers: NotchAgentSupport.providers(), older: true).count
    }

    var card: ReviewCardContent {
        ReviewCardContent(all: rows(), skipped: skipped, older: olderCount, expanded: expanded, showsOlder: showsOlder,
                          checking: checking, needsGit: needsGit)
    }

    // MARK: Checking

    /// Reads the checkouts shown. `asked` is for a click or a command, not
    /// for the island opening, which a passing pointer can do; only then may
    /// macOS ask about a folder. `then` runs on the main thread once the list
    /// is current.
    func open(asked: Bool = false, older: Bool = false, then: (() -> Void)? = nil) {
        guard NotchAgentSupport.reviewShows() else { then?(); return }
        load()
        if older { showsOlder = true }
        if checking != nil {
            // What the person asked for during a check is read after it.
            waiting.append { [weak self] in asked ? self?.open(asked: true, then: then) : then?() }
            return
        }
        // Opening the island again within 30 seconds shows what was just read.
        guard asked || Date().timeIntervalSince(lastCheck) > 30 else { then?(); return }
        if let then { waiting.append(then) }
        checking = 0
        let now = Date()
        let roots = AgentLogRoot.all(claudeProfile: AgentUsageService.shared.claudeProfile,
                                     providers: ReviewLogs.providers.intersection(NotchAgentSupport.providers()))
        let sweptRoots = Set(roots.map(\.url.path))
        let horizon = list.horizon(for: sweptRoots, now: now)
        let saved = list.checkouts.map(\.root)
        io.async { [weak self] in
            let git = ReviewGit.locate()
            let found = ReviewLogs.checkouts(roots, since: horizon)
            // Looked at here, since a share that stopped answering blocks.
            let missing = Set((saved + found.map(\.root)).filter { !FileManager.default.fileExists(atPath: $0) })
            let asking = Set((saved + found.map(\.root)).filter { !missing.contains($0) && ReviewCheckout.asksPermission($0) })
            let gone = missing.filter { !ReviewCheckout.isUnplugged($0) }
            DispatchQueue.main.async {
                guard let self else { return }
                found.forEach { self.list.note($0.root, agent: $0.provider, at: $0.seen) }
                // A log can still be written while it is looked through.
                self.list.swept = now.addingTimeInterval(-60)
                self.list.sweptRoots = sweptRoots
                self.list.prune(now: now, gone: gone)
                self.save()
                self.needsGit = git == nil
                missing.forEach { self.results[$0] = nil }
                let wanted = self.shown(now).filter { !missing.contains($0.root) }
                let readable = wanted.filter { $0.mayBeRead(asked: asked, asking: asking) }.map(\.root)
                self.skipped = wanted.filter { !readable.contains($0.root) && self.results[$0.root] == nil }.count
                self.check(readable, asking: asking, git: git)
            }
        }
    }

    private func check(_ roots: [String], asking: Set<String>, git: String?) {
        guard let git, !roots.isEmpty else { return finishCheck([:], asking: []) }
        checking = roots.count
        let lock = NSLock()
        var read: [String: ReviewResult] = [:]
        for root in roots {
            checks.addOperation {
                let result = ReviewGit(path: git).check(root)
                lock.withLock { read[root] = result }
            }
        }
        checks.addBarrierBlock { [weak self] in
            var read = lock.withLock { read }
            ReviewResult.markCovered(&read, independent: ReviewGit(path: git).independent)
            let marked = read
            DispatchQueue.main.async { self?.finishCheck(marked, asking: asking) }
        }
    }

    private func finishCheck(_ read: [String: ReviewResult], asking: Set<String>) {
        for root in asking { if let result = read[root] { list.set(\.allowed, to: result.problem == nil, root: root) } }
        if !asking.isEmpty { save() }
        lastCheck = Date()
        results.merge(read) { _, new in new }
        checking = nil
        let done = waiting
        waiting = []
        done.forEach { $0() }
    }

    // MARK: Sessions

    private func follow(_ next: [String: ReviewSession]) {
        let finished = ReviewSession.finished(sessions, next)
        sessions = next
        guard NotchAgentSupport.reviewShows() else {
            // Off keeps nothing but the folders the person chose to ignore.
            if !(results.isEmpty && working.isEmpty && sessionIDs.isEmpty) { (results, working, sessionIDs) = ([:], [], [:]) }
            lastCheck = .distantPast
            load()
            let ignored = list.ignored
            if list != ignored { list = ignored; save() }
            return
        }
        load()
        io.async { [weak self] in
            func root(_ session: ReviewSession) -> String? {
                (session.isLog ? ReviewLogs.folder(logPath: session.path, provider: session.provider) : session.path)
                    .flatMap { ReviewCheckout.root(of: $0) }
            }
            let places = next.values.compactMap { session in root(session).map { ($0, session) } }
            let ended = finished.compactMap { session in root(session).map { ($0, session.provider) } }
            let git = ended.isEmpty ? nil : ReviewGit.locate()
            DispatchQueue.main.async {
                guard let self, self.sessions == next else {
                    self?.note(ended, git: git)
                    return
                }
                let working = Set(places.filter(\.1.active).map(\.0))
                if self.working != working { self.working = working }
                let ids = Dictionary(places.compactMap { place in place.1.sessionID.map { (place.0, $0) } },
                                     uniquingKeysWith: { first, _ in first })
                if self.sessionIDs != ids { self.sessionIDs = ids }
                self.note(places.filter(\.1.active).map { ($0.0, $0.1.provider) }, git: nil)
                self.note(ended, git: git)
            }
        }
    }

    /// Remembers checkouts agents are in, and reads them when `git` is given.
    private func note(_ places: [(String, AgentProvider)], git: String?) {
        guard !places.isEmpty, NotchAgentSupport.reviewShows() else { return }
        places.forEach { list.note($0.0, agent: $0.1, at: Date()) }
        save()
        guard let git else { return }
        let ignored = Set(list.checkouts.filter(\.ignored).map(\.root))
        for root in Set(places.map(\.0)) where !ignored.contains(root) {
            checks.addOperation { [weak self] in
                guard !ReviewCheckout.asksPermission(root) else { return }
                let result = ReviewGit(path: git).check(root)
                DispatchQueue.main.async { self?.results[root] = result }
            }
        }
    }

    /// Back to the short list, so the next opening reads only recent work.
    func collapse() {
        if expanded { expanded = false }
        if showsOlder { showsOlder = false }
    }

    // MARK: Choices

    func setIgnored(_ ignored: Bool, root: String) {
        load()
        list.set(\.ignored, to: ignored, root: root)
        save()
    }

    /// What a row offers, for its buttons, its menu and the launcher.
    struct Action: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let run: () -> Void
    }

    func actions(_ row: ReviewRow) -> [Action] {
        let text = ReviewQueueStrings.language(L10n.shared.language)
        var actions: [Action] = []
        if let editor = ReviewApps.editor {
            actions.append(Action(id: "editor", title: text.openIn(editor.name), symbol: "chevron.left.forwardslash.chevron.right") {
                AgentSessionJumper.perform([.openFolder(path: row.root, bundleID: editor.id)])
            })
        }
        if let terminal = ReviewApps.terminal {
            actions.append(Action(id: "terminal", title: text.openTerminal, symbol: "terminal") {
                AgentSessionJumper.perform([.openFolder(path: row.root, bundleID: terminal.id)])
            })
        }
        if let session = row.sessionID {
            actions.append(Action(id: "session", title: text.session, symbol: "arrow.up.forward.app") {
                AgentSessionCenter.shared.jump(sessionID: session)
            })
        }
        actions.append(Action(id: "finder", title: text.finder, symbol: "folder") {
            AgentSessionJumper.perform([.revealInFinder(path: row.root)])
        })
        actions.append(Action(id: "ignore", title: text.ignore, symbol: "eye.slash") { self.setIgnored(true, root: row.root) })
        return actions
    }

    /// A click on a row: the editor, else the terminal, else Finder.
    func openFirst(_ row: ReviewRow) {
        actions(row).first { $0.id != "session" }?.run()
    }

    // MARK: Saving

    /// In Bento's private folder, not preferences, so a settings backup never
    /// carries the names of the person's projects.
    private static var file: URL? {
        PrivateFileStore.containerURL?.appendingPathComponent("ReviewQueue", isDirectory: true)
            .appendingPathComponent("checkouts.json")
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        guard let data = Self.file.flatMap({ try? Data(contentsOf: $0) }),
              let saved = try? JSONDecoder().decode(ReviewCheckoutList.self, from: data) else { return }
        list = saved
    }

    private func save() {
        let list = list
        io.async {
            guard let file = Self.file, let data = try? JSONEncoder().encode(list),
                  PrivateFileStore.createDirectory(at: file.deletingLastPathComponent()) else { return }
            PrivateFileStore.write(data, to: file)
        }
    }
}

/// The editor and terminal a checkout opens in: one already running, else
/// the first installed.
enum ReviewApps {
    static let editors = [AgentSessionHost.cursorID, "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium",
                          AgentSessionHost.zedID, "dev.zed.Zed-Preview", "com.exafunction.windsurf", "com.sublimetext.4",
                          "com.panic.Nova"]
    static let terminals = [AgentSessionHost.iTermID, "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
                            AgentSessionHost.terminalID]

    static var editor: (id: String, name: String)? { pick(editors) }
    static var terminal: (id: String, name: String)? { pick(terminals) }

    private static func pick(_ ids: [String]) -> (id: String, name: String)? {
        let running = ids.first { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        return ([running].compactMap { $0 } + ids).lazy.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
                (id, FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: ""))
            }
        }.first
    }
}
