// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

enum UpdateInstallerRollbackTests {
    static func run(_ suite: TestSuite) {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        do {
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            // Only the file moves are real. The image, signature and Launch
            // Services commands operate on plain fixture directories.
            var script = UpdateInstallerSupport.installerScript()
            let commands = [
                "/usr/bin/hdiutil": #"if [ "$1" = attach ]; then mkdir "$6/Bento.app" && echo new > "$6/Bento.app/version"; fi"#,
                "/usr/bin/codesign": "exit 0",
                "/usr/libexec/PlistBuddy": "echo 2.0.0",
                "/usr/bin/open": #"""
                    version=$(cat "$1/version") || exit 1
                    echo "$version" >> "$FIXTURE/launches"
                    [ "$version" != new ] || [ "$REJECT_NEW" = 0 ]
                    """#,
                "/usr/bin/id": "echo 501",
                "/usr/bin/sudo": "exit 1",
                "/bin/launchctl": "exit 1",
            ]
            for (command, body) in commands {
                let stub = root.appendingPathComponent(URL(fileURLWithPath: command).lastPathComponent)
                try ("#!/bin/sh\n" + body + "\n").write(to: stub, atomically: true, encoding: .utf8)
                try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
                script = script.replacingOccurrences(of: command, with: UpdateInstallerSupport.shellSingleQuoted(stub.path))
            }
            for (name, rejectsLaunch, locked) in [("Bento.app", true, false), ("My copy.app", false, false), ("My copy.app", false, true)] {
                let folder = root.appendingPathComponent(UUID().uuidString)
                let app = folder.appendingPathComponent(name)
                let canonical = folder.appendingPathComponent("Bento.app")
                let marker = folder.appendingPathComponent("result")
                try manager.createDirectory(at: app, withIntermediateDirectories: true)
                try "old".write(to: app.appendingPathComponent("version"), atomically: true, encoding: .utf8)
                let saved = ["update-old.stable.app", "update-new"].map { app.appendingPathExtension($0) }
                for file in saved {
                    try "keep".write(to: file, atomically: true, encoding: .utf8)
                }
                if app != canonical {
                    try manager.createDirectory(at: canonical, withIntermediateDirectories: true)
                    try "other".write(to: canonical.appendingPathComponent("version"), atomically: true, encoding: .utf8)
                }
                // Moving a folder elsewhere needs the right to write in it. An app another user owns gives none.
                if locked { try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.path) }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", script, "fixture", app.path, folder.appendingPathComponent("disk").path,
                                     "99999999", marker.path, "", "2.0.0"]
                process.environment = ["PATH": "/usr/bin:/bin", "TMPDIR": folder.path, "FIXTURE": folder.path,
                                       "REJECT_NEW": rejectsLaunch ? "1" : "0"]
                try process.run()
                process.waitUntilExit()
                let left = try manager.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".bento-update.") }
                for name in left {
                    try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent(name).path)
                }
                suite.expect(locked || left.isEmpty, "the updater leaves nothing of its own behind: \(left)")
                func read(_ url: URL) throws -> String {
                    try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let kept = try saved.map { try read($0) }
                suite.expect(kept == ["keep", "keep"], "the updater preserves unrelated staging and backup names")
                let verdict = try read(marker)
                let launches = try read(folder.appendingPathComponent("launches"))
                let installed = try read(app.appendingPathComponent("version"))
                let neighbor = try read(canonical.appendingPathComponent("version"))
                if rejectsLaunch {
                    suite.expect(verdict == "fail-relaunch" && launches == "new\nold" && installed == "old",
                                 "a rejected relaunch restores and opens the original copy and records the failure")
                } else {
                    suite.expect(verdict == "ok" && launches == "new" && installed == "new" && neighbor == "other",
                                 "updating a renamed copy preserves its neighbor, whoever owns the copy")
                }
            }
        } catch {
            suite.expect(false, "installer rollback fixture: \(error)")
        }
    }
}
