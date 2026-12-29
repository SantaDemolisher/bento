// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

@testable import Bento
import Foundation

/// Ready to Check: which checkouts are known, what git says about them, and
/// what the card shows.
enum ReviewQueueTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func run(_ suite: TestSuite) {
        folders(suite)
        savedList(suite)
        unplugged(suite)
        permissions(suite)
        logs(suite)
        statusParsing(suite)
        comparisons(suite)
        sessions(suite)
        card(suite)
        covered(suite)
        realRepositories(suite)
        filters(suite)
    }

    private static func folders(_ suite: TestSuite) {
        let repositories: Set<String> = ["/Users/dev/Code/Bento/.git", "/Users/dev/.git", "/.git"]
        func root(_ path: String) -> String? {
            ReviewCheckout.root(of: path, home: "/Users/dev", exists: repositories.contains)
        }
        suite.expect(root("/Users/dev/Code/Bento/Sources/App") == "/Users/dev/Code/Bento", "a folder belongs to the checkout above it")
        suite.expect(root("/Users/dev/notes") == nil && root("/Users/dev") == nil && root("/Users") == nil,
                     "a repository at the home folder or above is never checked")
        func project(_ root: String, _ gitFile: String?) -> String {
            ReviewCheckout.project(root: root, repository: ReviewCheckout.repository(root: root, gitFile: gitFile))
        }
        suite.expect(project("/w/fix-1234", "gitdir: /Users/dev/Bento/.git/worktrees/fix-1234\n") == "Bento"
                        && project("/w/fix", "gitdir: /srv/tool.git/worktrees/fix\n") == "tool"
                        && project("/w/fix", "gitdir: ../App/.git/worktrees/fix\n") == "App"
                        && project("/w/lib", "gitdir: ../.git/modules/lib\n") == "lib" && project("/w/site", nil) == "site",
                     "a linked worktree goes by its project's name")
    }

    private static func savedList(_ suite: TestSuite) {
        var list = ReviewCheckoutList()
        list.note("/a", agent: .claude, at: now)
        list.note("/a", agent: .codex, at: now.addingTimeInterval(-60))
        suite.expect(list.checkouts == [ReviewCheckout(root: "/a", agent: .claude, seen: now)], "an older sighting changes nothing")
        list.note("/a", agent: .codex, at: now.addingTimeInterval(60))
        suite.expect(list.checkouts.count == 1 && list.checkouts[0].agent == .codex, "the latest agent is the one shown")
        list.note("/old", agent: .claude, at: now.addingTimeInterval(-8 * 86_400))
        list.note("/hidden", agent: .claude, at: now.addingTimeInterval(-90 * 86_400))
        list.note("/ancient", agent: .claude, at: now.addingTimeInterval(-90 * 86_400))
        list.note("/gone", agent: .claude, at: now)
        list.set(\.ignored, to: true, root: "/hidden")
        list.prune(now: now, gone: ["/gone"])
        suite.expect(list.checkouts.map(\.root) == ["/a", "/old", "/hidden"], "removed and long-quiet folders leave, ignored ones stay")
        suite.expect(list.recent(now: now).map(\.root) == ["/a"] && list.recent(now: now, older: true).map(\.root) == ["/old"],
                     "a week divides recent folders from older ones, without the ignored")
        suite.expect(list.recent(now: now, providers: [.claude]).isEmpty && list.recent(now: now, providers: [.codex]).count == 1,
                     "folders of an agent that is off are left out")
        (list.swept, list.sweptRoots) = (now, ["/logs/claude"])
        suite.expect(list.horizon(for: ["/logs/claude"], now: now) == now
                        && list.horizon(for: ["/logs/claude", "/logs/codex"], now: now) == now.addingTimeInterval(-30 * 86_400),
                     "an agent turned on has its older logs read")
        let copy = (try? JSONEncoder().encode(list)).flatMap { try? JSONDecoder().decode(ReviewCheckoutList.self, from: $0) }
        suite.expect(copy == list, "the list survives being saved")
    }

    private static func unplugged(_ suite: TestSuite) {
        var list = ReviewCheckoutList()
        ["/Volumes/Work/app", "/Volumes/Work/hidden", "/Users/dev/app"].forEach { list.note($0, agent: .claude, at: now) }
        list.set(\.ignored, to: true, root: "/Volumes/Work/hidden")
        func gone(_ present: Set<String>) -> Set<String> {
            Set(list.checkouts.map(\.root).filter { !ReviewCheckout.isUnplugged($0, exists: present.contains) })
        }
        list.prune(now: now, gone: gone([]))
        suite.expect(list.checkouts.map(\.root) == ["/Volumes/Work/app", "/Volumes/Work/hidden"] && list.checkouts[1].ignored,
                     "an unplugged disk keeps its projects and which were ignored")
        list.prune(now: now, gone: gone(["/Volumes/Work"]))
        suite.expect(list.checkouts.isEmpty, "a folder missing from a connected disk was removed")
    }

    private static func permissions(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bento-places-\(UUID().uuidString)")
        for name in ["Documents/app", "Documents2/app", "tree"] {
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        let home = AgentLogRoot.canonical(folder).path
        try? FileManager.default.createSymbolicLink(atPath: home + "/link", withDestinationPath: home + "/Documents/app")
        try? Data("gitdir: \(home)/Documents/app/.git/worktrees/tree\n".utf8).write(to: URL(fileURLWithPath: home + "/tree/.git"))
        suite.expect(["/Documents/app", "/link", "/tree"].allSatisfy { ReviewCheckout.asksPermission(home + $0, home: home) }
                        && ReviewCheckout.asksPermission("/Volumes/disk/app", home: home)
                        && !ReviewCheckout.asksPermission(home + "/Documents2/app", home: home),
                     "folders macOS asks about are known, through links and worktrees too")
        var list = ReviewCheckoutList()
        list.note("/a", agent: .claude, at: now)
        func read(asked: Bool) -> Bool { list.checkouts[0].mayBeRead(asked: asked, asking: ["/a"]) }
        suite.expect(!read(asked: false) && read(asked: true), "a guarded folder waits until the person asks")
        list.set(\.allowed, to: true, root: "/a")
        suite.expect(read(asked: false), "once it could be read, opening the list reads it")
        list.set(\.allowed, to: false, root: "/a")
        suite.expect(!read(asked: false) && list.checkouts[0].mayBeRead(asked: false, asking: []), "a refused one waits again, others never do")
        let old = Data(#"{"checkouts":[{"root":"/a","agent":"claude","seen":0,"ignored":true}],"swept":0}"#.utf8)
        suite.expect((try? JSONDecoder().decode(ReviewCheckoutList.self, from: old))?.checkouts.first?.ignored == true, "an older list still opens")
        var off = ReviewCheckoutList(swept: now, sweptRoots: ["/logs"])
        off.note("/kept", agent: .claude, at: now)
        off.note("/ignored", agent: .codex, at: now)
        off.set(\.ignored, to: true, root: "/ignored")
        suite.expect(off.ignored.checkouts.map(\.root) == ["/ignored"] && off.ignored.horizon(for: ["/logs"], now: now) < now.addingTimeInterval(-86_400),
                     "turned off, only the ignored folders stay saved, and turning it on again looks back as at first")
        let card = ReviewCardContent(all: [], skipped: 2, older: 3, expanded: false, showsOlder: false, checking: nil, needsGit: false)
        suite.expect(card.message == nil && card.footer == .more(2), "folders waiting are offered, not called caught up")
    }

    private static func logs(_ suite: TestSuite) {
        let claude = Data("cut\"}\n{\"cwd\":\"/a\"}\n{\"type\":\"user\",\"cwd\":\"/b\"}\n{\"type\":\"summary\",\"input\":{\"cwd\":\"/no\"}}\n".utf8)
        suite.expect(ReviewLogs.lastFolder(claude) == "/b", "Claude's latest own folder counts, not one inside a tool's input")
        let codex = Data(#"{"type":"session_meta","payload":{"note":"\"cwd\":\"/no\"","cwd":"/caf\u00e9 \"x\"","instructions":"cut"#.utf8)
        suite.expect(ReviewLogs.firstFolder(codex) == "/café \"x\"", "a cut-off first line still names its folder in full")
        suite.expect(ReviewLogs.firstFolder(Data(#"{"cwd":"/cut\"#.utf8)) == nil, "a folder cut in half is not used")
    }

    private static func statusParsing(_ suite: TestSuite) {
        let zeros = "N... 100644 100644 100644 1111111 2222222"
        let output = ["warning: could not open 'x/'\nnote: stripped\n# branch.oid 0123456789ab", "# branch.head feat/x",
                      "# branch.upstream origin/feat/x", "# branch.ab +3 -1", "1 .M \(zeros) a file.txt",
                      "2 R. \(zeros) R100 new name", "1 old name", "u UU N... 1 2 3 4 a b c both.txt", "? new.txt", "? nested/"]
            .joined(separator: "\0") + "\0"
        let status = ReviewStatus.parse(Data(output.utf8))
        suite.expect(status == ReviewStatus(commit: "0123456789ab", branch: "feat/x", upstream: "origin/feat/x", ahead: 3,
                                            paths: ["a file.txt", "new name", "both.txt", "new.txt"], nested: ["nested/"]),
                     "every kind of entry is read once, without a rename's old name, and nested repositories apart: \(String(describing: status))")
        suite.expect(ReviewStatus.parse(Data("fatal: not a git repository\n".utf8)) == nil
                        && ReviewStatus.parse(Data("# branch.head main\0".utf8)) == nil, "an error is no status")
    }

    private static func comparisons(_ suite: TestSuite) {
        func base(_ branch: String?, _ refs: [String], upstream: String? = nil, mainHead: String? = nil) -> String {
            var status = ReviewStatus()
            status.branch = branch
            status.upstream = upstream
            status.ahead = upstream == nil ? nil : 2
            guard let base = ReviewGit.base(status, refs: refs.joined(separator: "\n"), mainHead: mainHead) else { return "none" }
            return base.exclude.joined(separator: " ") + " / " + (base.name ?? "not pushed")
        }
        let origin = ["refs/heads/develop ", "refs/heads/x ", "refs/remotes/origin/HEAD refs/remotes/origin/develop",
                      "refs/remotes/origin/develop ", "refs/remotes/origin/main "]
        suite.expect(base("x", origin) == "refs/heads/develop --remotes / develop", "the default branch is looked up, not assumed")
        suite.expect(base("develop", origin) == "--remotes / not pushed", "the default branch's own commits are not pushed")
        suite.expect(base("x", origin, upstream: "origin/x") == "--remotes / not pushed", "with an upstream, commits are not pushed")
        suite.expect(base("x", origin, upstream: "develop") == "refs/heads/develop --remotes / develop", "a local upstream is not a push")
        suite.expect(base("x", ["refs/heads/master ", "refs/heads/x "]) == "refs/heads/master --remotes / master", "no remote compares with the local default")
        let trunk = ["refs/heads/trunk ", "refs/heads/x "]
        suite.expect(base("x", trunk, mainHead: "ref: refs/heads/trunk\n") == "refs/heads/trunk --remotes / trunk"
                        && base("trunk", trunk, mainHead: "ref: refs/heads/trunk\n") == "none", "the main checkout names a default branch of its own")
        suite.expect(base("main", ["refs/heads/main "]) == "none", "one branch and no remote has nowhere to push")
    }

    private static func sessions(_ suite: TestSuite) {
        let working = ReviewSession(provider: .claude, path: "/a", active: true)
        let done = ReviewSession(provider: .claude, path: "/a/moved", active: false)
        let log = ReviewSession(provider: .codex, path: "/logs/1.jsonl", isLog: true, active: true)
        suite.expect(ReviewSession.finished(["1": working], ["1": done]) == [done], "a finished turn is read where it ended")
        suite.expect(ReviewSession.finished(["2": log], [:]) == [log], "a log's turn that left the list has finished")
        suite.expect(ReviewSession.finished(["1": working, "3": done], ["1": working]).isEmpty, "nothing else triggers a check")
        var row = AgentSessionRow(id: "log:/logs/1.jsonl", provider: .codex, project: "x", phase: .working, group: .working,
                                  line: "", symbol: "", since: now)
        suite.expect(ReviewSession.sessions([row]) == ["log:/logs/1.jsonl": log], "a row known from its log keeps the log's path")
        row.projectPath = "/a"
        row.group = .finished
        suite.expect(ReviewSession.sessions([row]).values.first == ReviewSession(provider: .codex, path: "/a", active: false),
                     "a hook session keeps its folder")
    }

    private static func card(_ suite: TestSuite) {
        let checkouts = (0..<8).map { ReviewCheckout(root: "/\($0)", agent: .claude, seen: now) }
        var results = Dictionary(uniqueKeysWithValues: (0..<7).map { index in
            ("/\(index)", ReviewResult(project: "p\(index)", files: 1, changed: now.addingTimeInterval(Double(index))))
        })
        results["/0"] = ReviewResult(project: "clean")
        let rows = ReviewRow.rows(checkouts, results: results, working: ["/3"], sessions: ["/3": "s"])
        suite.expect(rows.map(\.root) == ["/6", "/5", "/4", "/3", "/2", "/1"], "newest first, without clean or unread folders")
        suite.expect(rows.filter(\.working).map(\.sessionID) == ["s"], "only the folder an agent is in is marked Working")
        func content(_ rows: [ReviewRow], older: Int = 0, expanded: Bool = false, showsOlder: Bool = false,
                     checking: Int? = nil, needsGit: Bool = false) -> ReviewCardContent {
            ReviewCardContent(all: rows, older: older, expanded: expanded, showsOlder: showsOlder, checking: checking, needsGit: needsGit)
        }
        suite.expect(content(rows, older: 4).rows.count == 5 && content(rows, older: 4).footer == .showAll(6), "a long list starts short")
        suite.expect(content(rows, older: 4, expanded: true).footer == .older(4)
                        && content(rows, expanded: true, showsOlder: true).footer == .showLess, "older folders come after the whole list")
        suite.expect(content([]).message == .caughtUp && content([], checking: 3).message == .checking(3)
                        && content(rows, needsGit: true).message == .needsGit && content(rows, needsGit: true).rows.isEmpty,
                     "empty, checking and missing git each say so")
        suite.expect(content([]).height == 66 && content(Array(rows.prefix(2)), older: 1).height == 44 + 34 * 2 + 2 + 22,
                     "the height is what the card draws")
        let text = FeatureStrings.reviewQueue
        var row = rows[0]
        (row.result.files, row.result.commits, row.result.notOn) = (6, 1, nil)
        suite.expect(text.summary(row) == "6 files changed · 1 commit not pushed", "a row says what is left")
        (row.result.files, row.result.commits, row.result.notOn) = (0, 3, "develop")
        suite.expect(text.summary(row) == "3 commits not on develop", "commits without an upstream name the default branch")

        let id = reviewRowPrefix + "/Users/dev/app"
        suite.expect(!CommandBarPreferences.acceptsPin(rowID: id) && !CommandBarPreferences.acceptsAlias(rowID: id),
                     "a launcher row named by a path is never saved")
        let domain = "com.sachinmitra.bento.tests.review-queue"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        for (key, value) in Defaults.registeredDefaults where key.hasPrefix("notch") { defaults.set(value, forKey: key) }
        for feature in [AppFeature.agentUsage, .notchAgents] { defaults.set(true, forKey: feature.availabilityKey) }
        defaults.set(false, forKey: DefaultsKey.notchAgentsEnabled)
        suite.expect(!NotchAgentSupport.reviewShows(in: defaults), "it is off with the AI section, whatever the menu shows")
        defaults.set(true, forKey: DefaultsKey.notchAgentsEnabled)
        suite.expect(NotchAgentSupport.reviewShows(in: defaults), "it is on with the AI section")
        defaults.set("review", forKey: DefaultsKey.notchAgentsHiddenCards)
        suite.expect(!NotchAgentSupport.reviewShows(in: defaults), "and off with its card")

        let tiles = NotchAgentSupport.tiles(cards: [.spend, .review, .models], providers: [.claude], reviewHeight: 120)
        let page = NotchAgentSupport.rows(tiles, width: 424)
        suite.expect(page.map { $0.map(\.card) } == [[.spend], [.review], [.models]] && NotchAgentSupport.height(of: page[1]) == 120,
                     "the card takes the island's width at its own height")
    }

    private static func covered(_ suite: TestSuite) {
        func result(_ head: String, files: Int = 0, detached: Bool = false, repository: String = "r") -> ReviewResult {
            ReviewResult(project: "p", detached: detached, files: files, commits: 2, repository: repository, head: head)
        }
        var results = ["/tip": result("c"), "/review": result("c", detached: true), "/base": result("b"),
                       "/dirty": result("b", files: 1), "/other": result("b", repository: "s")]
        ReviewResult.markCovered(&results) { _, heads in heads == ["b", "c"] ? ["c"] : heads }
        suite.expect(results.filter { !$0.value.coveredBy.isEmpty }.map(\.key).sorted() == ["/base", "/review"],
                     "a clean worktree another one contains is left out; changes, tips and other repositories stay")
        let checkouts = results.keys.sorted().map { ReviewCheckout(root: $0, agent: .claude, seen: now) }
        suite.expect(ReviewRow.rows(checkouts, results: results, working: ["/base"]).map(\.root).sorted() == ["/base", "/dirty", "/other", "/tip"],
                     "one an agent is working in still shows")
        suite.expect(ReviewRow.rows(checkouts.filter { $0.root != "/tip" }, results: results).map(\.root).sorted()
                        == ["/base", "/dirty", "/other", "/review"], "once the one with their commits is not listed, both show again")
        ReviewResult.markCovered(&results) { _, _ in nil }
        suite.expect(results["/tip"]?.coveredBy == [], "when git can't say, nothing more is hidden")
    }

    private static func git(_ suite: TestSuite, _ path: String, home: URL, _ arguments: [String], at root: String, mayFail: Bool = false) {
        let identity = ["-C", root, "-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false"]
        let result = BoundedProcessRunner.run(path, identity + arguments, timeout: 20, maxOutputBytes: 4096,
                                              environment: ["HOME": home.path, "PATH": "/usr/bin:/bin"])
        suite.expect(mayFail || result.status == 0, "git \(arguments): \(String(decoding: result.output, as: UTF8.self))")
    }

    /// A repository's own filter programs, set in its config or in a file that
    /// config includes, never run, and nothing in the repository changes.
    private static func filters(_ suite: TestSuite) {
        guard let path = ReviewGit.locate() else { return suite.expect(false, "git is needed for this test") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bento-filters-\(UUID().uuidString)")
        let repo = folder.appendingPathComponent("App").path, ran = folder.appendingPathComponent("ran").path
        defer { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        func git(_ arguments: String..., mayFail: Bool = false) { self.git(suite, path, home: folder, arguments, at: repo, mayFail: mayFail) }
        func write(_ path: String, _ text: String) { try? Data(text.utf8).write(to: URL(fileURLWithPath: path)) }
        /// Gives the tracked files a new date with the same text.
        func touch(_ seconds: Double) {
            for name in ["a.clean", "a.process", "a.odd"] {
                try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(seconds)], ofItemAtPath: repo + "/" + name)
            }
        }
        func contents() -> [String: Data] {
            let names = FileManager.default.enumerator(atPath: repo)?.compactMap { $0 as? String } ?? []
            return Dictionary(uniqueKeysWithValues: names.map { ($0, FileManager.default.contents(atPath: repo + "/" + $0) ?? Data()) })
        }
        func programsRun() -> Set<String> {
            Set((try? String(contentsOfFile: ran, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? [])
        }
        git("init", "-q", "-b", "main")
        for name in ["a.clean", "a.process", "a.odd"] { write(repo + "/" + name, "text") }
        write(repo + "/.gitattributes", "*.clean filter=one\n*.process filter=two\n*.odd filter=o=d.d\n")
        git("add", ".")
        git("commit", "-qm", "one")
        let script = folder.appendingPathComponent("filter.sh").path
        write(script, "#!/bin/sh\necho $1 >> '\(ran)'\ntouch .git/left-behind\n[ $1 = process ] && exit 1\ncat\n")
        chmod(script, 0o755)
        git("config", "filter.one.clean", script + " clean")
        git("config", "filter.one.required", "true")
        git("config", "filter.o=d.d.clean", script + " odd")
        write(folder.path + "/included", "[filter \"two\"]\n\tprocess = \(script) process\n")
        git("config", "include.path", folder.path + "/included")

        touch(-500)
        git("status", "--porcelain", mayFail: true)
        suite.expect(programsRun() == ["clean", "process", "odd"], "plain git does run all three: \(programsRun())")
        try? FileManager.default.removeItem(atPath: ran)
        touch(-400)
        let before = contents()
        let result = ReviewGit(path: path, timeout: 20).check(repo)
        suite.expect(result.problem == nil && result.branch == "main" && result.files == 0, "the repository is still read: \(result)")
        suite.expect(programsRun().isEmpty, "no filter program runs: \(programsRun())")
        suite.expect(contents() == before, "a check leaves every file, .git included, as it was")

        // Git gets a name with accents or broken bytes spelled differently, so it can't be switched off.
        let config = (try? Data(contentsOf: URL(fileURLWithPath: repo + "/.git/config"))) ?? Data()
        for name in [Data("caf\u{e9}".utf8), Data("cafe\u{301}".utf8), Data([0x65, 0xFF])] {
            let filter = Data("[filter \"".utf8) + name + Data("\"]\n\tclean = \(script) clean\n".utf8)
            try? (config + filter).write(to: URL(fileURLWithPath: repo + "/.git/config"))
            try? (Data("*.clean filter=".utf8) + name + Data("\n".utf8)).write(to: URL(fileURLWithPath: repo + "/.gitattributes"))
            touch(-300)
            let result = ReviewGit(path: path, timeout: 20).check(repo)
            suite.expect(result.problem == .failed && programsRun().isEmpty,
                         "a filter named \(Array(name)) keeps the folder unread: \(result), ran \(programsRun())")
        }
    }

    /// Real git, in a folder of its own.
    private static func realRepositories(_ suite: TestSuite) {
        suite.expect(ReviewGit.locate(selected: nil, isExecutable: { $0 == "/usr/bin/git" }) == nil,
                     "the stand-in that asks to install the developer tools is never used")
        guard let path = ReviewGit.locate() else { return suite.expect(false, "git is needed for this test") }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bento-review-\(UUID().uuidString)")
        let repo = folder.appendingPathComponent("App").path
        defer { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        func git(_ arguments: String..., at root: String) { self.git(suite, path, home: folder, arguments, at: root) }
        func write(_ name: String, _ text: String, at root: String) {
            try? Data(text.utf8).write(to: URL(fileURLWithPath: root + "/" + name))
        }
        let reader = ReviewGit(path: path, timeout: 20)
        git("init", "-q", "-b", "trunk", at: repo)
        write("a.txt", "one", at: repo)
        suite.expect(reader.check(repo).files == 1 && reader.check(repo).problem == nil, "a repository without commits is read")
        git("add", ".", at: repo)
        git("commit", "-qm", "one", at: repo)
        suite.expect(reader.check(repo).files == 0 && reader.check(repo).commits == 0, "a clean repository has nothing to check")

        let local = repo + "/local"
        git("worktree", "add", "-q", "-b", "fix", local, at: repo)
        suite.expect(reader.check(repo).files == 0, "a worktree inside the repository is no change to it")
        try? FileManager.default.createDirectory(atPath: local + "/head", withIntermediateDirectories: true)
        write("head/x.html", "x", at: local)
        git("add", ".", at: local)
        git("commit", "-qm", "local", at: local)
        let fix = reader.check(local)
        suite.expect(fix.problem == nil && fix.commits == 1 && fix.notOn == "trunk",
                     "without a remote, and with a folder named head, a commit is found: \(fix)")
        git("worktree", "remove", "--force", local, at: repo)
        git("branch", "-qD", "fix", at: repo)
        git("init", "-q", repo + "/newapp", at: repo)
        write("newapp/app.js", "x", at: repo)
        suite.expect(reader.check(repo).files == 1, "a new repository made inside this one is new work")
        try? FileManager.default.removeItem(atPath: repo + "/newapp")
        try? FileManager.default.createDirectory(atPath: repo + "/lost", withIntermediateDirectories: true)
        suite.expect(reader.check(repo + "/lost").problem == .failed, "a checkout that lost its .git is not taken for the one around it")
        try? FileManager.default.removeItem(atPath: repo + "/lost")
        let hub = folder.appendingPathComponent("hub").path
        git("clone", "-q", "--bare", repo, hub + "/.bare", at: repo)
        write(".git", "gitdir: ./.bare\n", at: hub)
        git("worktree", "add", "-q", "-b", "side", hub + "/side", at: hub)
        suite.expect(reader.check(hub).files == 0, "a folder that only holds worktrees has no deleted files")
        suite.expect(reader.check(hub + "/side").problem == nil && reader.check(hub + "/side").files == 0, "its worktrees are read")

        let remote = folder.appendingPathComponent("remote.git").path
        git("clone", "-q", "--bare", repo, remote, at: repo)
        git("remote", "add", "origin", remote, at: repo)
        git("fetch", "-q", at: repo)
        git("remote", "set-head", "origin", "trunk", at: repo)
        let tree = folder.appendingPathComponent("tree").path
        git("worktree", "add", "-q", "--no-track", "-b", "feature", tree, "origin/trunk", at: repo)
        write("b.txt", "two", at: tree)
        git("add", ".", at: tree)
        git("commit", "-qm", "two", at: tree)
        write("c d.txt", "three", at: tree)
        let result = reader.check(tree)
        suite.expect(result.project == "App" && result.branch == "feature" && result.linked && result.files == 1
                        && result.commits == 1 && result.notOn == "trunk" && result.problem == nil,
                     "a worktree's file and commit are found: \(result)")
        suite.expect(abs(result.changed?.timeIntervalSinceNow ?? 999) < 60, "the last change is when it was written")
        git("push", "-q", "origin", "feature", at: tree)
        suite.expect(reader.check(tree).commits == 0, "a branch pushed without an upstream counts as pushed")
        git("branch", "-q", "--set-upstream-to=origin/trunk", at: tree)
        suite.expect(reader.check(tree).commits == 0, "even when it follows another branch")
        write("b.txt", "four", at: tree)
        git("commit", "-qam", "four", at: tree)
        suite.expect(reader.check(tree).commits == 1 && reader.check(tree).notOn == nil, "with an upstream, a commit is not pushed")

        let review = folder.appendingPathComponent("review").path
        git("worktree", "add", "-q", "--detach", review, "feature~1", at: repo)
        git("update-ref", "-d", "refs/remotes/origin/feature", at: repo)
        var results = [tree: reader.check(tree), review: reader.check(review)]
        suite.expect(results[review]?.commits == 1 && results[review]?.detached == true, "a detached worktree is counted too")
        ReviewResult.markCovered(&results, independent: reader.independent)
        suite.expect(results[review]?.coveredBy == [tree] && results[tree]?.coveredBy == [], "git says which worktree contains the other")

        // A file monitor would run a command of the repository's choosing,
        // and a stale index tempts git to rewrite it.
        let ran = folder.appendingPathComponent("ran").path
        write("monitor.sh", "#!/bin/sh\ntouch '\(ran)'\n", at: folder.path)
        chmod(folder.path + "/monitor.sh", 0o755)
        git("config", "core.fsmonitor", folder.path + "/monitor.sh", at: repo)
        write("a.txt", "one", at: repo)
        let index = URL(fileURLWithPath: repo + "/.git/index")
        let before = try? Data(contentsOf: index)
        suite.expect(reader.check(repo).files == 0, "a file rewritten with the same text is no change")
        suite.expect(before != nil && (try? Data(contentsOf: index)) == before, "checking never writes to the repository")
        suite.expect(!FileManager.default.fileExists(atPath: ran), "a repository's file monitor is never run")
        suite.expect(ReviewGit(path: path).check(folder.path).problem == .failed, "a folder git can't read says so")

        let slow = folder.appendingPathComponent("slow.sh").path
        write("slow.sh", "#!/bin/sh\nexec sleep 5\n", at: folder.path)
        chmod(slow, 0o755)
        suite.expect(ReviewGit(path: slow, timeout: 0.3).check(repo).problem == .slow, "a check that takes too long is stopped")

        let logs = folder.appendingPathComponent("logs")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        write("s.jsonl", "{\"cwd\":\"\(tree)/deep\"}\n", at: logs.path)
        let found = ReviewLogs.checkouts([AgentLogRoot(provider: .claude, url: AgentLogRoot.canonical(logs))], since: Date().addingTimeInterval(-60))
        suite.expect(found.map(\.root) == [tree] && found.first?.provider == .claude, "a log leads to its checkout")
        suite.expect(ReviewLogs.checkouts([AgentLogRoot(provider: .claude, url: AgentLogRoot.canonical(logs))],
                                          since: Date().addingTimeInterval(60)).isEmpty, "logs already looked through are skipped")
    }
}
