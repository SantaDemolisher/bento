// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

/// How a launcher row for a checkout is named. It holds the folder's path,
/// so such a row takes no pin, name or shortcut, which a backup would carry.
let reviewRowPrefix = "action.readyToCheck.folder."

/// A checkout an agent worked in. Only these facts are kept.
struct ReviewCheckout: Codable, Equatable {
    let root: String
    var agent: AgentProvider
    var seen: Date
    var ignored = false
    /// It asks for permission, and was read once the person opened the list.
    var allowed: Bool?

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

    /// The repository's own folder, which a linked worktree's `.git` file
    /// ("gitdir: /Code/App/.git/worktrees/fix") names, and shares.
    static func repository(root: String, gitFile: String?) -> String {
        guard let gitFile, let end = gitFile.range(of: "/worktrees/", options: .backwards)?.lowerBound else { return root + "/.git" }
        let path = gitFile[..<end].replacingOccurrences(of: "gitdir: ", with: "")
        return path.hasPrefix("/") ? path : root + "/" + path
    }

    /// The project's name: the main checkout's says more than a worktree's.
    static func project(root: String, repository: String) -> String {
        let main = (repository.hasSuffix("/.git") ? String(repository.dropLast(5)) : repository) as NSString
        let name = main.pathExtension == "git" ? (main.lastPathComponent as NSString).deletingPathExtension : main.lastPathComponent
        return name.hasPrefix(".") ? (root as NSString).lastPathComponent : name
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
        let gitFile = try? String(contentsOfFile: root + "/.git", encoding: .utf8)
        return guarded((repository(root: root, gitFile: gitFile) as NSString).standardizingPath)
    }

    /// `asking` holds the checkouts macOS may ask about.
    func mayBeRead(asked: Bool, asking: Set<String>) -> Bool { asked || allowed == true || !asking.contains(root) }
}

/// Every checkout known, as saved in Bento's private folder.
struct ReviewCheckoutList: Codable, Equatable {
    var checkouts: [ReviewCheckout] = []
    /// Logs changed before this have been looked through.
    var swept: Date?
    /// The log folders that covers.
    var sweptRoots: Set<String>?

    static let recent: TimeInterval = 7 * 86_400
    static let retention: TimeInterval = 60 * 86_400
    static let firstSweep: TimeInterval = 30 * 86_400

    mutating func note(_ root: String, agent: AgentProvider, at date: Date) {
        guard let index = checkouts.firstIndex(where: { $0.root == root }) else {
            checkouts.append(ReviewCheckout(root: root, agent: agent, seen: date))
            return
        }
        guard date > checkouts[index].seen else { return }
        checkouts[index].seen = date
        checkouts[index].agent = agent
    }

    mutating func set<Value>(_ fact: WritableKeyPath<ReviewCheckout, Value>, to value: Value, root: String) {
        if let index = checkouts.firstIndex(where: { $0.root == root }) { checkouts[index][keyPath: fact] = value }
    }

    /// Removed folders and long-quiet ones leave; an ignored one stays
    /// ignored for as long as its folder exists.
    mutating func prune(now: Date, gone: Set<String>) {
        checkouts.removeAll { gone.contains($0.root) || (!$0.ignored && now.timeIntervalSince($0.seen) > Self.retention) }
    }

    /// What stays saved while Ready to Check is off. Turned on again, it looks through every log anew.
    var ignored: ReviewCheckoutList { ReviewCheckoutList(checkouts: checkouts.filter(\.ignored)) }

    /// Those last worked in by an agent that is on, from the last week or before it.
    func recent(now: Date, providers: [AgentProvider] = AgentProvider.allCases, older: Bool = false) -> [ReviewCheckout] {
        checkouts.filter {
            !$0.ignored && providers.contains($0.agent) && (now.timeIntervalSince($0.seen) > Self.recent) == older
        }
    }

    /// How far back to read logs: all the way when one of `roots` is new, as
    /// after an agent was turned on.
    func horizon(for roots: Set<String>, now: Date) -> Date {
        guard let swept, let sweptRoots, roots.isSubset(of: sweptRoots) else { return now.addingTimeInterval(-Self.firstSweep) }
        return swept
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
    /// The checkouts that have every commit of this one, which has no changes.
    var coveredBy: Set<String> = []

    /// Agents make many worktrees off one another, for a review or a helper.
    /// `independent` gives the commits no other one contains; a clean checkout
    /// at any other commit, or at one already listed, has nothing of its own.
    static func markCovered(_ results: inout [String: ReviewResult], independent: (_ root: String, _ heads: [String]) -> [String]?) {
        let unpushed = results.filter { $0.value.commits > 0 && $0.value.problem == nil }
        for (_, group) in Dictionary(grouping: unpushed, by: \.value.repository) where group.count > 1 {
            // Ones with changes first, then those on a branch: they stay.
            let ordered = group.map { (rank: ($0.value.files == 0 ? 2 : 0) + ($0.value.detached ? 1 : 0), key: $0.key, value: $0.value) }
                .sorted { ($0.rank, $0.key) < ($1.rank, $1.key) }
            guard let tips = independent(ordered[0].key, Array(Set(ordered.map(\.value.head))).sorted()) else { continue }
            var open = Set(tips)
            let shown = Set(ordered.filter { open.remove($0.value.head) != nil || $0.value.files > 0 }.map(\.key))
            for (root, _) in group { results[root]?.coveredBy = shown.contains(root) ? [] : shown }
        }
    }
}

@dynamicMemberLookup
struct ReviewRow: Identifiable, Equatable {
    let root: String
    var provider: AgentProvider
    var result: ReviewResult
    var changed: Date
    var working = false
    var sessionID: String?
    var id: String { root }
    subscript<Value>(dynamicMember fact: KeyPath<ReviewResult, Value>) -> Value { result[keyPath: fact] }

    /// Newest first. Clean checkouts and ones not checked yet have no row.
    static func rows(_ checkouts: [ReviewCheckout], results: [String: ReviewResult], working: Set<String> = [],
                     sessions: [String: String] = [:]) -> [ReviewRow] {
        let listed = Set(checkouts.map(\.root))
        return checkouts.compactMap { checkout -> ReviewRow? in
            guard let result = results[checkout.root],
                  result.files > 0 || result.commits > 0 || result.problem != nil,
                  result.coveredBy.isEmpty || !result.coveredBy.isSubset(of: listed) || working.contains(checkout.root) else { return nil }
            return ReviewRow(root: checkout.root, provider: checkout.agent, result: result, changed: result.changed ?? checkout.seen,
                             working: working.contains(checkout.root), sessionID: sessions[checkout.root])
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
    var isLog = false
    let active: Bool
    var sessionID: String?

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
