#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Compares third_party/ with the published packages plus our patches.

--write creates the copies instead. Needs the network and the "patch" command.
"""
import hashlib
import io
import json
import pathlib
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
TARGET = ROOT / "third_party"

# name: (version, SHA-256 of the archive on pub.dev)
PACKAGES = {
    "matrix": ("20.0.0", "c63d3534b5743d3c3203c4984272e205ae46e45c6766f6d845ab1a499dba574c"),
}
# What the app needs; tests, examples and scripts stay out.
KEPT = ("lib/", "LICENSES/", "LICENSE", "README.md", "CHANGELOG.md", "REUSE.toml", "pubspec.yaml")


def fetch(url, body=None):
    with urllib.request.urlopen(urllib.request.Request(url, body), timeout=60) as answer:
        return answer.read()


def build(name, folder):
    """Puts the published package with our patch into folder."""
    version, checksum = PACKAGES[name]
    archive = fetch(f"https://pub.dev/api/archives/{name}-{version}.tar.gz")
    if hashlib.sha256(archive).hexdigest() != checksum:
        sys.exit(f"{name} {version}: the archive has another checksum")
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        members = [m for m in tar.getmembers() if m.isfile() and m.name.startswith(KEPT)]
        tar.extractall(folder, members, filter="data")
    patch = TARGET / "patches" / f"{name}.patch"
    subprocess.run(["patch", "-s", "-p1", "--fuzz=0", "-d", folder, "-i", patch], check=True)


def files(folder):
    return {str(p.relative_to(folder)): p.read_bytes() for p in sorted(folder.rglob("*"))
            if p.is_file() and ".dart_tool" not in p.parts and p.name != "pubspec.lock"}


def vulnerabilities(name):
    query = {"version": PACKAGES[name][0], "package": {"name": name, "ecosystem": "Pub"}}
    return [v["id"] for v in json.loads(fetch("https://api.osv.dev/v1/query", json.dumps(query).encode())).get("vulns", [])]


def main():
    problems = []
    for name in PACKAGES:
        with tempfile.TemporaryDirectory() as temporary:
            expected = pathlib.Path(temporary) / name
            expected.mkdir()
            build(name, expected)
            if "--write" in sys.argv:
                shutil.rmtree(TARGET / name, ignore_errors=True)
                shutil.copytree(expected, TARGET / name)
            want, have = files(expected), files(TARGET / name)
        problems += [f"{name}/{f} differs from the published file plus the patch"
                     for f in sorted(want.keys() | have.keys()) if want.get(f) != have.get(f)]
        problems += [f"{name} {PACKAGES[name][0]} has the known vulnerability {v}" for v in vulnerabilities(name)]
    print("\n".join(problems) or "third_party/ matches the published packages plus our patches.")
    sys.exit(bool(problems))


if __name__ == "__main__":
    main()
