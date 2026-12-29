# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Bento contributors

import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
planner = runpy.run_path(str(ROOT / "Tools/release_tests.py"))


class ReleaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.index = planner["test_index"]()

    def plan(self, *paths):
        return planner["commands"](paths, self.index)[0]

    def test_fable_patch(self):
        steps = self.plan("Sources/Bento/Services/AgentUsage/AgentClaudeServer.swift",
                          "Tests/AgentClaudeServerTests.swift", "CHANGELOG.md",
                          "Sources/Bento/Support/Snapshots/Snapshots+fable.swift")
        self.assertEqual(steps, [["./build.sh", "--test-suite=agents", "--test-suite=ai-usage",
                                  "--test-suite=repository", "--test-suite=updates"]])

    def test_union_nested_test_owners_and_known_cross_feature_contracts(self):
        step, = self.plan("Tests/ShelfDropRoutingTests.swift", "Sources/Bento/Services/Audio/AppVolumeMixer.swift",
                          "Sources/Bento/UI/Settings/NotchAgentsSettings.swift")
        for suite in ("shelf", "media-layout", "mixer", "settings", "agents", "notch"):
            self.assertIn("--test-suite=" + suite, step)
        self.assertEqual(len(step), len(set(step)))
        self.assertNotIn("--test", step)

    def test_unknown_or_shared_file_widens_whole_run(self):
        for path in ["build.sh", "Tests/generate_sources.py", "Tests/MetricsTests.swift",
                     "Sources/Bento/Core/Defaults.swift", "Sources/Bento/Services/NewFeature/New.swift",
                     "Sources/Bento/Services/AgentUsage/schema.json", "Tests/RemovedTest.swift"]:
            self.assertEqual(self.plan("Tests/AgentClaudeServerTests.swift", path)[-1], ["./build.sh", "--test"])

    def test_focused_fixture_and_missing_history(self):
        paths = ["Tests/generate_sources.py"]
        suites, _ = planner["selection"](paths, self.index, {"ShelfDropRoutingContract"})
        self.assertIn("shelf", suites)
        self.assertIn("media-layout", suites)
        self.assertIsNone(planner["selection"](paths, self.index, {"UnknownContract"})[0])
        self.assertEqual(planner["commands"](None, self.index)[0][-1], ["./build.sh", "--test"])

    def test_standalone_checks_and_release_tooling(self):
        steps = self.plan("Tests/PreferenceCleanupTests.sh", planner["CONVERTER"], "Tools/release.sh")
        self.assertIn(["Tests/PreferenceCleanupTests.sh"], steps)
        self.assertTrue(any("Tests/FileToolsConverterTests.py" in step for step in steps))
        self.assertTrue(any("Tests/ReleaseTestSelectionTests.py" in step for step in steps))
        self.assertIn("--test-suite=file-tools", steps[-1])
        self.assertEqual(planner["commands"]([], self.index, full=True)[0][-1], ["./build.sh", "--test"])

    def test_suite_names_are_runnable(self):
        import re
        registered = set(re.findall(r'^\s*\("([\w-]+)", \{', (ROOT / planner["RUNNER"]).read_text(), re.M))
        for mapping in (planner["AREAS"], planner["COMPONENTS"]):
            for names in mapping.values():
                self.assertLessEqual(set(names.split()), registered)
        self.assertLessEqual(planner["BASELINE"], registered)

    def test_diff_includes_both_sides_of_rename_and_ignores_worktree(self):
        import plistlib
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            env = dict(os.environ, GIT_AUTHOR_NAME="Test", GIT_COMMITTER_NAME="Test",
                       GIT_AUTHOR_EMAIL="test@localhost", GIT_COMMITTER_EMAIL="test@localhost")
            def git(*args):
                subprocess.run(["git", *args], cwd=root, env=env, check=True, capture_output=True)
            git("init", "-q")
            info = root / "Resources/Info.plist"
            info.parent.mkdir()
            values = {"CFBundleVersion": "1", "CFBundleShortVersionString": "1.0"}
            info.write_bytes(plistlib.dumps(values))
            (root / "before").touch()
            git("add", ".")
            git("commit", "-qm", "base")
            git("tag", "base")
            git("mv", "before", "after")
            values["CFBundleVersion"] = "2"
            info.write_bytes(plistlib.dumps(values))
            git("commit", "-qam", "stamp and rename")
            (root / "uncommitted").touch()
            diff = planner["changed_paths"]
            from unittest.mock import patch
            with patch.dict(diff.__globals__, ROOT=root):
                self.assertEqual(diff("base", "HEAD"), ["after", "before"])
                self.assertIsNone(diff("missing", "HEAD"))
                self.assertIsNone(diff("HEAD", "base"))
                values["SomeOtherKey"] = "changed"
                info.write_bytes(plistlib.dumps(values))
                git("commit", "-qam", "metadata")
                self.assertIn("Resources/Info.plist", diff("base", "HEAD"))


class PlantBugsTests(unittest.TestCase):
    SOURCE = """final class Lamp {
    private let level: Int
    init(level: Int) {
        self.level = level
    }
    func press(_ key: String) -> Bool {
        // if key == "off" { return }
        guard isOn || (level > 2 && key != "a||b"), let lamp else { return false }
        lamp.dim(to: level)
        let next = lamp
            .bright(at: level)
        glow = next
        return next == lamp && isOn
    }
}
"""

    def test_each_bug_changes_one_thing_and_only_when_asked(self):
        tool = runpy.run_path(str(ROOT / "Tools/plant_bugs.py"))
        bugs = tool["plan"]("Lamp.swift", self.SOURCE)
        self.assertEqual([(bug.line, bug.leaves_out, bug.text) for bug in bugs], [
            (8, False, "isOn"), (8, False, "level > 2"), (8, False, 'key != "a||b"'),
            (9, True, "lamp.dim(to: level)"), (12, True, "glow = next"),
            (13, False, "next == lamp"), (13, False, "isOn")])
        planted = tool["planted"](self.SOURCE, bugs[2:4])
        self.assertIn('level > 2 && (bentoPlantedBug("Lamp:', planted)
        self.assertRegex(planted, r'(?m)^        if !bentoPlantedBug\("Lamp:\d+"\) \{ lamp.dim\(to: level\) \}$')
        self.assertEqual(planted.count("\n"), self.SOURCE.count("\n"))
        self.assertEqual(tool["plan"]("Lamp.swift", self.SOURCE, only="nothing"), [])
        self.assertEqual(len(tool["plan"]("Lamp.swift", self.SOURCE, skip="isOn")), 5)
        self.assertEqual(tool["culprits"](bugs, "Lamp.swift", 14, "missing return in instance method"), bugs[5:])


class RunSuitesTests(unittest.TestCase):
    """`once` suites go wrong the first time only."""
    PROGRAM = """#!/bin/sh
case "$1" in
--list) echo good fails crashes silent fails-once crashes-once;;
--suite=good) echo 'TESTS OK (5 checks)';;
--suite=fails) echo 'TESTS FAILED (1 of 3):'; exit 1;;
--suite=crashes) echo 'TESTS OK (9 checks)'; kill -SEGV $$;;
--suite=fails-once) [ -e "$0.failed" ] && echo 'TESTS OK (7 checks)' || { touch "$0.failed"; echo 'TESTS FAILED (1 of 7):'; exit 1; };;
--suite=crashes-once) [ -e "$0.crashed" ] && echo 'TESTS OK (7 checks)' || { touch "$0.crashed"; kill -SEGV $$; };;
esac
"""

    def run_suites(self, *suites, **env):
        with tempfile.TemporaryDirectory() as directory:
            program = Path(directory, "program")
            program.write_text(self.PROGRAM)
            program.chmod(0o755)
            # Apple's own Python is the oldest one a release may meet. A
            # release turns retries off for everything it runs, this test too.
            done = subprocess.run(["/usr/bin/python3", str(ROOT / "Tests/run_suites.py"), str(program),
                                   *("--suite=" + suite for suite in suites)], env={**os.environ, "BENTO_TEST_RETRY": "", **env},
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        return done.returncode, done.stdout

    def test_only_a_clean_run_passes(self):
        self.assertEqual(self.run_suites("good")[0], 0)
        for suite in ("fails", "crashes", "silent", "crashes-once", "unknown"):
            status, output = self.run_suites("good", suite)
            self.assertEqual(status, 1, suite)
            self.assertNotIn("TESTS OK (5", output)
        self.assertEqual(self.run_suites()[0], 1)

    def test_a_retry_is_said_out_loud_and_never_happens_in_a_release(self):
        status, output = self.run_suites("good", "fails-once")
        self.assertEqual(status, 0)
        self.assertIn("TESTS RETRIED: fails-once", output)
        self.assertIn("TESTS OK (12 checks)", output)
        self.assertEqual(self.run_suites("good", "fails-once", BENTO_TEST_RETRY="0")[0], 1)
        self.assertIn("export BENTO_TEST_RETRY=0", (ROOT / "Tools/release.sh").read_text())


if __name__ == "__main__":
    unittest.main()
