#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Fails if a locked pub.dev package was published less than 14 days ago.

A stolen maintainer account is usually noticed within days. Security fixes may
be newer: name them in ALLOWED with the reason. Needs the network.

--hold puts young packages back to their newest version that is old enough.
"""
import datetime
import json
import pathlib
import re
import subprocess
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

DAYS = 14
ALLOWED = {}  # "package 1.2.3": "advisory or reason"

ROOT = pathlib.Path(__file__).resolve().parent.parent
ENTRY = re.compile(r'\n  (\w+):\n(?:    .*\n)*?    source: hosted\n    version: "([^"]+)"')


def versions(name):
    """All published versions of a package with their dates, oldest first."""
    with urllib.request.urlopen(f"https://pub.dev/api/packages/{name}", timeout=30) as answer:
        return {entry["version"]: datetime.datetime.fromisoformat(entry["published"].replace("Z", "+00:00"))
                for entry in json.load(answer)["versions"]}


def find_young():
    """(number of locked packages, {young package: newest version old enough})"""
    text = (ROOT / "pubspec.lock").read_text()
    packages = ENTRY.findall(text)
    if len(packages) != text.count("    source: hosted\n"):
        sys.exit("pubspec.lock has a form this script does not understand")
    limit = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=DAYS)
    with ThreadPoolExecutor(8) as pool:
        published = pool.map(versions, [name for name, _ in packages])
    young = {}
    for (name, version), dates in zip(packages, published):
        if dates[version] > limit and f"{name} {version}" not in ALLOWED:
            old = [v for v, date in dates.items() if date <= limit and "-" not in v]
            young[name] = (version, old[-1] if old else None)
    return len(packages), young


def hold(young):
    """Resolves once with overrides. The lockfile keeps the result without them."""
    pubspec = ROOT / "pubspec.yaml"
    original = pubspec.read_text()
    if "dependency_overrides:" in original:
        sys.exit("remove dependency_overrides from pubspec.yaml first")
    try:
        pubspec.write_text(original + "\ndependency_overrides:\n" + "".join(
            f"  {name}: {old}\n" for name, (_, old) in young.items() if old))
        subprocess.run(["flutter", "pub", "get"], cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    finally:
        pubspec.write_text(original)
    subprocess.run(["flutter", "pub", "get"], cwd=ROOT, check=True, stdout=subprocess.DEVNULL)


def main():
    count, young = find_young()
    if young and "--hold" in sys.argv:
        hold(young)
        count, young = find_young()
    for name, (version, old) in young.items():
        print(f"{name} {version} is younger than {DAYS} days; {old} is old enough")
    print(f"{count} packages checked.")
    sys.exit(bool(young))


if __name__ == "__main__":
    main()
