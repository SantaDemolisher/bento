// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// `git status --porcelain=v2 --branch -z`, reduced to what a row needs.
struct ReviewStatus: Equatable {
    /// Empty before the first one.
    var commit = ""
    /// Nil while no branch is checked out.
    var branch: String?
    var upstream: String?
    /// Nil when the upstream branch no longer exists.
    var ahead: Int?
    var paths: [String] = []
    /// Folders inside with a repository of their own, each ending in "/".
    var nested: [String] = []

    static func parse(_ output: Data) -> ReviewStatus? {
        // Git's complaints share the pipe and come first.
        guard let start = output.range(of: Data("# branch.oid ".utf8))?.lowerBound else { return nil }
        let data = output[start...]
        var status = ReviewStatus()
        var skipsName = false
        for field in data.split(separator: 0) {
            // The old name of a renamed file, not a file of its own.
            if skipsName { skipsName = false; continue }
            let record = String(decoding: field, as: UTF8.self)
            func path(after spaces: Int) {
                let parts = record.split(separator: " ", maxSplits: spaces, omittingEmptySubsequences: false)
                if parts.count > spaces { status.paths.append(String(parts[spaces])) }
            }
            switch record.first {
            case "#":
                let parts = record.split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count == 3 else { continue }
                switch parts[1] {
                case "branch.oid":
                    if parts[2] != "(initial)" { status.commit = parts[2] }
                case "branch.head": status.branch = parts[2] == "(detached)" ? nil : parts[2]
                case "branch.upstream": status.upstream = parts[2]
                case "branch.ab": status.ahead = parts[2].split(separator: " ").first.flatMap { Int($0.dropFirst()) }
                default: break
                }
            case "1": path(after: 8)
            case "2": path(after: 9); skipsName = true
            case "u": path(after: 10)
            case "?": if record.hasSuffix("/") { status.nested.append(String(record.dropFirst(2))) } else { path(after: 1) }
            default: break
            }
        }
        return status
    }
}

/// Reads checkouts with git and never changes one: no locks, no index
/// refresh, no hooks, filters, file monitor, network fetch or prompt.
struct ReviewGit {
    let path: String
    var timeout: TimeInterval = 8

    /// A real git. /usr/bin/git only stands in for the developer tools and
    /// asks to install them when they are missing, so it is never run.
    static func locate(selected: String? = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"),
                       isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
        ([selected.map { $0 + "/usr/bin/git" }].compactMap { $0 }
            + ["/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
               "/opt/homebrew/bin/git", "/usr/local/bin/git", "/opt/local/bin/git"]).first(where: isExecutable)
    }

    static let environment: [String: String] = [
        "HOME": NSHomeDirectory(), "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1",
    ]

    static func arguments(_ root: String, _ command: [String]) -> [String] {
        ["--no-optional-locks", "--no-pager", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", root] + command
    }

    /// A saved checkout may have lost its .git. Git must not take a folder above it instead.
    static func confined(to root: String, _ environment: [String: String] = environment) -> [String: String] {
        environment.merging(["GIT_CEILING_DIRECTORIES": (root as NSString).deletingLastPathComponent]) { $1 }
    }

    /// Submodules are compared by commit only: looking inside one would run
    /// git there with that repository's own settings.
    static let statusCommand = ["status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all",
                                "--ignore-submodules=dirty"]

    /// Lists every filter the repository or the person has set up; runs none.
    static let filtersCommand = ["config", "-z", "--name-only", "--get-regexp", "^filter\\..*\\.(clean|process|required)$"]

    /// The environment with those filters switched off. Status would run them
    /// on files with a new date, and one like Git LFS writes inside .git. The
    /// cost is that such a file can count as changed when it is not.
    static func withoutFilters(_ keys: Data) -> [String: String] {
        let settings = keys.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }.filter { $0.hasPrefix("filter.") }
        var environment = environment
        environment["GIT_CONFIG_COUNT"] = String(settings.count)
        for (index, setting) in settings.enumerated() {
            environment["GIT_CONFIG_KEY_\(index)"] = setting
            environment["GIT_CONFIG_VALUE_\(index)"] = setting.hasSuffix(".required") ? "false" : ""
        }
        return environment
    }

    func check(_ root: String) -> ReviewResult {
        let deadline = Date().addingTimeInterval(timeout)
        var environment = Self.environment
        func git(_ command: [String], bytes: Int = 64 * 1024) -> BoundedProcessRunner.Result {
            BoundedProcessRunner.run(path, Self.arguments(root, command), timeout: max(0.1, deadline.timeIntervalSinceNow),
                                     maxOutputBytes: bytes, environment: Self.confined(to: root, environment))
        }
        let gitFile = try? String(contentsOfFile: root + "/.git", encoding: .utf8)
        let repository = ReviewCheckout.repository(root: root, gitFile: gitFile)
        var result = ReviewResult(project: ReviewCheckout.project(root: root, repository: repository),
                                  linked: gitFile?.contains("/worktrees/") == true, repository: repository)
        func failed(_ run: BoundedProcessRunner.Result) -> ReviewResult {
            let text = String(decoding: run.output.suffix(4096), as: UTF8.self)
            result.problem = run.timedOut ? .slow
                : text.contains("Operation not permitted") || text.contains("Permission denied") ? .noAccess : .failed
            return result
        }

        // 1 means there are none. A list cut short could leave one switched on, and so could a name
        // with accents: it reaches git spelled in other bytes.
        let filters = git(Self.filtersCommand)
        guard filters.status == 0 || filters.status == 1, filters.output.count < 64 * 1024,
              filters.output.allSatisfy({ $0 < 0x80 }) else { return failed(filters) }
        environment = Self.withoutFilters(filters.output)
        // A retained prefix is not a complete list of changes or branches.
        let statusLimit = 4 * 1024 * 1024
        let read = git(Self.statusCommand, bytes: statusLimit + 1)
        guard read.status == 0, read.output.count <= statusLimit,
              let status = ReviewStatus.parse(read.output) else { return failed(read) }
        result.branch = status.branch ?? (status.commit.isEmpty ? nil : String(status.commit.prefix(7)))
        result.detached = status.branch == nil
        result.head = status.commit
        // A repository an agent made in here is new work; a worktree is listed by itself.
        let changed = status.paths + status.nested.filter {
            (try? String(contentsOfFile: root + "/" + $0 + ".git", encoding: .utf8))?.contains("/worktrees/") != true
        }
        result.files = changed.count
        result.changed = Self.lastChange(changed, in: root)
        guard !status.commit.isEmpty else { return result }

        if status.ahead != 0 {
            let refsLimit = 1024 * 1024
            let refs = git(["for-each-ref", "--format=%(refname) %(symref)", "refs/heads", "refs/remotes"], bytes: refsLimit + 1)
            guard refs.status == 0, refs.output.count <= refsLimit else { return failed(refs) }
            let main = try? String(contentsOfFile: repository + "/HEAD", encoding: .utf8)
            if let base = Self.base(status, refs: String(decoding: refs.output, as: UTF8.self), mainHead: main) {
                let count = git(["rev-list", "--count", "HEAD", "--not"] + base.exclude + ["--"])
                guard count.status == 0, let commits = Self.lastLine(count.output).flatMap({ Int($0) }) else { return failed(count) }
                result.commits = commits
                result.notOn = commits > 0 ? base.name : nil
            }
        }
        if result.commits > 0 {
            // Plumbing, since `git log` can be set to check signatures.
            let head = git(["rev-list", "--timestamp", "--max-count=1", "HEAD", "--"])
            if head.status == 0, let time = Self.lastLine(head.output)?.split(separator: " ").first.flatMap({ TimeInterval($0) }) {
                result.changed = max(result.changed ?? .distantPast, Date(timeIntervalSince1970: time))
            }
        }
        return result
    }

    /// Those of `heads` no other one contains.
    func independent(_ root: String, _ heads: [String]) -> [String]? {
        let run = BoundedProcessRunner.run(path, Self.arguments(root, ["merge-base", "--independent"] + heads), timeout: timeout,
                                           maxOutputBytes: 1024 * 1024, environment: Self.confined(to: root))
        guard run.status == 0 else { return nil }
        return String(decoding: run.output, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// What the branch's commits are counted against. Commits on any remote
    /// branch are pushed, whichever branch that is. Without an upstream the
    /// default branch counts too, and `name` says so, since after a squash
    /// merge "not pushed" would mislead. Nil when there is nothing to compare
    /// with, as in a repository with one branch and no remote. `mainHead` is
    /// the main checkout's HEAD, for a default branch with a name of its own.
    static func base(_ status: ReviewStatus, refs: String, mainHead: String? = nil) -> (exclude: [String], name: String?)? {
        var known = Set<String>()
        var defaults: [String: String] = [:]
        for line in refs.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            guard let ref = parts.first, ref.hasPrefix("refs/") else { continue }
            known.insert(ref)
            let folders = ref.split(separator: "/")
            if ref.hasPrefix("refs/remotes/"), folders.count == 4, folders[3] == "HEAD", parts.count > 1 {
                defaults[String(folders[2])] = parts[1].split(separator: "/").dropFirst(3).joined(separator: "/")
            }
        }
        let hasRemote = known.contains { $0.hasPrefix("refs/remotes/") }
        if status.ahead != nil, let upstream = status.upstream {
            // An upstream can be a branch on this Mac, which is not a push.
            let local = "refs/heads/" + upstream
            return known.contains(local) ? ([local, "--remotes"], upstream) : (["--remotes"], nil)
        }
        let name = defaults["origin"] ?? defaults.sorted { $0.key < $1.key }.first?.value
            ?? ["main", "master"].first { known.contains("refs/remotes/origin/" + $0) || known.contains("refs/heads/" + $0) }
            ?? mainHead.map { $0.trimmingCharacters(in: .newlines).replacingOccurrences(of: "ref: refs/heads/", with: "") }
                .flatMap { known.contains("refs/heads/" + $0) ? $0 : nil }
        guard let name else { return hasRemote ? (["--remotes"], nil) : nil }
        if status.branch == name { return hasRemote ? (["--remotes"], nil) : nil }
        let local = "refs/heads/" + name
        return ((known.contains(local) ? [local] : []) + ["--remotes"], name)
    }

    private static func lastLine(_ output: Data) -> String? {
        String(decoding: output, as: UTF8.self).split(separator: "\n").last.map(String.init)
    }

    /// When a changed file was last written; for a deleted one, its folder.
    static func lastChange(_ paths: [String], in root: String) -> Date? {
        func modified(_ path: String) -> Date? {
            var info = stat()
            guard lstat(path, &info) == 0 else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
        }
        return paths.prefix(2000).compactMap { path in
            let file = root + "/" + path
            return modified(file) ?? modified((file as NSString).deletingLastPathComponent)
        }.max()
    }
}
