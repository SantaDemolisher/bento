// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

/// A checkout an agent worked in. Only these facts are kept.
struct ReviewCheckout: Codable, Equatable {
    let root: String
    var agent: String
    var seen: Date
    var ignored = false
    /// It asks for permission, and was read once the person opened the list.
    var allowed: Bool?

    var provider: AgentProvider { AgentProvider(rawValue: agent) ?? .claude }

    /// The checkout holding `path`: the nearest folder with a `.git`, which is
    /// a file in a linked worktree. Never the home folder or one above it,
    /// where a check would walk everything the person has.
    static func root(of path: String, home: String = NSHomeDirectory(),
                     exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> String? {
        guard path.hasPrefix("/") else { return nil }
        var folder = (path as NSString).standardizingPath
        while folder != "/", folder != home, !(home + "/").hasPrefix(folder + "/") {
            if exists(folder + "/.git") { return folder }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// The project's name. A linked worktree's `.git` file points into the
    /// main checkout, whose name says more than the worktree's folder.
    static func project(root: String, gitFile: String?) -> String {
        let folder = (root as NSString).lastPathComponent
        guard let gitFile, let range = gitFile.range(of: "/worktrees/", options: .backwards) else { return folder }
        var main = gitFile[..<range.lowerBound].replacingOccurrences(of: "gitdir: ", with: "")
        if main.hasSuffix("/.git") { main.removeLast(5) }
        let name = ((main as NSString).lastPathComponent as NSString)
        let project = name.pathExtension == "git" ? name.deletingPathExtension : name as String
        return project.isEmpty || project.hasPrefix(".") ? folder : project
    }

    /// On a disk or share that isn't connected now, so not a removed folder.
    static func isUnplugged(_ root: String, exists: (String) -> Bool = FileManager.default.fileExists(atPath:)) -> Bool {
        let parts = root.split(separator: "/")
        return parts.count > 1 && parts[0] == "Volumes" && !exists("/Volumes/" + parts[1])
    }

    /// Whether macOS may ask before Bento reads this checkout: it, where a
    /// link to it leads, or a worktree's main checkout is in a guarded place.
    /// Such a one is read only when the person asks, never out of the blue.
    static func asksPermission(_ root: String, home: String = NSHomeDirectory()) -> Bool {
        func guarded(_ path: String) -> Bool {
            path.hasPrefix("/Volumes/") || ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"]
                .contains { (path + "/").hasPrefix("\(home)/\($0)/") }
        }
        if guarded(root) || guarded(AgentLogRoot.canonical(URL(fileURLWithPath: root)).path) { return true }
        return (try? String(contentsOfFile: root + "/.git", encoding: .utf8)).map {
            guarded(URL(fileURLWithPath: String($0.dropFirst("gitdir: ".count)), relativeTo: URL(fileURLWithPath: root, isDirectory: true))
                .standardizedFileURL.path)
        } ?? false
    }

    /// `asking` holds the checkouts macOS may ask about.
    func mayBeRead(asked: Bool, asking: Set<String>) -> Bool { asked || allowed == true || !asking.contains(root) }
}

/// Every checkout known, as saved in Bento's private folder.
struct ReviewCheckoutList: Codable, Equatable {
    var checkouts: [ReviewCheckout] = []
    /// Logs changed before this have been looked through.
    var swept: Date?

    static let recent: TimeInterval = 7 * 86_400
    static let retention: TimeInterval = 60 * 86_400
    static let firstSweep: TimeInterval = 30 * 86_400

    mutating func note(_ root: String, agent: AgentProvider, at date: Date) {
        guard let index = checkouts.firstIndex(where: { $0.root == root }) else {
            checkouts.append(ReviewCheckout(root: root, agent: agent.rawValue, seen: date))
            return
        }
        guard date > checkouts[index].seen else { return }
        checkouts[index].seen = date
        checkouts[index].agent = agent.rawValue
    }

    mutating func setIgnored(_ ignored: Bool, root: String) {
        guard let index = checkouts.firstIndex(where: { $0.root == root }) else { return }
        checkouts[index].ignored = ignored
    }

    mutating func setAllowed(_ allowed: Bool, root: String) {
        guard let index = checkouts.firstIndex(where: { $0.root == root }) else { return }
        checkouts[index].allowed = allowed
    }

    /// Removed folders and long-quiet ones leave; an ignored one stays
    /// ignored for as long as its folder exists.
    mutating func prune(now: Date, gone: Set<String>) {
        checkouts.removeAll { gone.contains($0.root) || (!$0.ignored && now.timeIntervalSince($0.seen) > Self.retention) }
    }

    func recent(now: Date) -> [ReviewCheckout] {
        checkouts.filter { !$0.ignored && now.timeIntervalSince($0.seen) <= Self.recent }
    }

    func older(now: Date) -> [ReviewCheckout] {
        checkouts.filter { !$0.ignored && now.timeIntervalSince($0.seen) > Self.recent }
    }
}

enum ReviewProblem: Equatable { case noAccess, slow, failed }

/// What git said about one checkout.
struct ReviewResult: Equatable {
    var project: String
    var branch: String?
    var detached = false
    var linked = false
    var files = 0
    var commits = 0
    /// The default branch the commits are missing from; nil when they are
    /// counted against where the branch is pushed.
    var notOn: String?
    var changed: Date?
    var problem: ReviewProblem?
    /// The repository a checkout shares with its worktrees, and its commit.
    var repository = ""
    var head = ""
    /// Nothing changed here, and another listed checkout has every commit.
    var covered = false

    /// Agents make many worktrees off one another, for a review or a helper.
    /// `independent` gives the commits no other one contains; a clean checkout
    /// at any other commit, or at one already listed, has nothing of its own.
    static func markCovered(_ results: inout [String: ReviewResult], independent: (_ root: String, _ heads: [String]) -> [String]?) {
        let unpushed = results.filter { $0.value.commits > 0 && $0.value.problem == nil }
        for (_, group) in Dictionary(grouping: unpushed, by: \.value.repository) where group.count > 1 {
            // Ones with changes first, then those on a branch: they stay.
            let ordered = group.sorted {
                let left = ($0.value.files == 0, $0.value.detached), right = ($1.value.files == 0, $1.value.detached)
                if left.0 != right.0 { return right.0 }
                if left.1 != right.1 { return right.1 }
                return $0.key < $1.key
            }
            guard let tips = independent(ordered[0].key, Array(Set(ordered.map(\.value.head))).sorted()) else { continue }
            var open = Set(tips)
            for (root, result) in ordered {
                let own = open.remove(result.head) != nil
                results[root]?.covered = result.files == 0 && !own
            }
        }
    }
}

struct ReviewRow: Identifiable, Equatable {
    let root: String
    var project: String
    var provider: AgentProvider
    var branch: String?
    var linked = false
    var files = 0
    var commits = 0
    var notOn: String?
    var changed: Date
    var working = false
    var sessionID: String?
    var problem: ReviewProblem?
    var id: String { root }

    /// Newest first. Clean checkouts and ones not checked yet have no row.
    static func rows(_ checkouts: [ReviewCheckout], results: [String: ReviewResult], working: Set<String> = [],
                     sessions: [String: String] = [:]) -> [ReviewRow] {
        checkouts.compactMap { checkout -> ReviewRow? in
            guard let result = results[checkout.root],
                  result.files > 0 || result.commits > 0 || result.problem != nil,
                  !result.covered || working.contains(checkout.root) else { return nil }
            return ReviewRow(root: checkout.root, project: result.project, provider: checkout.provider,
                             branch: result.branch, linked: result.linked, files: result.files, commits: result.commits,
                             notOn: result.notOn, changed: result.changed ?? checkout.seen,
                             working: working.contains(checkout.root), sessionID: sessions[checkout.root],
                             problem: result.problem)
        }
        .sorted { $0.changed != $1.changed ? $0.changed > $1.changed : $0.root < $1.root }
    }
}

/// What the card shows, and how tall that is, so the island can size its
/// page before drawing it.
struct ReviewCardContent: Equatable {
    enum Message: Equatable { case checking(Int), caughtUp, needsGit }
    enum Footer: Equatable { case showAll(Int), more(Int), older(Int), showLess }

    var rows: [ReviewRow] = []
    var total = 0
    var message: Message?
    var footer: Footer?

    static let limit = 5
    static let rowHeight: CGFloat = 34
    static let rowSpacing: CGFloat = 2
    static let lineHeight: CGFloat = 22

    /// `skipped` counts checkouts left for when the person asks.
    init(all: [ReviewRow], skipped: Int = 0, older: Int, expanded: Bool, showsOlder: Bool, checking: Int?, needsGit: Bool) {
        total = all.count
        guard !needsGit else {
            message = .needsGit
            return
        }
        rows = expanded ? all : Array(all.prefix(Self.limit))
        if rows.isEmpty { message = checking.map { .checking($0) } ?? (skipped > 0 ? nil : .caughtUp) }
        if !expanded, all.count > Self.limit {
            footer = .showAll(all.count)
        } else if skipped > 0 {
            footer = .more(skipped)
        } else if older > 0, !showsOlder {
            footer = checking == nil || !rows.isEmpty ? .older(older) : nil
        } else if expanded, all.count > Self.limit {
            footer = .showLess
        }
    }

    var height: CGFloat {
        AgentSessionLayout.chrome + (message == nil ? 0 : Self.lineHeight)
            + CGFloat(rows.count) * Self.rowHeight + CGFloat(max(0, rows.count - 1)) * Self.rowSpacing
            + (footer == nil ? 0 : Self.lineHeight)
    }
}

/// A listed session, reduced to what tells when it finished and where.
struct ReviewSession: Equatable {
    let provider: AgentProvider
    /// The session's folder, or its log when only the log is known.
    let path: String
    let isLog: Bool
    let active: Bool
    let sessionID: String?

    init(provider: AgentProvider, path: String, isLog: Bool = false, active: Bool, sessionID: String? = nil) {
        self.provider = provider
        self.path = path
        self.isLog = isLog
        self.active = active
        self.sessionID = sessionID
    }

    static func sessions(_ rows: [AgentSessionRow]) -> [String: ReviewSession] {
        Dictionary(rows.compactMap { row -> (String, ReviewSession)? in
            if let path = row.projectPath {
                return (row.id, ReviewSession(provider: row.provider, path: path, active: row.group != .finished,
                                              sessionID: row.sessionID))
            }
            guard row.id.hasPrefix("log:") else { return nil }
            return (row.id, ReviewSession(provider: row.provider, path: String(row.id.dropFirst(4)), isLog: true, active: true))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Sessions that were at work and no longer are, where they last were.
    static func finished(_ before: [String: ReviewSession], _ after: [String: ReviewSession]) -> [ReviewSession] {
        before.compactMap { id, session in
            guard session.active, after[id]?.active != true else { return nil }
            return after[id] ?? session
        }
    }
}

/// The folders agents' own logs name, for sessions Bento never saw.
enum ReviewLogs {
    static let providers: Set<AgentProvider> = [.claude, .codex, .copilot]
    private static let limit = 32 * 1024

    /// Claude Code writes its folder on every line, and the last one counts,
    /// since a session can move into a worktree. The others name it once, at
    /// the start of the log.
    static func folder(logPath: String, provider: AgentProvider) -> String? {
        guard providers.contains(provider) else { return nil }
        if provider == .claude, let tail = AgentTranscriptTail.read(logPath, limit: limit),
           let folder = lastFolder(tail) { return folder }
        guard let handle = FileHandle(forReadingAtPath: logPath) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: limit)).flatMap(firstFolder)
    }

    static func lastFolder(_ tail: Data) -> String? {
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            if let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
               let folder = entry["cwd"] as? String, !folder.isEmpty { return folder }
        }
        return nil
    }

    /// Read without parsing the line, which can be longer than what was read.
    /// Text inside a message has its quotes escaped, so it never matches.
    static func firstFolder(_ head: Data) -> String? {
        guard let marker = head.range(of: Data(#""cwd":""#.utf8)) else { return nil }
        var end = marker.upperBound
        while end < head.endIndex, head[end] != UInt8(ascii: "\"") {
            end += head[end] == UInt8(ascii: "\\") ? 2 : 1
        }
        guard end < head.endIndex else { return nil }
        let quoted = Data("[\"".utf8) + head[marker.upperBound..<end] + Data("\"]".utf8)
        return (try? JSONSerialization.jsonObject(with: quoted) as? [String])?.first
    }

    /// Checkouts named by logs changed since `horizon`.
    static func checkouts(_ roots: [AgentLogRoot], since horizon: Date, home: String = NSHomeDirectory())
        -> [(root: String, provider: AgentProvider, seen: Date)] {
        var known: [String: String?] = [:]
        return AgentLogReader.discover(roots, since: horizon).compactMap { log in
            guard let folder = folder(logPath: log.path, provider: log.provider),
                  let modified = (try? FileManager.default.attributesOfItem(atPath: log.path))?[.modificationDate] as? Date
            else { return nil }
            let root = known[folder] ?? ReviewCheckout.root(of: folder, home: home)
            known[folder] = .some(root)
            return root.map { ($0, log.provider, modified) }
        }
    }
}
