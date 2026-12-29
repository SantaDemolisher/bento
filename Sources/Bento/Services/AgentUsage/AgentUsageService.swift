// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import CoreGraphics
import Foundation
import Network

/// Reads agent usage from local session logs and OpenCode's database while the AI section is on,
/// plus the plan limits the Claude app saves. Only counters are kept, in memory and the app's
/// private folder; nothing is copied or sent. Reading runs on a private queue that never waits
/// for the main thread.
final class AgentUsageService: ObservableObject {
    static let shared = AgentUsageService()

    @Published private(set) var snapshot = AgentUsageSnapshot()
    /// When the Claude app last saved the plan's limits; nil when it never has.
    @Published private(set) var claudeAppChecked: Date?
    @Published private(set) var claudeAccountChecking = false
    @Published private(set) var claudeAccountFailure: AgentClaudeServer.Failure?
    @Published private(set) var claudeProfile = ClaudeAccountProfile()
    @Published private(set) var claudeAccountIdentity: ClaudeAccountProfile.Identity?
    /// The day of the price list in use.
    @Published private(set) var pricesUpdated: Date?
    let events = PassthroughSubject<AgentUsageEvent, Never>()

    /// The history the island can show: thirteen weeks for the activity map.
    static let horizon = AgentUsageSnapshot.historyDuration
    private static let tick: TimeInterval = 30
    /// Some agents keep their log open, so file events arrive late: recent logs are polled instead.
    private static let poll: TimeInterval = 2
    private static let pollWindow: TimeInterval = 30 * 60
    /// Coalesce a live log's bursts into one history and display update.
    private static let publishDelay: TimeInterval = 1
    /// How often progress is saved while agents write, besides on quit. A save rewrites the whole
    /// file, tens of megabytes, and after a crash the logs written since are only read again.
    private static let saveInterval: TimeInterval = 4 * 3600

    private let queue = DispatchQueue(label: "com.sachinmitra.bento.agent-usage", qos: .utility, autoreleaseFrequency: .workItem)
    private let home = FileManager.default.homeDirectoryForCurrentUser

    /// Lets a stop end a first read that is still going on the queue.
    private final class Cancellation {
        private let lock = NSLock()
        private var cancelled = false
        var isCancelled: Bool { lock.withLock { cancelled } }
        func cancel() { lock.withLock { cancelled = true } }
    }

    // Main thread.
    private var running = false
    /// Reading waits while the island is away; what was read stays.
    private var paused = false
    private var session = 0
    private var cancellation = Cancellation()
    private var timer: Timer?
    private var providers: [AgentProvider] = []
    private var pricesInFlight = false
    private var pricesAttempted = Date.distantPast
    private var pricesFailed = false
    /// When the list on disk was downloaded; nil until the queue has looked.
    private var pricesSaved: Date?
    private let claudeAccountQueue = DispatchQueue(label: "com.sachinmitra.bento.claude-limits", qos: .utility)
    private var claudeAccountRequest: AgentClaudeServer.Request?
    private var claudeAccountAttempted = Date.distantPast
    /// Unanswered Claude Code checks in a row, reset once the Mac is back online.
    private var claudeAccountUnreachable = 0
    /// The last answer in full. The snapshot drops a window once it resets.
    private var claudeReading: AgentLimits?
    /// The last answer showed more use than the one before, here or elsewhere.
    private var claudeRising = false
    /// Whether the Mac has a network, as the reading queue last heard.
    private var online = true
    /// The AI page is on the island, which asks Claude Code more often.
    private var pageVisible = false
    private var dashboardVisible = false
    /// The menu bar item shows Claude's reading, which is no page being looked at.
    private var dashboardPinned = false

    // Confined to `queue`.
    private var readerSession = -1
    private var readerCancellation: Cancellation?
    private var enabled: Set<AgentProvider> = []
    private var store = AgentUsageStore()
    private var cursors: [String: AgentLogCursor] = [:]
    private var watcher: AgentLogWatcher?
    private var watchedRoots: [AgentLogRoot] = []
    private var poller: DispatchSourceTimer?
    private var polling = false
    private var network: NWPathMonitor?
    /// When the Mac lost its network, with the uptime then; nil while online.
    private var offlineSince: (date: Date, uptime: TimeInterval)?
    private var publishScheduled = false
    /// The last snapshot handed over, to tell when time alone changes it.
    private var published = AgentUsageSnapshot()
    private var claudePlan: AgentPlan?
    /// The organization Claude Code signs in to, when its profile says.
    private var claudeOrganization: String?
    private var claudeIdentity: ClaudeAccountProfile.Identity?
    private var readerClaudeProfile = ClaudeAccountProfile()
    private var claudeProfileModified: Date?
    private var claudeAppModified: Date?
    private var claudeAppSamples: [AgentClaudeAppUsage.Sample] = []
    private var claudeAccountLimits: AgentLimits?
    private var shippedPrices: AgentPriceList?
    private var previousLimits: [AgentProvider: AgentLimits] = [:]
    /// Warned windows, each waiting for its renewal.
    private var warned: [String: (provider: AgentProvider, window: AgentLimitWindow)] = [:]
    private var budgetDay: Date?
    private var lastRootCheck = Date.distantPast
    /// Tells whether reading moved on since progress was last saved; nil forces the first save.
    private var savedMark: Int?
    private var lastSave = Date.distantPast
    // Bento: agent-sessions. Claude Code sessions another app delegated, by
    // session id: their turns belong to the thread that started them.
    private var delegatedSessions: Set<String> = []
    // Bento: limit-forecast
    private var limitHistory = AgentLimitHistory()
    private var limitHistorySaved = Date.distantPast

    private init() {}

    func syncWithPreferences() {
        CodexProfileLimitsService.shared.synchronize()
        guard NotchAgentSupport.monitorsUsage() else { stop(); return }
        let wanted = NotchAgentSupport.providers()
        guard !wanted.isEmpty else { stop(keepingProgress: false); return }
        let profile = ClaudeAccountProfile.selected()
        let showingPage = pageVisible
        // Agents still on keep their history; another Claude profile has other logs. Codex accounts keep their checks.
        if running, wanted != providers || profile != claudeProfile {
            stop(keepingProgress: profile == claudeProfile, pausingAccounts: false)
        }
        if claudeProfile != profile { claudeProfile = profile }
        pageVisible = showingPage
        if !running {
            running = true
            session += 1
            cancellation = Cancellation()
            providers = wanted
            queue.async { [self] in limitHistory = .load(for: Set(wanted)) } // Bento: limit-forecast
            start(session: session, providers: Set(wanted), cancellation: cancellation, claudeProfile: profile)
        } else if paused {
            resume()
        }
        syncPrices()
        refreshClaudeLimits()
    }

    /// Stops reading while the island is away and keeps what was read.
    func pause() {
        CodexProfileLimitsService.shared.pause()
        // A page torn down with the island never reports leaving.
        pageVisible = false
        guard running, !paused else { return }
        paused = true
        cancelClaudeLimits()
        timer?.invalidate()
        timer = nil
        queue.async { [self] in
            poller?.cancel()
            poller = nil
            watcher?.stop()
            saveIfDue()
        }
    }

    func pauseForNotch() {
        if NotchAgentSupport.monitorsBehindIsland() {
            pageDidDisappear()
            CodexProfileLimitsService.shared.pageDidDisappear()
        } else {
            pause()
        }
    }

    /// Reads what the agents wrote meanwhile, from where each log stopped.
    private func resume() {
        paused = false
        startTimer()
        queue.async { [self] in
            guard readerSession >= 0 else { return }
            watch(AgentLogRoot.all(home: home, claudeProfile: readerClaudeProfile, providers: enabled))
            filesChanged([], rescan: true)
            startPolling()
            // Time went by meanwhile: a window or the day may have moved on.
            schedulePublish()
        }
    }

    func stop(keepingProgress keeps: Bool = true, pausingAccounts: Bool = true) {
        if pausingAccounts { CodexProfileLimitsService.shared.pause() }
        pageVisible = false
        // A first read still going stops at its next chunk, so the wait below is short.
        if running { cancellation.cancel() }
        settleArchive(keeping: keeps && NotchAgentSupport.monitorsUsage())
        settleLimitHistory(keeping: keeps && NotchAgentSupport.monitorsUsage()) // Bento: limit-forecast
        guard running else { return }
        running = false
        cancelClaudeLimits()
        claudeAccountAttempted = .distantPast
        claudeAccountFailure = nil
        claudeAccountUnreachable = 0
        claudeReading = nil
        claudeRising = false
        online = true
        paused = false
        session += 1
        timer?.invalidate()
        timer = nil
        providers = []
        pricesInFlight = false
        pricesSaved = nil
        snapshot = AgentUsageSnapshot()
        claudeAppChecked = nil
        claudeAccountIdentity = nil
        queue.async { [self] in
            readerSession = -1
            readerCancellation = nil
            poller?.cancel()
            poller = nil
            watcher?.stop()
            watcher = nil
            watchedRoots = []
            network?.cancel()
            network = nil
            offlineSince = nil
            store = AgentUsageStore()
            cursors.removeAll()
            published = AgentUsageSnapshot()
            previousLimits.removeAll()
            warned.removeAll()
            budgetDay = nil
            claudePlan = nil
            claudeOrganization = nil
            claudeIdentity = nil
            claudeProfileModified = nil
            claudeAppModified = nil
            claudeAppSamples = []
            claudeAccountLimits = nil
            savedMark = nil
            lastSave = .distantPast
        }
    }

    /// Limits an agent read from the account on request, newer than its logs.
    func noteLimits(_ reading: AgentLimits) {
        guard running else { return }
        queue.async { [self] in
            guard readerSession >= 0, enabled.contains(reading.provider) else { return }
            store.updateLimits(reading)
            checkLimits()
            schedulePublish()
        }
    }

    /// Reads local fallbacks and asks Claude for fresh limits; a Settings preview is not the page.
    func pageDidAppear(preview: Bool = false) {
        if !preview { pageVisible = true }
        guard running else { return }
        refreshClaudeLimits(pageShows: true)
        queue.async { [self] in
            guard readerSession >= 0 else { return }
            readClaudePlan()
            readClaudeApp(now: Date())
            checkLimits()
            publish()
        }
    }

    func pageDidDisappear() {
        pageVisible = false
    }

    func dashboardVisibilityChanged(_ visible: Bool, pinned: Bool) {
        let shown = visible && !dashboardVisible
        dashboardVisible = visible
        dashboardPinned = pinned
        if shown { pageDidAppear(preview: true) } else if pinned { refreshClaudeLimits() }
    }

    /// Nobody can see a reading: the display sleeps or the Mac is locked.
    static var screenIsAway: Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
            || KeepAwakeAutomationSupport.isScreenLocked(sessionDictionary: CGSessionCopyCurrentDictionary() as? [String: Any])
    }
    private var screenAway: Bool { Self.screenIsAway }

    /// A deliberate retry after choosing or signing in to an account.
    func checkClaudeAccount() {
        guard running, !paused, claudeAccountRequest == nil else { return }
        claudeAccountAttempted = .distantPast
        refreshClaudeLimits(pageShows: true)
    }

    // MARK: Reading

    private func startTimer() {
        let timer = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in self?.tickTimer() }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func start(session: Int, providers: Set<AgentProvider>, cancellation: Cancellation,
                       claudeProfile: ClaudeAccountProfile = ClaudeAccountProfile()) {
        startTimer()
        queue.async { [self] in
            readerSession = session
            readerCancellation = cancellation
            enabled = providers
            readerClaudeProfile = claudeProfile
            store = AgentUsageStore()
            cursors.removeAll()
            // Prices first, so the first read is already priced.
            loadPrices()
            // Keep the loading state until all initial history has been read.
            let horizon = Date().addingTimeInterval(-Self.horizon)
            let roots = AgentLogRoot.all(home: home, claudeProfile: claudeProfile, providers: providers)
            let cursorRoot = roots.first { $0.provider == .cursor }?.url
            // Queue changes that arrive while the initial history is being read.
            watch(roots)
            let files = AgentLogReader.discover(roots, since: horizon)
            // Resumes where the last launch stopped, among the logs there now.
            if var saved = AgentUsageArchive.load() {
                // Resuming drops the logs of agents now off; what they said of the account goes here.
                saved.store.limits.removeAll { !providers.contains($0.provider) }
                if !providers.contains(.codex) { (saved.store.codexPlan, saved.store.codexPlanObserved) = (nil, .distantPast) }
                guard let resumed = AgentUsageArchive.resume(saved, logs: Set(files.map(\.path)), since: horizon, cursorRoot: cursorRoot,
                                                            shouldContinue: { !cancellation.isCancelled }) else {
                    // Stopping here keeps the last complete checkpoint on disk.
                    readerSession = -1
                    return
                }
                (store, cursors) = (resumed.store, resumed.cursors)
                // What the resume took back leaves the disk at the next save.
                if resumed.unchanged, saved.providers == providers { savedMark = progressMark }
            }
            for file in files {
                // A stop while reading leaves the rest for the next start.
                guard !cancellation.isCancelled else { return }
                read(file.path, provider: file.provider, cursorRoot: cursorRoot)
            }
            guard !cancellation.isCancelled else { return }
            let now = Date()
            // A turn left open by a crash would otherwise stay working.
            store.closeIdleTurns(now: now, after: NotchAgentSupport.idleTurn)
            closeEndedTurns(roots, atLaunch: true)
            // The account Claude Code uses picks the Claude app's readings.
            readClaudePlan()
            readClaudeApp(now: now)
            store.reportsTransitions = true
            previousLimits = store.limits
            // A budget already passed before launch is history, not news.
            let today = Calendar.autoupdatingCurrent.startOfDay(for: now)
            if let budget = NotchAgentSupport.dailyBudget(),
               store.records.lazy.filter({ $0.date >= today }).reduce(0.0, { $0 + ($1.cost ?? 0) }) >= budget {
                budgetDay = today
            }
            startPolling()
            watchNetwork()
            publish()
            saveProgress()
        }
    }

    /// Saves progress, or removes it once the section is off. Returns once the file is settled,
    /// since quitting ends the process right after. Main thread.
    private func settleArchive(keeping keeps: Bool) {
        queue.sync {
            if keeps { saveProgress() } else { AgentUsageArchive.remove() }
        }
    }

    /// Dropping what left the history rebuilds the whole store, so it waits for a save too. Runs on `queue`.
    private func saveIfDue(now: Date = Date()) {
        guard readerSession >= 0, now.timeIntervalSince(lastSave) >= Self.saveInterval else { return }
        store.dropRecords(before: now.addingTimeInterval(-Self.horizon))
        saveProgress(now: now)
    }

    /// Saves what was read, when reading moved on since the last save. Runs on `queue`.
    private func saveProgress(now: Date = Date()) {
        // Restored copies hold one shared total until replay, so their archive is kept.
        guard readerSession >= 0, !cursors.values.contains(where: \.needsUsageReplay) else { return }
        // Quiet transcripts can age out without another read.
        let horizon = now.addingTimeInterval(-AgentUsageSnapshot.historyDuration)
        for cursor in cursors.values where cursor.provider == .cursor {
            cursor.dropCursorCoverage(before: horizon)
        }
        let mark = progressMark
        lastSave = now
        guard mark != savedMark else { return }
        // A log that started over still counts its old contents, so it is not saved.
        // Nothing from OpenCode's database is saved; each launch reads it again.
        let kept = cursors.values.filter { $0.provider == .cursor || (!$0.restarted && $0.provider != .opencode) }
        let contents = AgentUsageArchive.Contents(providers: enabled, store: store.saved, cursors: kept.map(\.saved))
        if AgentUsageArchive.save(contents) { savedMark = mark }
    }

    /// Changes whenever a log is read further, replaced or let go. OpenCode is left out.
    private var progressMark: Int {
        let records = store.records.reduce(0) { $1.provider == .opencode ? $0 : $0 + 1 }
        return cursors.values.reduce(records) { mark, cursor in
            guard cursor.provider != .opencode else { return mark }
            var hasher = Hasher()
            hasher.combine(cursor.path)
            hasher.combine(cursor.offset)
            hasher.combine(cursor.identity)
            if cursor.provider == .cursor {
                hasher.combine(cursor.modified)
                hasher.combine(cursor.cursorPrefix.boundaryChecksum)
                hasher.combine(cursor.cursorPrefix.needsVerification)
                hasher.combine(cursor.state.cursorUnmeteredMinutes.count)
                hasher.combine(cursor.state.cursorUnmeteredResponses.count)
                hasher.combine(cursor.state.cursorUndatedResponseThrough)
            }
            return mark &+ hasher.finalize()
        }
    }

    /// Runs on `queue`.
    private func startPolling() {
        poller?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            defer { self.syncPolling() }
            let read = self.pollOpenLogs(within: Self.pollWindow)
            var stopped = self.store.closeSettledTurns(now: Date())
            // After the logs, which can hold a reply or command result written meanwhile.
            if let offline = self.offlineSince,
               self.store.closeOfflineTurns(since: offline.date,
                                            lasting: ProcessInfo.processInfo.systemUptime - offline.uptime,
                                            keeping: self.runningCommands) {
                stopped = true
            }
            // After the logs, so a turn its last lines ended ends as usual.
            guard self.closeEndedTurns(self.watchedRoots) || read || stopped else { return }
            self.checkLimits()
            self.schedulePublish()
        }
        poller = timer
        polling = false
        syncPolling()
        timer.resume()
    }

    /// Stops the fast timer once no recent log or active turn needs it. Never creates one.
    private func syncPolling(now: Date = Date()) {
        guard let poller else { return }
        let wanted = !store.turns.isEmpty || !store.waiting.isEmpty
            || cursors.values.contains { $0.cursorPrefix.needsVerification || now.timeIntervalSince($0.modified) < Self.pollWindow }
        guard wanted != polling else { return }
        polling = wanted
        if wanted {
            poller.schedule(deadline: .now() + Self.poll, repeating: Self.poll, leeway: .milliseconds(500))
        } else {
            poller.schedule(deadline: .distantFuture)
        }
    }

    /// Reads the logs that grew, were replaced or disappeared. True when that changed what is stored.
    private func pollOpenLogs(within window: TimeInterval) -> Bool {
        guard readerSession >= 0 else { return false }
        let now = Date()
        // A quiet turn is noticed as soon as its work resumes.
        var working = Set(store.turns.keys).union(store.waiting.keys)
        // An OpenCode turn is kept by database and session.
        for key in working {
            if let mark = key.firstIndex(of: "#") { working.insert(String(key[..<mark])) }
        }
        var changed = false
        let cursorRoot = watchedRoots.first { $0.provider == .cursor }?.url
        for (path, cursor) in cursors {
            if cursor.provider == .cursor && (cursorRoot == nil || cursor.cursorAccess?.root.path != cursorRoot?.path) {
                cursors[path] = nil
                store.forget(files: [path])
                changed = true
                continue
            }
            if cursor.cursorPrefix.needsVerification {
                if read(path, provider: cursor.provider) { changed = true }
                continue
            }
            guard working.contains(path) || now.timeIntervalSince(cursor.modified) < window else { continue }
            if cursor.provider == .opencode {
                // A database changes in place: its write-ahead log grows instead.
                if let modified = AgentOpenCodeReader.modified(path), modified <= cursor.modified { continue }
                if read(path, provider: cursor.provider) { changed = true }
                continue
            }
            var info = stat()
            let exists: Bool
            if cursor.provider == .cursor {
                if let checked = cursor.cursorAccess?.info(at: path) {
                    info = checked
                    exists = true
                } else {
                    exists = false
                }
            } else {
                exists = stat(path, &info) == 0
            }
            let snapshotRewrite = (cursor.provider == .cursor || cursor.provider == .gemini) && exists
                && AgentLogCursor.modificationDate(info) != cursor.modified
            guard !exists || UInt64(max(0, info.st_size)) != cursor.offset
                    || UInt64(info.st_ino) != cursor.identity || snapshotRewrite else { continue }
            if read(path, provider: cursor.provider) { changed = true }
        }
        return changed
    }

    /// Notes when the network went; the poller ends Claude's turns once the Mac stays offline.
    /// Runs on `queue`.
    private func watchNetwork() {
        guard network == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, self.readerSession >= 0 else { return }
            let online = path.status == .satisfied
            if online {
                self.offlineSince = nil
            } else if self.offlineSince == nil {
                self.offlineSince = (Date(), ProcessInfo.processInfo.systemUptime)
            }
            let session = self.readerSession
            DispatchQueue.main.async {
                guard self.running, self.session == session else { return }
                self.networkChanged(online: online)
            }
        }
        monitor.start(queue: queue)
        network = monitor
    }

    /// Logs whose own turn waits on a shell command. Runs on `queue`.
    private var runningCommands: Set<String> {
        Set(cursors.filter { !$0.value.state.runningCommands.isEmpty }.keys)
    }

    /// Ends the Claude turns whose process is gone. True when one was showing.
    @discardableResult
    private func closeEndedTurns(_ roots: [AgentLogRoot], atLaunch: Bool = false) -> Bool {
        guard store.showsClaudeTurn else { return false }
        let folders = roots.filter { $0.provider == .claude }
            .map { $0.url.deletingLastPathComponent().appending(path: "sessions", directoryHint: .isDirectory) }
        return store.closeEndedTurns(AgentSessionRegistry.read(folders), atLaunch: atLaunch)
    }

    /// True when the log had entries to apply, or was gone and took a working turn.
    @discardableResult
    private func read(_ changedPath: String, provider: AgentProvider, cursorRoot: URL? = nil) -> Bool {
        guard let cancellation = readerCancellation, !cancellation.isCancelled else { return false }
        if provider == .cursor {
            guard let root = cursorRoot ?? watchedRoots.first(where: { $0.provider == .cursor })?.url,
                  AgentLogRoot(provider: .cursor, url: root).accepts(changedPath) else { return false }
            let selection = CursorTranscriptFiles(path: changedPath).select(root: root, cursors: &cursors, store: store)
            guard let path = selection.path else { return selection.changed }
            let cursor = cursors[path] ?? AgentLogCursor(path: path, provider: .cursor, cursorRoot: root)
            cursors[path] = cursor
            let now = Date()
            return AgentLogReader.readCursor(cursor, into: store, now: now, since: now.addingTimeInterval(-Self.horizon),
                                             shouldContinue: { !cancellation.isCancelled }, report: report) || selection.changed
        }
        let path = changedPath
        guard FileManager.default.fileExists(atPath: path) else {
            cursors[path] = nil
            return store.forget(file: path)
        }
        let cursor = cursors[path] ?? AgentLogCursor(path: path, provider: provider)
        cursors[path] = cursor
        let now = Date()
        var changed = false
        let consume: (Data) -> Void = { [self] line in
            // Apply while the chunk is alive rather than retaining a huge file's entries.
            let entries = provider.reader.parse(line, state: &cursor.state, now: now)
            guard !entries.isEmpty else { return }
            changed = true
            let isSubagent = provider == .opencode && !cursor.state.parentSession.isEmpty
            let turnFile = provider == .opencode && !cursor.state.session.isEmpty ? "\(path)#\(cursor.state.session)" : path
            let tracksTurns = provider != .gemini && !isSubagent && cursor.tracksTurns
            let parent = isSubagent ? "\(path)#\(cursor.state.parentSession)"
                : cursor.parent ?? cursor.codexParent(among: cursors)
            let finished = store.apply(entries, file: turnFile, provider: provider, tracksTurns: tracksTurns,
                                       parent: parent, modified: cursor.modified, now: now)
            finished.forEach(report)
        }
        if provider.reader.readsFullHistoryFirst && cursor.offset == 0 {
            AgentLogReader.readCopilotHistory(cursor, shouldContinue: { !cancellation.isCancelled }, line: consume)
        } else {
            AgentLogReader.readAppended(cursor, since: now.addingTimeInterval(-Self.horizon),
                                        shouldContinue: { !cancellation.isCancelled }, line: consume)
        }
        return changed
    }

    private func watch(_ roots: [AgentLogRoot]) {
        let existing = roots.filter(\.exists)
        let cursorRoot = existing.first { $0.provider == .cursor }?.url
        for (path, cursor) in cursors where cursor.provider == .cursor && cursor.cursorAccess?.root.path != cursorRoot?.path {
            cursors[path] = nil
            store.forget(files: [path])
        }
        watchedRoots = existing
        lastRootCheck = Date()
        if watcher == nil {
            watcher = AgentLogWatcher(queue: queue) { [weak self] paths, rescan in
                self?.filesChanged(paths, rescan: rescan)
            }
        }
        if existing.isEmpty { watcher?.stop() } else { watcher?.start(existing.map(\.url.path)) }
    }

    private func filesChanged(_ paths: [String], rescan: Bool) {
        guard readerSession >= 0, !watchedRoots.isEmpty else { return }
        defer { syncPolling() }
        var changed = false
        if rescan {
            let files = AgentLogReader.discover(watchedRoots, since: Date().addingTimeInterval(-Self.horizon))
            let cursorFiles = Set(files.lazy.filter { $0.provider == .cursor }.map(\.path))
            for (path, cursor) in cursors where cursor.provider == .cursor && !cursorFiles.contains(path) {
                cursors[path] = nil
                store.forget(files: [path])
                changed = true
            }
            for file in files {
                if read(file.path, provider: file.provider) { changed = true }
            }
        } else {
            for path in Set(paths) where AgentLogReader.isLog(path) {
                let actualPath = path.hasSuffix("-wal") ? String(path.dropLast(4)) : path
                guard let root = watchedRoots.first(where: { $0.accepts(actualPath) }) else { continue }
                if read(actualPath, provider: root.provider) { changed = true }
            }
        }
        // Tool output and lines with nothing to keep need no display update.
        guard changed else { return }
        checkLimits()
        schedulePublish()
    }

    /// Bursts of writes publish once.
    private func schedulePublish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        queue.asyncAfter(deadline: .now() + Self.publishDelay) { [self] in
            publishScheduled = false
            publish()
        }
    }

    private func tickTimer() {
        guard running else { return }
        syncPrices()
        refreshClaudeLimits()
        queue.async { [self] in
            guard readerSession >= 0 else { return }
            let now = Date()
            defer { syncPolling(now: now) }
            let before = inputs
            store.closeIdleTurns(now: now, after: NotchAgentSupport.idleTurn)
            // A log kept open through a pause reports nothing on resume, so recent logs are checked.
            var changed = pollOpenLogs(within: 86_400)
            // A folder that appears later is picked up without a restart.
            if now.timeIntervalSince(lastRootCheck) > 300 {
                let roots = AgentLogRoot.all(home: home, claudeProfile: readerClaudeProfile, providers: enabled)
                if roots.filter(\.exists) != watchedRoots {
                    changed = true
                    watch(roots)
                    let cursorRoot = roots.first { $0.provider == .cursor }?.url
                    for file in AgentLogReader.discover(roots, since: now.addingTimeInterval(-Self.horizon)) {
                        if read(file.path, provider: file.provider, cursorRoot: cursorRoot) { changed = true }
                    }
                }
                lastRootCheck = now
            }
            readClaudePlan()
            readClaudeApp(now: now)
            checkLimits()
            reportRenewals(now: now)
            saveIfDue(now: now)
            // Publish only when stored values or sliding time windows change.
            if changed || inputs != before || AgentUsageSummary.movesWithClock(published, now: now) {
                schedulePublish()
            }
        }
    }

    /// The stored state a snapshot is made from, compared across a tick.
    private struct Inputs: Equatable {
        let records: Int
        let turns: [String: AgentLiveSession]
        let limits: [AgentProvider: AgentLimits]
        let codexPlan: String?
        let claudePlan: AgentPlan?
        let claudeOrganization: String?
        let claudeIdentity: ClaudeAccountProfile.Identity?
        let claudeApp: [AgentClaudeAppUsage.Sample]
    }

    /// Runs on `queue`.
    private var inputs: Inputs {
        Inputs(records: store.records.count, turns: store.turns, limits: store.limits, codexPlan: store.codexPlan,
               claudePlan: claudePlan, claudeOrganization: claudeOrganization, claudeIdentity: claudeIdentity,
               claudeApp: claudeAppSamples)
    }

    /// Runs on `queue` and hands the finished snapshot to the main thread.
    private func publish() {
        let session = readerSession
        guard session >= 0 else { return }
        var plans: [AgentProvider: AgentPlan] = [:]
        if let claudePlan { plans[.claude] = claudePlan }
        if let codex = AgentPlans.codex(planType: store.codexPlan) { plans[.codex] = codex }
        let hasCursor = watchedRoots.contains { $0.provider == .cursor }
        let transcripts = hasCursor ? cursors.values.filter { $0.provider == .cursor } : []
        var next = store.snapshot(plans: plans, providers: enabled, now: Date(), cursorProjectsFound: hasCursor,
                                  cursorActivity: transcripts.map { $0.transcriptActivity(in: store) },
                                  cursorLastActivity: transcripts.compactMap(\.state.cursorLastActivity).max())
        if !delegatedSessions.isEmpty {
            next.live.removeAll { AgentUsageService.isDelegated($0, among: delegatedSessions) }
        }
        next.forecasts = limitHistory.forecasts(next.limits, now: next.now) // Bento: limit-forecast
        published = next
        checkBudget(next)
        let checked = enabled.contains(.claude) ? claudeAppSamples.last(where: {
            claudeOrganization == nil || $0.organization == nil || $0.organization == claudeOrganization
        })?.date : nil
        let listed = AgentPricing.list.updated
        let prices = listed == AgentPriceList.empty.updated ? nil : listed
        let identity = claudeIdentity
        DispatchQueue.main.async { [weak self] in
            guard let self, self.running, self.session == session else { return }
            if self.claudeAppChecked != checked { self.claudeAppChecked = checked }
            if self.claudeAccountIdentity != identity { self.claudeAccountIdentity = identity }
            if self.pricesUpdated != prices { self.pricesUpdated = prices }
            if self.snapshot != next { self.snapshot = next }
        }
    }

    // Bento: agent-sessions
    /// Sessions whose live turns are a delegated child's, which the island
    /// shows under their parent rather than as agents of their own.
    func setDelegatedSessions(_ ids: Set<String>) {
        queue.async { [self] in
            guard delegatedSessions != ids else { return }
            delegatedSessions = ids
            schedulePublish()
        }
    }

    static func isDelegated(_ turn: AgentLiveSession, among ids: Set<String>) -> Bool {
        guard turn.provider == .claude else { return false }
        let name = (turn.id as NSString).lastPathComponent
        return ids.contains { name == $0 + ".jsonl" }
    }

    // MARK: Alerts

    /// Filters by the person's choices on the main thread, where they live.
    private func report(_ event: AgentUsageEvent) {
        let session = readerSession
        DispatchQueue.main.async { [weak self] in
            guard let self, self.running, self.session == session else { return }
            switch event {
            case .finished(let provider, let duration, _, _, _):
                guard self.providers.contains(provider), let minimum = NotchAgentSupport.finishMinimum(),
                      duration >= minimum else { return }
            case .limitWarning(let provider, _), .limitReset(let provider, _):
                guard self.providers.contains(provider), NotchAgentSupport.limitThreshold() != nil else { return }
            case .budgetReached:
                guard NotchAgentSupport.dailyBudget() != nil else { return }
            // Bento: limit-forecast
            case .limitForecast(let provider, _, _):
                guard self.providers.contains(provider), NotchAgentSupport.warnsEarly() else { return }
            }
            self.events.send(event)
        }
    }

    /// Runs on `queue` whenever limits may have changed.
    private func checkLimits() {
        guard store.reportsTransitions else { return }
        let threshold = NotchAgentSupport.limitThreshold() ?? NotchAgentSupport.defaultLimitThreshold
        for (provider, limits) in store.limits {
            for window in AgentLimitSupport.crossings(previous: previousLimits[provider], current: limits,
                                                      threshold: threshold) {
                warned[window.id] = (provider, window)
                report(.limitWarning(provider: provider, window: window))
            }
        }
        // A banked reset renews a warned window early, which is news now.
        for (id, entry) in warned {
            guard let reading = store.limits[entry.provider],
                  let window = reading.windows.first(where: { $0.id == id }), window.usedPercent < threshold,
                  AgentLimitSupport.renewed(entry.window, to: window, observedAt: reading.observedAt) else { continue }
            warned[id] = nil
            report(.limitReset(provider: entry.provider, window: window))
        }
        previousLimits = store.limits
        checkForecasts() // Bento: limit-forecast
    }

    // Bento: limit-forecast
    /// Notes each reading, and says once when a window will run out before it resets. One already past the
    /// ordinary warning needs no early one, and nothing is said to a locked screen. Runs on `queue`.
    private func checkForecasts(now: Date = Date()) {
        var noted = false
        for limits in store.limits.values where limitHistory.note(limits) { noted = true }
        var warned = false
        if NotchAgentSupport.warnsEarly(), let threshold = NotchAgentSupport.limitThreshold() {
            let forecasts = limitHistory.forecasts(store.limits, now: now)
            for (provider, limits) in store.limits {
                for window in limits.windows where window.usedPercent < threshold {
                    guard let forecast = forecasts[window.id], limitHistory.shouldWarn(window.id, forecast),
                          !screenAway else { continue }
                    limitHistory.noteWarning(window.id, forecast, provider: provider)
                    report(.limitForecast(provider: provider, window: window, forecast: forecast))
                    warned = true
                }
            }
        }
        guard warned || noted && now.timeIntervalSince(limitHistorySaved) >= 600 else { return }
        limitHistorySaved = now
        limitHistory.save()
    }

    /// Returns once the file is settled, since quitting ends the process right after. Main thread.
    private func settleLimitHistory(keeping keeps: Bool) {
        queue.sync {
            if !keeps { AgentLimitHistory.remove() } else if readerSession >= 0 { limitHistory.save() }
        }
    }

    /// A warned window that renews brings its agent back: worth a word.
    private func reportRenewals(now: Date) {
        for (id, entry) in warned {
            guard let resets = entry.window.resetsAt, resets <= now else { continue }
            warned[id] = nil
            report(.limitReset(provider: entry.provider, window: entry.window))
        }
    }

    private func checkBudget(_ snapshot: AgentUsageSnapshot) {
        guard store.reportsTransitions, let budget = NotchAgentSupport.dailyBudget() else { return }
        let today = Calendar.autoupdatingCurrent.startOfDay(for: snapshot.now)
        let spent = snapshot.usage(.today).total.cost
        guard spent >= budget, budgetDay != today else { return }
        budgetDay = today
        report(.budgetReached(spent: spent, budget: budget, partial: snapshot.hasPartialCost(.today)))
    }

    // MARK: Plans and limits

    /// Only the plan and identity come from Claude Code's profile; the identity is never archived.
    private func readClaudePlan() {
        guard enabled.contains(.claude) else { return }
        let url = readerClaudeProfile.profileURL(home: home)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard modified != claudeProfileModified || !readerClaudeProfile.isAvailable(home: home) else { return }
        claudeProfileModified = modified
        let reading = readerClaudeProfile.read(home: home)
        if reading.identity != claudeIdentity {
            claudeAccountLimits = nil
            store.clearLimits(.claude)
            // Bento: limit-forecast. At launch nobody was signed in yet, and saved readings stand.
            if claudeIdentity != nil { limitHistory.clear(.claude) }
            previousLimits[.claude] = nil
            warned = warned.filter { $0.value.provider != .claude }
        }
        guard let identity = reading.identity else {
            claudePlan = nil
            claudeOrganization = nil
            claudeIdentity = nil
            claudeAccountLimits = nil
            store.clearLimits(.claude)
            return
        }
        claudeIdentity = identity
        claudeOrganization = identity.organization
        claudePlan = reading.plan
    }

    /// Reads the limits the Claude app saved when the file changes. Runs on `queue`.
    private func readClaudeApp(now: Date) {
        guard enabled.contains(.claude) else {
            store.clearLimits(.claude)
            claudeAccountLimits = nil
            claudeAppModified = nil
            claudeAppSamples = []
            return
        }
        // Desktop history names an organization, not an account, so a chosen profile uses only its CLI reading.
        if !readerClaudeProfile.isDefault {
            claudeAppModified = nil
            claudeAppSamples = []
            if let reading = AgentClaudeServer.current(claudeAccountLimits, now: now) {
                store.setLimits(reading)
            } else {
                store.clearLimits(.claude)
            }
            return
        }
        let url = AgentClaudeAppUsage.historyURL(home: home)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if modified != claudeAppModified {
            claudeAppModified = modified
            claudeAppSamples = modified == nil ? []
                : (try? Data(contentsOf: url)).flatMap(AgentClaudeAppUsage.samples) ?? []
        }
        // Claude Code's own first request can place the session's start.
        let start = AgentClaudeAppUsage.sessionStart(store.records, samples: claudeAppSamples,
                                                     organization: claudeOrganization)
        let desktop = AgentClaudeAppUsage.limits(from: claudeAppSamples, now: now, sessionStart: start,
                                                 organization: claudeOrganization)
        let account = AgentClaudeServer.current(claudeAccountLimits, now: now)
        // The account reading wins while fresh; the app's renewal would otherwise read as a new window.
        let recent = account.flatMap { now.timeIntervalSince($0.observedAt) < AgentClaudeAppUsage.freshness ? $0 : nil }
        if let latest = recent ?? [desktop, account].compactMap({ $0 }).max(by: { $0.observedAt < $1.observedAt }) {
            store.setLimits(latest)
        } else {
            store.clearLimits(.claude)
        }
    }

    // Main thread. Every minute only while the page shows, rarely while Claude is idle; failures still back off.
    func refreshClaudeLimits(now: Date = Date(), pageShows: Bool = false) {
        guard claudeLimitsDue(at: now, pageShows: pageShows) else { return }
        claudeAccountAttempted = now
        claudeAccountChecking = true
        let request = AgentClaudeServer.Request()
        claudeAccountRequest = request
        let session = self.session
        let home = self.home
        let profile = claudeProfile
        claudeAccountQueue.async { [weak self] in
            let result: Result<AgentClaudeServer.Summary, AgentClaudeServer.Failure>
            if let executable = AgentClaudeServer.executable(home: home, searchPath: ProcessInfo.processInfo.environment["PATH"]) {
                var environment = AgentCodexServer.environment(for: executable, searchPath: nil)
                environment["PATH"] = AgentClaudeServer.searchPath(after: environment["PATH"] ?? "", home: home)
                result = request.run(executable, home: home, environment: environment, profile: profile)
            } else { result = .failure(.missing) }
            DispatchQueue.main.async {
                guard let self, self.running, !self.paused, self.session == session,
                      self.claudeAccountRequest === request else { return }
                self.claudeAccountRequest = nil
                self.claudeAccountChecking = false
                switch result {
                case .failure(let failure): self.noteClaudeCheck(failure)
                case .success(let summary):
                    self.noteClaudeCheck(nil)
                    self.noteClaudeReading(summary.limits)
                    self.queue.async {
                        guard self.readerSession == session, self.enabled.contains(.claude) else { return }
                        self.readClaudePlan()
                        guard self.readerClaudeProfile == profile, self.claudeIdentity == summary.identity else { return }
                        self.claudeAccountLimits = summary.limits
                        self.readClaudeApp(now: Date())
                        self.checkLimits()
                        self.schedulePublish()
                    }
                }
            }
        }
    }

    private func cancelClaudeLimits() {
        guard let request = claudeAccountRequest else { return }
        request.cancel()
        claudeAccountRequest = nil
        claudeAccountChecking = false
        // Resume asks again instead of waiting out a cancelled check.
        claudeAccountAttempted = .distantPast
    }

    /// Only while on, awake, online, idle and something uses the limits. Main thread.
    private func claudeLimitsDue(at now: Date, pageShows: Bool) -> Bool {
        guard running, !paused, online, providers.contains(.claude), claudeAccountRequest == nil,
              (dashboardVisible || dashboardPinned || (NotchAgentSupport.isEnabled()
                  && NotchAgentSupport.limitsInUse(pageShown: pageVisible || pageShows))),
              pageVisible || pageShows || !screenAway else { return false }
        // The reading moves with Claude's own work, or when a window renews.
        let used = snapshot.worked(.claude, since: claudeAccountAttempted)
            // An answer just after a reset can still be Claude Code's saved copy from before it.
            || claudeReading?.renewed(since: claudeAccountAttempted - AgentClaudeServer.reuse, by: now) == true
        // Use on another device leaves no trace here, so a warning that could be near isn't left to wait.
        let nearsWarning = NotchAgentSupport.isEnabled() && NotchAgentSupport.limitThreshold().map {
            snapshot.limits[.claude]?.nearsWarning(at: $0) == true
        } == true
        return now.timeIntervalSince(claudeAccountAttempted) >= AgentClaudeServer.interval(
            after: claudeAccountFailure, repeated: claudeAccountUnreachable,
            pageVisible: pageVisible || dashboardVisible, idle: !used && !claudeRising && !nearsWarning)
    }

    /// Main thread.
    private func noteClaudeCheck(_ failure: AgentClaudeServer.Failure?) {
        claudeAccountFailure = failure
        claudeAccountUnreachable = failure == .unreachable ? claudeAccountUnreachable + 1 : 0
    }

    /// Main thread.
    private func noteClaudeReading(_ limits: AgentLimits) {
        claudeRising = claudeReading.map(limits.rose(since:)) ?? false
        claudeReading = limits
    }

    /// Back online, checks start from the shortest wait. Main thread.
    private func networkChanged(online: Bool) {
        guard online != self.online else { return }
        self.online = online
        if online { claudeAccountUnreachable = 0 }
    }

    // MARK: Prices

    /// The newer of the shipped list and the last download. Runs on `queue`.
    private func loadPrices() {
        if shippedPrices == nil { shippedPrices = AgentPriceSource.bundled() }
        let cached = AgentPriceSource.cached()
        AgentPricing.install(AgentPriceList.newer(shippedPrices, cached?.list) ?? .empty)
        let saved = cached?.saved ?? .distantPast
        let session = readerSession
        DispatchQueue.main.async { [weak self] in
            guard let self, self.running, self.session == session else { return }
            self.pricesSaved = saved
            self.syncPrices()
        }
    }

    /// Looks for a newer price list at most daily, or a few hours after a failure.
    private func syncPrices() {
        guard running, NotchAgentSupport.showsUsage(), NotchAgentSupport.updatesPrices(), !pricesInFlight, let saved = pricesSaved else { return }
        let now = Date()
        let wait = pricesFailed ? AgentPriceSource.retryInterval : AgentPriceSource.refreshInterval
        guard now.timeIntervalSince(saved) >= AgentPriceSource.refreshInterval,
              now.timeIntervalSince(pricesAttempted) >= wait else { return }
        pricesInFlight = true
        pricesAttempted = now
        let session = self.session
        AgentPriceSource.download { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.session == session else { return }
                self.pricesInFlight = false
                guard let result else {
                    self.pricesFailed = true
                    return
                }
                let (data, list) = result
                self.pricesFailed = false
                self.pricesSaved = Date()
                self.queue.async {
                    AgentPriceSource.save(data)
                    guard self.readerSession == session,
                          AgentPricing.install(AgentPriceList.newer(self.shippedPrices, list) ?? list) else { return }
                    self.store.reprice()
                    self.publish()
                }
            }
        }
    }
}
