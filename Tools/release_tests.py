#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Bento contributors

"""Plan or run Bento's release tests for the committed changes since BASE."""
import argparse
import ast
from collections import defaultdict
from pathlib import Path
import os
import plistlib
import re
import runpy
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
RUNNER = "Tests/MetricsTests.swift"

# Integration coverage beyond tests that mention the changed source directly.
# Keys are feature directories under Services or UI. Unlisted areas get a full run.
AREAS = {
    "AgentSessions": "agent-sessions agent-source-app agents",
    "AgentUsage": "agents ai-usage",
    "AutoClicker": "pointer-input utilities",
    "AutoQuit": "app-management",
    "CleaningMode": "keyboard pointer-input",
    "DockClick": "dock-autohide pointer-input",
    "FocusFollowsMouse": "focus window-layout",
    "MouseAcceleration": "pointer-input",
    "MouseButtons": "pointer-input",
    "MouseClickDebounce": "pointer-input",
    "MouseExceptions": "pointer-input scroll-speed linear-scroll",
    "MouseNavigation": "pointer-input",
    "MiddleClick": "pointer-input",
    "ManagedDownloads": "file-tools",
    "Panel": "menubar pin features",
    "RadialMenu": "utilities settings",
    "Setup": "onboarding duplicate-menu-bar-review",
    "AppUpdates": "app-updates updates",
    "Audio": "mixer audio-priority speaker-volume",
    "Bluetooth": "connect",
    "CameraPreview": "media notch",
    "Cleaner": "cleaner storage",
    "Clipboard": "clipboard transient-paste",
    "CommandBar": "command-bar launcher-search",
    "DiskImageInstaller": "app-management",
    "Display": "display-restoration speaker-volume software-dimming",
    "DockPreview": "dock-autohide window-layout",
    "FanControl": "charging metrics",
    "FileTools": "file-tools media-layout shelf",
    "Finder": "file-tools utilities",
    "Focus": "focus",
    "Home": "home routine-settings",
    "Homebrew": "app-management homebrew-filter uninstaller",
    "KeyboardDebounce": "pointer-input keyboard",
    "KillProcess": "force-quit utilities",
    "Launcher": "launcher launcher-search command-bar",
    "Media": "media media-layout",
    "MenuBar": "menubar pin metrics",
    "Metrics": "metrics",
    "Notch": "notch",
    "PortManager": "network utilities",
    "Power": "charging metrics keep-awake",
    "QuickLauncher": "launcher launcher-search",
    "QuitProtection": "quit-protection",
    "Recorder": "recorder recorder-export recording storage",
    "Scratchpad": "scratchpad storage",
    "Screenshot": "screenshots capture storage",
    "Shelf": "shelf notch media-layout",
    "SiteSearch": "launcher-search command-bar",
    "Snippets": "utilities transient-paste",
    "SpacesOrder": "spaces-order",
    "SuperKey": "keyboard pointer-input shortcut-claims",
    "Switcher": "switcher switcher-model window-layout",
    "SystemMonitor": "metrics",
    "Uninstall": "uninstaller app-management",
    "Update": "updates app-updates",
    "Wallpaper": "wallpaper",
    "WiFi": "network",
    "WindowLayout": "window-layout switcher-model",
}

# Some folders host several features. Route their named components, leaving
# shared entry points (SettingsView, MenuPanelView, QuickToolHotkey) on full.
COMPONENTS = {
    "Agent": "agents ai-usage agent-sessions", "Claude": "agents ai-usage", "Codex": "agents ai-usage",
    "NotchAgent": "notch agents ai-usage", "NotchFile": "notch shelf media-layout",
    "NotchMusic": "notch-music", "Notch": "notch",
    "ScreenCapture": "capture screenshots", "Screenshot": "screenshots capture",
    "ScreenRecorder": "recorder recorder-export recording", "RecentCapture": "screenshots storage shelf",
    "Charging": "charging", "FanControl": "charging metrics", "Mixer": "mixer",
    "Shelf": "shelf notch media-layout", "Clipboard": "clipboard", "PanelClipboard": "clipboard",
    "QuickLauncher": "launcher launcher-search", "CommandBar": "command-bar launcher-search",
    "QuickToggles": "utilities", "Scratchpad": "scratchpad storage", "KeepAwake": "keep-awake",
    "Brightness": "display-restoration software-dimming", "Bluetooth": "connect",
    "AppUpdates": "app-updates updates", "HomeRoutine": "home routine-settings",
    "Switcher": "switcher switcher-model", "WindowLayout": "window-layout",
    "Mouse": "pointer-input", "SuperKey": "pointer-input keyboard", "TextSnippet": "utilities",
    "Wallpaper": "wallpaper", "QuitProtection": "quit-protection", "URLCleaner": "repository clipboard",
    "Homebrew": "homebrew-filter app-management", "Uninstaller": "uninstaller",
}


def feature_suites(file):
    parts = file.parts
    if file.suffix != ".swift" or len(parts) < 5 or parts[:2] != ("Sources", "Bento") or parts[2] not in {"Services", "UI"}:
        return set()
    area = parts[3]
    result = set(AREAS.get(area, "").split())
    if area in {"Settings", "MenuPanel", "QuickTools", "Notch"}:
        for prefix, names in COMPONENTS.items():
            if file.stem.startswith(prefix):
                result.update(names.split())
                if area == "Settings":
                    result.update(("settings", "settings-links"))
                break
    return result


# The release always exercises the updater and the repository contracts, including
# resource references, the shipped changelog and upstream separation.
BASELINE = {"repository", "updates"}
RELEASE_TOOLS = {"Tools/release.sh", "Tools/release_tests.py", "Tests/ReleaseTestSelectionTests.py", "Tests/run_suites.py"}
SHARED = {RUNNER, "Tests/run_suites.py", "Tests/generate_sources.py", "Tests/ChargePolicyAssertions.swift",
          "Tests/mutation_checks.py", "build.sh", "Package.swift"}
EXTRAS = {
    "Tests/PreferenceCleanupTests.sh": ["Tests/PreferenceCleanupTests.sh"],
    "Tests/DeveloperInstallIsolationTests.sh": ["Tests/DeveloperInstallIsolationTests.sh"],
    "Tests/FileToolsConverterTests.py": [sys.executable, "Tests/FileToolsConverterTests.py"],
}
CONVERTER = "Resources/FileTools/converter.py"


def test_index():
    """Follow the runner's test types, including tests invoked by another test."""
    registry = (ROOT / RUNNER).read_text().split("var selected =", 1)[0]
    matches = list(re.finditer(r'^\s*\("([\w-]+)", \{', registry, re.M))
    if not matches:
        raise ValueError("Could not read the Swift suite registry")
    tokens = re.compile(r'\b[A-Z][A-Za-z0-9_]*\b')
    declarations = re.compile(r'^(?:(?:private|final|indirect) )*(?:enum|class|struct|protocol) (\w+)', re.M)
    defining = defaultdict(set)
    references = {}
    for file in (ROOT / "Tests").glob("*.swift"):
        path = file.relative_to(ROOT).as_posix()
        if path == RUNNER:
            continue
        body = file.read_text()
        for name in declarations.findall(body):
            defining[name].add(path)
        references[path] = set(tokens.findall(body))

    owners = defaultdict(set)
    tested_names = defaultdict(set)
    for index, match in enumerate(matches):
        suite = match[1]
        end = matches[index + 1].start() if index + 1 < len(matches) else len(registry)
        pending = set(tokens.findall(registry[match.end():end]))
        seen = set()
        while pending:
            name = pending.pop()
            if name in seen:
                continue
            seen.add(name)
            for path in defining.get(name, ()):
                if suite not in owners[path]:
                    owners[path].add(suite)
                    pending.update(references[path] - seen)
        for name in seen:
            tested_names[name].add(suite)

    # Mutation fixtures explicitly name the production file and the suite that
    # catches its regression, including dependencies across feature boundaries.
    mutations = defaultdict(set)
    for _, suite, path, *_ in runpy.run_path(str(ROOT / "Tests/mutation_checks.py"))["MUTATIONS"]:
        mutations[path].add(suite)
    return owners, tested_names, mutations


def version_only(base, head):
    path = "Resources/Info.plist"
    versions = []
    for rev in (base, head):
        blob = subprocess.run(["git", "show", f"{rev}:{path}"], cwd=ROOT, capture_output=True)
        if blob.returncode:
            return False
        try:
            values = plistlib.loads(blob.stdout)
        except plistlib.InvalidFileException:
            return False
        if not isinstance(values, dict):
            return False
        for key in ("CFBundleVersion", "CFBundleShortVersionString"):
            if key not in values:
                return False
            del values[key]
        versions.append(values)
    return versions[0] == versions[1]


def fixture_changes(base, head):
    """Identify edits confined to the body of an existing generated fixture."""
    def fixtures(revision):
        data = subprocess.run(["git", "show", f"{revision}:Tests/generate_sources.py"],
                              cwd=ROOT, capture_output=True)
        if data.returncode:
            return None, {}
        tree = ast.parse(data.stdout)
        main = next(node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name == "main")
        outputs = {}
        for statement in main.body:
            call = getattr(statement, "value", None)
            if not (isinstance(call, ast.Call) and isinstance(call.func, ast.Name)
                    and call.func.id == "write" and len(call.args) == 2
                    and isinstance(call.args[0], ast.Constant)):
                continue
            name, body = call.args
            if name.value in outputs:
                return None, {}
            labels = set()
            for part in ast.walk(body):
                if isinstance(part, ast.Constant) and isinstance(part.value, str):
                    labels.update(re.findall(r"\bextension (\w+(?:Tests|Contract))\b", part.value))
            outputs[name.value] = ast.dump(body), labels
            # Preserve the output name, position and every statement outside its body.
            call.args[1] = ast.Constant(value=None)
        return ast.dump(tree), outputs

    try:
        before, old = fixtures(base)
        after, new = fixtures(head)
    except (ValueError, SyntaxError, StopIteration):
        return None
    if before is None or before != after or old.keys() != new.keys():
        return None
    changed = set()
    for name in old:
        if old[name] != new[name]:
            if not old[name][1] or old[name][1] != new[name][1]:
                return None
            changed.update(new[name][1])
    return changed


def changed_paths(base, head):
    # Disabling rename detection includes the old and new paths in the union.
    if subprocess.run(["git", "merge-base", "--is-ancestor", base, head], cwd=ROOT,
                      stderr=subprocess.DEVNULL).returncode != 0:
        return None
    data = subprocess.check_output(["git", "diff", "--no-renames", "--name-only", "-z", base, head], cwd=ROOT)
    paths = [os.fsdecode(p) for p in data.split(b"\0") if p]
    if "Resources/Info.plist" in paths and version_only(base, head):
        paths.remove("Resources/Info.plist")  # normal release stamp; covered by baseline and build
    return paths


def selection(paths, index, fixture_types=None):
    if paths is None:
        return None, "previous release is missing or outside this history"
    owners, tested_names, mutations = index
    suites = BASELINE.copy()
    for path in paths:
        file = Path(path)
        if path == "Tests/generate_sources.py" and fixture_types is not None:
            if all(tested_names.get(name) for name in fixture_types):
                for name in fixture_types:
                    suites.update(tested_names[name])
                continue
        if path in SHARED:
            return None, path
        if path in RELEASE_TOOLS or path in EXTRAS or path.startswith("Sources/Bento/Support/Snapshots/"):
            continue
        if (file.suffix == ".md" and (len(file.parts) == 1 or file.parts[0] in {"docs", ".github"})):
            continue
        if path.startswith("Tests/") and path in owners:
            suites.update(owners[path])
        elif area_suites := feature_suites(file):
            suites.update(area_suites)
            suites.update(tested_names.get(file.stem, ()))
        elif path == "Resources/agent-prices.json":
            suites.update(("agents", "ai-usage"))
        elif path == CONVERTER:
            suites.add("file-tools")
        else:
            return None, path
        suites.update(mutations.get(path, ()))
    if "notch" in suites:
        suites.discard("notch-music")  # notch already calls the music suite
    return sorted(suites), None


def commands(paths, index, full=False, fixture_types=None):
    suites, reason = selection(paths, index, fixture_types) if not full else (None, "full run requested")
    flags = ["--test"] if suites is None else ["--test-suite=" + suite for suite in suites]
    steps = []
    if paths is None or RELEASE_TOOLS.intersection(paths) or full:
        steps.extend([["zsh", "-n", "Tools/release.sh"], [sys.executable, "Tests/ReleaseTestSelectionTests.py"]])
    if full or paths is None or CONVERTER in paths or "Tests/FileToolsConverterTests.py" in paths:
        steps.append(EXTRAS["Tests/FileToolsConverterTests.py"])
    if suites is not None:
        for path in sorted(set(paths).intersection(EXTRAS)):
            if path.endswith(".sh"):
                steps.append(EXTRAS[path])
    steps.append(["./build.sh", *flags])  # compile once, then run the union
    return steps, reason


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="previous release tag, or the base commit for a push")
    parser.add_argument("--head", default="HEAD", help="upper endpoint of the diff (preview only)")
    parser.add_argument("--run", action="store_true", help="execute the plan in this checkout")
    parser.add_argument("--full", action="store_true", help="run every suite")
    args = parser.parse_args()
    if args.run and args.head != "HEAD":
        parser.error("--run tests the current checkout")
    paths = changed_paths(args.base, args.head)
    fixtures = fixture_changes(args.base, args.head) if paths and "Tests/generate_sources.py" in paths else None
    steps, reason = commands(paths, test_index(), args.full, fixtures)
    if reason:
        print("Full Swift suite:", reason, flush=True)
    for step in steps:
        print("Release tests:", " ".join(step), flush=True)
        if args.run:
            subprocess.run(step, cwd=ROOT, check=True)


if __name__ == "__main__":
    main()
