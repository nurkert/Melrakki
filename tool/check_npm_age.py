#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""The npm counterpart of check_package_age.py, for the website.

Fails if a locked package was published less than 14 days ago, does not come from the
npm registry with a checksum, or if site/ allows version ranges or install scripts.
Needs the network. Security fixes may be newer: name them in ALLOWED with the reason.
"""
import datetime
import json
import pathlib
import re
import sys
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

DAYS = 14
ALLOWED = {}  # "package 1.2.3": "advisory or reason"
REGISTRY = "https://registry.npmjs.org/"
SITE = pathlib.Path(__file__).resolve().parent.parent / "site"


def published(name):
    with urllib.request.urlopen(REGISTRY + urllib.parse.quote(name, safe="@"), timeout=30) as answer:
        return json.load(answer)["time"]


def main():
    errors = []
    settings = (SITE / ".npmrc").read_text().split("\n")
    for line in ("ignore-scripts=true", "save-exact=true", f"min-release-age={DAYS}"):
        if line not in settings:
            errors.append(f"site/.npmrc needs the line {line}")
    wanted = json.loads((SITE / "package.json").read_text())
    for kind in ("dependencies", "devDependencies", "optionalDependencies"):
        for name, version in wanted.get(kind, {}).items():
            if not re.fullmatch(r"\d+\.\d+\.\d+", version):
                errors.append(f"site/package.json: {name} needs an exact version, not {version}")

    locked = set()
    for path, entry in json.loads((SITE / "package-lock.json").read_text())["packages"].items():
        if not path:
            continue
        name = entry.get("name") or path.rsplit("node_modules/", 1)[1]
        if not entry.get("resolved", "").startswith(REGISTRY) or not entry.get("integrity", "").startswith("sha512-"):
            errors.append(f"{name} is not locked to the npm registry with a checksum")
        locked.add((name, entry["version"]))

    limit = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=DAYS)
    names = sorted({name for name, _ in locked})
    with ThreadPoolExecutor(8) as pool:
        times = dict(zip(names, pool.map(published, names)))
    for name, version in sorted(locked):
        date = datetime.datetime.fromisoformat(times[name][version].replace("Z", "+00:00"))
        if date > limit and f"{name} {version}" not in ALLOWED:
            errors.append(f"{name} {version} is younger than {DAYS} days")
    print("\n".join([*errors, f"{len(locked)} packages checked."]))
    sys.exit(bool(errors))


if __name__ == "__main__":
    main()
