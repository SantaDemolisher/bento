#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Bento contributors

"""Shows what could break in FILE without any of the SUITEs noticing.

Plants small bugs: every condition gives the opposite answer, and every call or assignment on a line
of its own is left out. They all go into one build of a temporary copy, each waiting for its name in
BENTO_PLANTED_BUG, and the suites run once per bug. The checkout stays as it is.
"""
import argparse
from collections import Counter, namedtuple
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SWITCH = """import Foundation
private nonisolated let plantedBug = ProcessInfo.processInfo.environment["BENTO_PLANTED_BUG"]
@inline(never) nonisolated func bentoPlantedBug(_ name: String) -> Bool { plantedBug == name }
"""
Bug = namedtuple("Bug", "path line start stop leaves_out text")

CONDITION = re.compile(r"(?<![\w.#])(if|guard|while)\b(?! \(?\w+:) ?")
ANSWER = re.compile(r"\breturn ([^\n{]*(?:&&|\|\|)[^\n{]*)$", re.M)
STEP = re.compile(r"^ *((?:self\??\.)?[a-z_][\w.?!]*\([^\n]*\)|[a-z_][\w.?!\[\]]* (?:=|\+=) [^\n]*)$", re.M)
NO_QUESTION = re.compile(r"(let|var|case|if|switch|try|await|true$|false$)\b|#|\w+: ")
NO_STEP = re.compile(r"(return|private|static|fileprivate|init|super|if|guard|fatal|precondition|await|try|case"
                     r"|throw)\b|self\.\w+ = |self = |[a-z]\w*\(.*\) *\{")


def code(source, start, stop):
    """The characters outside strings and comments, with how many brackets are open around each."""
    depth, i, quoted = 0, start, False
    while i < stop:
        c = source[i]
        if quoted:
            quoted = c != '"'
            i += 2 if c == "\\" else 1
        elif source.startswith("//", i):
            i = source.find("\n", i)
            if i < 0:
                return
        else:
            depth -= c in ")]}"
            yield i, c, depth
            depth += c in "([{"
            quoted = c == '"'
            i += 1


def pieces(source, start, stop, mark):
    found = []
    for i, _, depth in code(source, start, stop):
        if depth == 0 and i >= start and source.startswith(mark, i):
            found.append((start, i))
            start = i + len(mark)
    return found + [(start, stop)]


def questions(source, start, stop):
    """The parts of a condition that can be turned around one by one."""
    text = source[start:stop]
    start, stop = start + len(text) - len(text.lstrip()), stop - len(text) + len(text.rstrip())
    text = text.strip()
    if not text or NO_QUESTION.match(text) or "//" in text or text.count("(") != text.count(")"):
        return []
    if all(len(pieces(source, start, stop, mark)) == 1 for mark in (" ? ", "?? ")):
        for mark in ("||", "&&"):
            parts = pieces(source, start, stop, mark)
            if len(parts) > 1:
                return [question for part in parts for question in questions(source, *part)]
        closing = (i for i, c, depth in code(source, start, stop) if c == ")" and depth == 0)
        if text[0] == "(" and next(closing) == stop - 1:
            return questions(source, start + 1, stop - 1)
    return [(start, stop)]


def condition_end(source, start, word):
    for i, c, depth in code(source, start, len(source)):
        if depth == 0 and (source.startswith("else", i) and source[i - 1].isspace() if word == "guard" else c == "{"):
            return i
    return start


def plan(path, source, only=None, skip=None):
    """Every bug that can be planted in one file, without overlaps."""
    found = {}
    for match in CONDITION.finditer(source):
        before = source[source.rfind("\n", 0, match.start()) + 1:match.start()]
        if "//" not in before and before.count('"') % 2 == 0:
            for part in pieces(source, match.end(), condition_end(source, match.end(), match[1]), ","):
                found |= {place: False for place in questions(source, *part)}
    for match in ANSWER.finditer(source):
        found |= {place: False for place in questions(source, *match.span(1))}
    for match in STEP.finditer(source):
        text = match[1]
        # The first value of a constant can't be left out, and a line inside a longer expression isn't a step.
        first_value = re.match(r"\w+(?= = )", text)
        before, after = source[:match.start()].rstrip(), source[match.end():].lstrip()
        if (NO_STEP.match(text) or "//" in text or any(text.count(a) != text.count(b) for a, b in ("()", "{}", "[]"))
                or first_value and re.search(rf"\b(let|var) (\w+, )*{first_value[0]}(: [^=\n{{]*)?$", source, re.M)
                or not re.search(r'[{})\w"\]!?:]$', before) or after[:1] in tuple(".?:&|+-")):
            continue
        found[match.span(1)] = True
    functions = None
    if only:
        spans = [(match.start(), source.find("\n    }\n", match.start()))
                 for match in re.finditer(r"^    [\w@() ]*\b(?:func|init)\b", source, re.M)]
        functions = [span for span in spans if re.search(only, source[slice(*span)])]
    bugs, end = [], 0
    for (start, stop), leaves_out in sorted(found.items()):
        text = source[start:stop]
        if (start >= end and not (skip and re.search(skip, text))
                and (functions is None or any(a <= start < b for a, b in functions))):
            bugs.append(Bug(path, source.count("\n", 0, start) + 1, start, stop, leaves_out, " ".join(text.split())))
            end = stop
    return bugs


def name(bug):
    return f"{Path(bug.path).stem}:{bug.start}"


def planted(source, bugs):
    for bug in reversed(bugs):
        text, switch = source[bug.start:bug.stop], f'bentoPlantedBug("{name(bug)}")'
        text = f"if !{switch} {{ {text} }}" if bug.leaves_out else f"({switch} != ({text}))"
        source = source[:bug.start] + text + source[bug.stop:]
    return source


def culprits(bugs, path, line, message):
    """The bugs nearest to a compiler error. A missing return is reported below the bug, at the closing brace."""
    beside = [] if "missing return" in message else [0, -1, 1, -2, 2, -3, 3]
    for distance in [*beside, *range(0, -41, -1)]:
        if hits := [bug for bug in bugs if (bug.path, bug.line) == (path, line + distance)]:
            return hits
    raise SystemExit(f"{path}:{line}: {message}")


def build(copy, bugs, sources, suites):
    """Leaves out the bugs that don't compile, until the rest do."""
    (copy / "Sources/Bento/Support/PlantedBug.swift").write_text(SWITCH)
    while True:
        for path, source in sources.items():
            (copy / path).write_text(planted(source, [bug for bug in bugs if bug.path == path]))
        done = subprocess.run(["./build.sh", *("--test-suite=" + suite for suite in suites)], cwd=copy,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
        errors = set(re.findall(r"(Sources/Bento/\S+?\.swift):(\d+):\d+: error: (.*)", done.stdout))
        if not errors:
            if "TESTS OK" not in done.stdout:
                raise SystemExit("The suites fail without a bug:\n" + done.stdout[-3000:])
            return bugs
        broken = {bug for path, line, message in errors for bug in culprits(bugs, path, int(line), message)}
        bugs = [bug for bug in bugs if bug not in broken]
        print(f"{len(broken)} bugs don't compile, {len(bugs)} left", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("suites", metavar="SUITE[,SUITE]")
    parser.add_argument("files", metavar="FILE", nargs="+")
    parser.add_argument("--only", metavar="REGEX", help="only in functions that contain this")
    parser.add_argument("--skip", metavar="REGEX", help="not in code like this, which a test copies and rewrites")
    parser.add_argument("--jobs", type=int, default=max(2, os.cpu_count() // 2))
    options = parser.parse_args()
    suites = options.suites.split(",")
    sources = {path: (ROOT / path).read_text() for path in options.files}
    bugs = [bug for path, source in sources.items() for bug in plan(path, source, options.only, options.skip)]

    with tempfile.TemporaryDirectory(prefix="bento-bugs-") as temporary:
        copy = Path(temporary)
        # APFS clones take no space, and what was already compiled is used again.
        tracked = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT, text=True).split("\0")
        for entry in sorted({path.split("/")[0] for path in tracked if path} | {"build/objects/tests"}):
            (copy / entry).parent.mkdir(parents=True, exist_ok=True)
            if (ROOT / entry).exists():
                subprocess.run(["/bin/cp", "-cRp", ROOT / entry, copy / entry], check=True)
        bugs = build(copy, bugs, sources, suites)
        print(f"Trying {len(bugs)} bugs", flush=True)

        def fails(bug, suite):
            try:
                return subprocess.run(["build/metrics-tests", "--suite=" + suite], cwd=copy, timeout=240,
                                      env={**os.environ, "BENTO_PLANTED_BUG": name(bug)},
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode != 0
            except subprocess.TimeoutExpired:
                return True

        def caught(bug):  # twice, because a busy Mac can upset a test too
            return any(fails(bug, suite) and fails(bug, suite) for suite in suites)

        with ThreadPoolExecutor(options.jobs) as pool:
            missed = [bug for bug, seen in zip(bugs, pool.map(caught, bugs)) if not seen]
    for bug in missed:
        print(f"{bug.path}:{bug.line}: nothing notices {'without' if bug.leaves_out else 'the opposite of'} {bug.text}")
    total, unnoticed = Counter(bug.path for bug in bugs), Counter(bug.path for bug in missed)
    for path in sources:
        print(f"{path}: {total[path] - unnoticed[path]} of {total[path]} noticed")


if __name__ == "__main__":
    main()
