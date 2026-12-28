// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento's hooks in Claude Code's settings, always against a temporary home:
/// a real ~/.claude is never read or written here.
enum AgentHookInstallerTests {
    static func run(_ suite: TestSuite) {
        orderedJSON(suite)
        merging(suite)
        files(suite)
    }

    static func orderedJSON(_ suite: TestSuite) {
        let source = #"{"z":1,"a":{"nested":[true,null,1.50,"x\"yé😀"]},"m":-2e3}"#
        guard let json = try? OrderedJSON.parse(Data(source.utf8)) else {
            suite.expect(false, "ordered JSON reads a document")
            return
        }
        suite.expect(json.members?.map(\.key) == ["z", "a", "m"], "keys keep their order")
        let rendered = json.rendered()
        suite.expect(rendered.contains("1.50") && rendered.contains("-2e3"), "numbers keep their spelling")
        suite.expect(rendered.contains("x\\\"yé😀"), "strings round-trip, unicode included: \(rendered)")
        suite.expect((try? OrderedJSON.parse(Data(rendered.utf8))) == json, "a rendered document reads back the same")
        for bad in ["{", "{\"a\":}", "[1,]", "{\"a\":1}x", "nul", "{\"a\" 1}", "\"\u{01}\""] {
            suite.expect((try? OrderedJSON.parse(Data(bad.utf8))) == nil, "malformed JSON is refused: \(bad)")
        }
    }

    static let paths = AgentHookPaths(folder: URL(fileURLWithPath: "/Users/dev/Library/Application Support/com.sachinmitra.bento/AgentHooks"))

    static func merging(_ suite: TestSuite) {
        let command = paths.command
        let marker = paths.marker
        suite.expect(marker == "com.sachinmitra.bento/AgentHooks/bento-agent-hook", "the marker names this Bento's folder")
        let theirs = #"""
        {
          "model": "opus",
          "hooks": {
            "PreToolUse": [
              {"matcher": "Bash", "hooks": [{"type": "command", "command": "~/bin/guard.sh", "timeout": 30}]}
            ],
            "Stop": [
              {"hooks": [{"type": "command", "command": "say done"}]}
            ]
          },
          "permissions": {"allow": ["Bash(git *)"]}
        }
        """#
        guard let original = try? OrderedJSON.parse(Data(theirs.utf8)),
              let installed = AgentHookInstaller.adding(command: command, marker: marker, to: original) else {
            suite.expect(false, "hooks merge into existing settings")
            return
        }
        suite.expect(installed.members?.map(\.key) == ["model", "hooks", "permissions"], "top-level keys keep their order")
        suite.expect(AgentHookInstaller.status(of: installed, command: command, marker: marker) == .installed,
                     "every event gets Bento's hook")
        let pre = installed["hooks"]?["PreToolUse"]?.elements ?? []
        suite.expect(pre.count == 2 && pre.first?["matcher"]?.stringValue == "Bash"
                        && pre.last?["matcher"]?.stringValue == "*",
                     "the person's own PreToolUse hook stays first, Bento's matches every tool")
        suite.expect(installed["hooks"]?["Stop"]?.elements?.first?["hooks"]?.elements?.first?["command"]?.stringValue == "say done",
                     "the person's Stop hook is untouched")
        suite.expect(installed["hooks"]?["Stop"]?.elements?.last?["matcher"] == nil, "events without matchers get none")
        let twice = AgentHookInstaller.adding(command: command, marker: marker, to: installed)
        suite.expect(twice == installed, "installing again changes nothing")
        guard let removed = AgentHookInstaller.removing(marker: marker, from: installed) else {
            suite.expect(false, "hooks can be removed")
            return
        }
        suite.expect(removed == original, "removing gives back exactly what was there")
        suite.expect(AgentHookInstaller.removing(marker: marker, from: original) == original, "removing when absent changes nothing")

        let bare = AgentHookInstaller.adding(command: command, marker: marker, to: .object([]))
        suite.expect(bare.flatMap { AgentHookInstaller.removing(marker: marker, from: $0) } == .object([]),
                     "settings that had no hooks have none after removal")

        // An older command, or another Bento variant's, is told apart.
        let otherVariant = AgentHookPaths(folder: URL(fileURLWithPath: "/Users/dev/Library/Application Support/com.sachinmitra.bento.dev.ws/AgentHooks"))
        guard let both = AgentHookInstaller.adding(command: otherVariant.command, marker: otherVariant.marker, to: installed) else { return }
        suite.expect(AgentHookInstaller.status(of: both, command: command, marker: marker) == .installed
                        && AgentHookInstaller.status(of: both, command: otherVariant.command, marker: otherVariant.marker) == .installed,
                     "two Bento variants keep their own hooks")
        suite.expect(AgentHookInstaller.removing(marker: marker, from: both).map {
            AgentHookInstaller.status(of: $0, command: otherVariant.command, marker: otherVariant.marker)
        } == .installed, "removing one variant's hooks leaves the other's")
        var partial = installed
        var hooks = partial["hooks"]!
        hooks.set("SessionEnd", nil)
        partial.set("hooks", hooks)
        suite.expect(AgentHookInstaller.status(of: partial, command: command, marker: marker) == .outdated,
                     "a missing event reads as needing an update")
        suite.expect(AgentHookInstaller.status(of: installed, command: "\"/old/path/AgentHooks/bento-agent-hook\"",
                                               marker: marker) == .outdated, "an old command reads as needing an update")
        suite.expect(AgentHookInstaller.status(of: .array([]), command: command, marker: marker) == .unreadable,
                     "settings that are not an object are not touched")
        suite.expect(AgentHookInstaller.adding(command: command, marker: marker,
                                               to: .object([.init(key: "hooks", value: .array([]))])) == nil,
                     "hooks that are not an object are not touched")
    }

    static func files(_ suite: TestSuite) {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent("bento-hook-home-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support/com.sachinmitra.bento.test/AgentHooks")
        let paths = AgentHookPaths(folder: support)
        let helper = home.appendingPathComponent("helper-source")
        try? manager.createDirectory(at: home, withIntermediateDirectories: true)
        try? Data("#!/bin/sh\nexit 0\n".utf8).write(to: helper)
        let installer = AgentHookInstaller(paths: paths, home: home, helperSource: helper)
        let settings = home.appendingPathComponent(".claude/settings.json")

        // No settings file at all.
        suite.expect(installer.status() == .notInstalled, "with no settings file nothing is installed")
        suite.expect((try? installer.install()) != nil, "installing creates the settings file")
        suite.expect(installer.status() == .installed, "the new settings file has Bento's hooks")
        suite.expect(manager.isExecutableFile(atPath: paths.helper.path), "the helper is copied out of the app")
        suite.expect(installer.latestBackup == nil, "a file that did not exist is not backed up")

        // Existing settings with the person's hooks.
        let theirs = "{\n  \"env\": {\"A\": \"1\"},\n  \"hooks\": {\n    \"Stop\": [{\"hooks\": [{\"type\": \"command\", \"command\": \"say hi\"}]}]\n  }\n}\n"
        try? Data(theirs.utf8).write(to: settings)
        chmod(settings.path, 0o640)
        suite.expect((try? installer.install()) != nil, "installing into existing settings works")
        let afterInstall = (try? String(contentsOf: settings, encoding: .utf8)) ?? ""
        suite.expect(afterInstall.contains("say hi") && afterInstall.contains("\"A\": \"1\""), "the person's settings stay")
        suite.expect(afterInstall.hasSuffix("}\n"), "the file keeps its final newline")
        suite.expect(((try? manager.attributesOfItem(atPath: settings.path))?[.posixPermissions] as? NSNumber)?.intValue == 0o640,
                     "the file keeps its permissions")
        suite.expect(installer.latestBackup.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == theirs,
                     "the file is backed up before the change")
        let first = try? Data(contentsOf: settings)
        Thread.sleep(forTimeInterval: 0.002)
        let backup = installer.latestBackup
        suite.expect((try? installer.install()) != nil && (try? Data(contentsOf: settings)) == first,
                     "installing twice leaves the same file")
        suite.expect(installer.latestBackup == backup, "installing again makes no new backup")
        suite.expect((try? installer.remove()) != nil, "removing works")
        let afterRemove = (try? String(contentsOf: settings, encoding: .utf8)) ?? ""
        suite.expect((try? OrderedJSON.parse(Data(afterRemove.utf8))) == (try? OrderedJSON.parse(Data(theirs.utf8))),
                     "removing leaves exactly the person's settings: \(afterRemove)")
        suite.expect(!manager.fileExists(atPath: paths.helper.path), "removing takes the copied helper away")

        // Backups are capped.
        for _ in 0..<8 { try? installer.install(); try? installer.remove() }
        let backups = ((try? manager.contentsOfDirectory(atPath: settings.deletingLastPathComponent().path)) ?? [])
            .filter { $0.contains(".bento-backup-") }
        suite.expect(backups.count == AgentHookInstaller.backupLimit, "only the newest backups are kept: \(backups.count)")

        // A malformed file is never touched.
        let broken = "{ \"hooks\": { \"Stop\": [ } "
        try? Data(broken.utf8).write(to: settings)
        suite.expect(installer.status() == .unreadable, "a malformed settings file reads as unreadable")
        var failure: AgentHookInstaller.Failure?
        do { try installer.install() } catch let error as AgentHookInstaller.Failure { failure = error } catch {}
        suite.expect(failure == .malformed, "installing into a malformed file fails")
        suite.expect((try? String(contentsOf: settings, encoding: .utf8)) == broken, "a malformed file is left as it was")
        suite.expect((try? installer.remove()) == nil && (try? String(contentsOf: settings, encoding: .utf8)) == broken,
                     "removing from a malformed file changes nothing")

        // Settings reached through a link are written where they really are.
        let dotfiles = home.appendingPathComponent("dotfiles/claude-settings.json")
        try? manager.createDirectory(at: dotfiles.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("{}".utf8).write(to: dotfiles)
        try? manager.removeItem(at: settings)
        try? manager.createSymbolicLink(at: settings, withDestinationURL: dotfiles)
        suite.expect((try? installer.install()) != nil, "installing through a linked settings file works")
        suite.expect((try? manager.destinationOfSymbolicLink(atPath: settings.path)) == dotfiles.path,
                     "the link stays a link")
        suite.expect(AgentHookInstaller(paths: paths, home: home, helperSource: helper).status() == .installed,
                     "the linked file holds the hooks")

        // A settings file Bento cannot read is never replaced.
        chmod(dotfiles.path, 0o000)
        suite.expect(installer.status() == .unreadable, "a settings file that cannot be read reads as unreadable")
        suite.expect((try? installer.install()) == nil, "installing over a file that cannot be read fails")
        chmod(dotfiles.path, 0o600)
        suite.expect(AgentHookInstaller(paths: paths, home: home, helperSource: helper).status() == .installed,
                     "the unreadable file was left as it was")

        // Without the helper in the app, nothing is written.
        let missing = AgentHookInstaller(paths: paths, home: home, helperSource: home.appendingPathComponent("nope"))
        try? manager.removeItem(at: dotfiles)
        try? Data("{}".utf8).write(to: dotfiles)
        suite.expect((try? missing.install()) == nil && (try? String(contentsOf: dotfiles, encoding: .utf8)) == "{}",
                     "with no helper to copy, the settings are left alone")

        // The real helper delivers to a socket and spools without one.
        helperDelivery(suite, home: home)
    }

    /// Runs the compiled helper with a hook payload, against a temporary
    /// folder: once with nobody listening (spool), once with a server.
    static func helperDelivery(_ suite: TestSuite, home: URL) {
        let built = URL(fileURLWithPath: "build/bento-agent-hook")
        guard FileManager.default.isExecutableFile(atPath: built.path) else {
            suite.expect(false, "the hook's helper is built for its tests")
            return
        }
        let folder = home.appendingPathComponent("helper-run/AgentHooks")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let helper = folder.appendingPathComponent(AgentHookPaths.helperName)
        try? FileManager.default.copyItem(at: built, to: helper)
        let paths = AgentHookPaths(folder: folder)
        let payload = (try? Data(contentsOf: URL(fileURLWithPath: AgentSessionTests.fixtures + "pre-tool-edit.json"))) ?? Data()

        func runHelper(_ payload: Data = payload) -> (status: Int32, output: Data) {
            let process = Process()
            process.executableURL = helper
            let input = Pipe(), output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = output
            try? process.run()
            input.fileHandleForWriting.write(payload)
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            return (process.terminationStatus, output.fileHandleForReading.readDataToEndOfFile())
        }

        let spooled = runHelper()
        suite.expect(spooled.status == 0 && spooled.output.isEmpty, "the helper exits 0 and prints nothing")
        let lines = AgentHookServer.drainSpool(paths)
        suite.expect(lines.count == 1 && AgentHookEvent.parse(lines[0])?.sessionID == AgentSessionTests.mainID,
                     "with Bento away, the helper spools the event")
        suite.expect(lines.first.map { !String(decoding: $0, as: UTF8.self).contains("tool_input") } == true
                        && AgentHookEvent.parse(lines[0])?.toolName == "Edit",
                     "the spool keeps where the session stands, never what the tool was given")
        // A huge tool input before the fields that say how a call ended.
        let huge = #"{"session_id":"big","hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_input":{"command":""#
            + String(repeating: "x", count: 500_000) + #""},"tool_use_id":"toolu_9","is_interrupt":true}"#
        _ = runHelper(Data(huge.utf8))
        let bigEvent = AgentHookServer.drainSpool(paths).first.flatMap { AgentHookEvent.parse($0) }
        suite.expect(bigEvent?.isInterrupt == true && bigEvent?.toolUseID == "toolu_9",
                     "fields after a huge tool input still reach the spool")

        var received: [Data] = []
        let lock = NSLock()
        let server = AgentHookServer(paths: paths) { line in lock.withLock { received.append(line) } }
        suite.expect(server.start(), "the hook server listens")
        let sent = runHelper()
        let deadline = Date().addingTimeInterval(2)
        while lock.withLock({ received.isEmpty }) && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        server.stop()
        let event = lock.withLock { received.first }.flatMap { AgentHookEvent.parse($0) }
        suite.expect(sent.status == 0 && event?.action?.text() == "Editing NotchView.swift",
                     "with Bento listening, the helper delivers the event over the socket")
        suite.expect(AgentHookServer.drainSpool(paths).isEmpty, "a delivered event is not spooled")
    }
}
