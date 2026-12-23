#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Fails if a locked pub.dev package was published less than 14 days ago.

A stolen maintainer account is usually noticed within days. Security fixes may
be newer: name them in ALLOWED with the reason. Needs the network.
"""
import datetime
import json
import pathlib
import re
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

DAYS = 14
ALLOWED = {}  # "package 1.2.3": "advisory or reason"

ROOT = pathlib.Path(__file__).resolve().parent.parent
ENTRY = re.compile(r'\n  (\w+):\n(?:    .*\n)*?    source: hosted\n    version: "([^"]+)"')


def published(package):
    name, version = package
    with urllib.request.urlopen(f"https://pub.dev/api/packages/{name}/versions/{version}", timeout=30) as answer:
        return datetime.datetime.fromisoformat(json.load(answer)["published"].replace("Z", "+00:00"))


def main():
    text = (ROOT / "pubspec.lock").read_text()
    packages = ENTRY.findall(text)
    if len(packages) != text.count("    source: hosted\n"):
        sys.exit("pubspec.lock has a form this script does not understand")
    now = datetime.datetime.now(datetime.timezone.utc)
    with ThreadPoolExecutor(8) as pool:
        young = [f"{name} {version}" for (name, version), date in zip(packages, pool.map(published, packages))
                 if (now - date).days < DAYS and f"{name} {version}" not in ALLOWED]
    for package in young:
        print(f"{package} is younger than {DAYS} days")
    print(f"{len(packages)} packages checked.")
    sys.exit(bool(young))


if __name__ == "__main__":
    main()
