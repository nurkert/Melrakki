#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Prototype 4: repeats first sync and resume, prints the medians.

    python3 measure.py 150 [--runs 5] [--modes default slim-offload] [--cold]

Every run signs in a new device with an empty database, lets another user send
one real encrypted message into 50 rooms, and resumes. --cold restarts Synapse
before each first sync, so that its caches are empty.
"""
import argparse
import json
import os
import shutil
import statistics
import subprocess
from pathlib import Path

from matrix import compose

BUILD = Path(__file__).resolve().with_name("build")
PROGRAM = BUILD / "sync_speed/bundle/bin/sync_speed"
MODES = ["default", "slim", "offload", "slim-offload", "slim-isolate"]


def step(name, mode, account, folder):
    result = subprocess.run(
        [PROGRAM, name, mode, account, folder], capture_output=True, text=True, timeout=600,
        env={**os.environ, "VODOZEMAC_PATH": f"{BUILD / 'vod'}/"})
    if result.returncode:
        raise SystemExit(f"{name} {mode} failed:\n{result.stdout}{result.stderr}")
    return json.loads(result.stdout.splitlines()[-1]) if name in ("first", "resume") else None


def flatten(result):
    flat = {}
    for key, value in result.items():
        if isinstance(value, dict):
            flat.update({f"{key}.{inner}": v for inner, v in value.items()})
        else:
            flat[key] = value
    return flat


def show(title, runs):
    print(f"\n{title} ({len(runs)} runs): median [min .. max]")
    for key in runs[0]:
        values = [run[key] for run in runs]
        print(f"  {key:26} {statistics.median(values):9.1f}  [{min(values):.1f} .. {max(values):.1f}]")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rooms", type=int)
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--modes", nargs="+", choices=MODES, default=MODES)
    parser.add_argument("--cold", action="store_true")
    options = parser.parse_args()
    account = BUILD / f"account-{options.rooms}.json"
    folder = BUILD / f"run-{options.rooms}"

    for mode in options.modes:
        first, resume = [], []
        for _ in range(options.runs):
            for file in folder.glob("reader.db*"):
                file.unlink()
            if options.cold:
                compose("restart", "synapse")
                compose("up", "-d", "--wait")
            first.append(flatten(step("first", mode, account, folder)))
            step("send", mode, account, folder)
            resume.append(flatten(step("resume", mode, account, folder)))
            step("quit", mode, account, folder)
        state = "cold" if options.cold else "warm"
        show(f"{options.rooms} rooms, {mode}, {state}: first sync", first)
        show(f"{options.rooms} rooms, {mode}, {state}: resume", resume)
    shutil.rmtree(folder)


if __name__ == "__main__":
    main()
