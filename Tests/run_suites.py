#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Bento contributors
"""Runs test suites side by side, each in a process of its own, and reports them as one run.

Usage: run_suites.py <test program> [--suite=NAME ...]   (without names, all of them)
BENTO_TEST_JOBS sets how many run at once; the default is half the Mac's cores.
"""
import os
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

# These start first, so that none is left running alone at the end.
SLOWEST = ["recorder", "notch", "agents", "screenshots"]
# A part of the notch suite, for running by itself.
SUBSETS = {"notch-music"}


def run(program, suite):
    """Returns the suite's checks, or None if it failed or ended early, with its output and seconds."""
    start = time.monotonic()
    # Recorder tests count leftovers in the temporary folder, which other runs on this Mac would share.
    with tempfile.TemporaryDirectory(prefix="bt.", dir="/private/tmp", ignore_cleanup_errors=True) as folder:
        done = subprocess.run([program, f"--suite={suite}"], env={**os.environ, "TMPDIR": folder + "/"},
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = done.stdout.decode(errors="replace")
    passed = re.search(r"^TESTS OK \((\d+) checks\)$", output, re.M)
    if done.returncode != 0 or not passed:
        output += f"\n{suite} ended with status {done.returncode}\n"
        passed = None
    return passed and int(passed[1]), output, time.monotonic() - start


def main():
    program, *arguments = sys.argv[1:]
    known = subprocess.run([program, "--list"], check=True, stdout=subprocess.PIPE, text=True).stdout.split()
    suites = [argument.removeprefix("--suite=") for argument in arguments] or [s for s in known if s not in SUBSETS]
    if unknown := [suite for suite in suites if suite not in known]:
        sys.exit(f"Unknown test suites: {' '.join(unknown)}")
    suites = sorted(set(suites), key=lambda s: SLOWEST.index(s) if s in SLOWEST else len(SLOWEST))
    results = {}
    with ThreadPoolExecutor(int(os.environ.get("BENTO_TEST_JOBS") or max(2, os.cpu_count() // 2))) as pool:
        runs = {pool.submit(run, program, suite): suite for suite in suites}
        for finished in as_completed(runs):
            suite, (checks, output, seconds) = runs[finished], finished.result()
            results[suite] = checks
            print(f"  {suite}: {'FAILED' if checks is None else f'{checks} checks'}, {seconds:.0f} s", flush=True)
            if checks is None:
                print(output, flush=True)
    # Some tests time real windows and video, which a busy Mac can upset: those get one more run, alone.
    for suite in [suite for suite in suites if results[suite] is None]:
        results[suite], output, seconds = run(program, suite)
        print(output if results[suite] is None else f"  {suite}: passed when run again alone, {seconds:.0f} s", flush=True)
    if failed := [suite for suite in suites if results[suite] is None]:
        print(f"TESTS FAILED in {len(failed)} of {len(suites)} suites: {' '.join(failed)}")
        sys.exit(1)
    print(f"TESTS OK ({sum(results.values())} checks)")


if __name__ == "__main__":
    main()
