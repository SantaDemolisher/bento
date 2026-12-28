#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Bento contributors
"""Runs test suites side by side, each in a process of its own, and reports them as one run.

Usage: run_suites.py <test program> [--suite=NAME ...]   (without names, all of them)
BENTO_TEST_JOBS sets how many run at once; the default is half the Mac's cores.
Some tests time real windows and video, which a busy Mac can upset, so a suite whose checks
failed gets one more run, alone. A crash never does, and with BENTO_TEST_RETRY=0 nothing does.
"""
import os
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

# These start first, so that none is left running alone at the end.
SLOWEST = ["recorder", "notch", "agents", "screenshots"]
# A part of the notch suite, for running by itself.
SUBSETS = {"notch-music"}


def run(program, suite):
    """Returns the suite's checks, or None if it failed or ended early, with its output, seconds and whether a retry is fair."""
    start = time.monotonic()
    # macOS keeps a program's settings under its name, so each suite runs under one of its own.
    named = f"{program}.{suite}"
    if os.path.exists(named):
        os.unlink(named)
    os.link(program, named)
    try:
        done = subprocess.run([named, f"--suite={suite}"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    finally:
        os.unlink(named)
    output = done.stdout.decode(errors="replace")
    passed = re.search(r"^TESTS OK \((\d+) checks\)$", output, re.M)
    if done.returncode != 0 or not passed:
        output += f"\n{suite} ended with status {done.returncode}\n"
        passed = None
    checks_failed = done.returncode == 1 and re.search(r"^TESTS FAILED \(", output, re.M)
    return passed and int(passed[1]), output, time.monotonic() - start, bool(checks_failed)


def main():
    program, *arguments = sys.argv[1:]
    known = subprocess.run([program, "--list"], check=True, stdout=subprocess.PIPE, text=True).stdout.split()
    suites = [argument.removeprefix("--suite=") for argument in arguments] or [s for s in known if s not in SUBSETS]
    if unknown := [suite for suite in suites if suite not in known]:
        sys.exit(f"Unknown test suites: {' '.join(unknown)}")
    suites = sorted(set(suites), key=lambda s: SLOWEST.index(s) if s in SLOWEST else len(SLOWEST))
    results, retry = {}, []
    with ThreadPoolExecutor(int(os.environ.get("BENTO_TEST_JOBS") or max(2, os.cpu_count() // 2))) as pool:
        runs = {pool.submit(run, program, suite): suite for suite in suites}
        for finished in as_completed(runs):
            suite, (checks, output, seconds, checks_failed) = runs[finished], finished.result()
            results[suite] = checks
            print(f"  {suite}: {'FAILED' if checks is None else f'{checks} checks'}, {seconds:.0f} s", flush=True)
            if checks is None:
                print(output, flush=True)
                if checks_failed and os.environ.get("BENTO_TEST_RETRY") != "0":
                    retry.append(suite)
    for suite in retry:
        results[suite], output, *_ = run(program, suite)
        print(output if results[suite] is None else f"TESTS RETRIED: {suite} failed beside the others and passed alone", flush=True)
    if failed := [suite for suite in suites if results[suite] is None]:
        print(f"TESTS FAILED in {len(failed)} of {len(suites)} suites: {' '.join(failed)}")
        sys.exit(1)
    print(f"TESTS OK ({sum(results.values())} checks)")


if __name__ == "__main__":
    main()
