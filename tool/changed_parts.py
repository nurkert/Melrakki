#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Names the parts of tool/check_app.sh that the changes since main can break.

A package counts as changed with everything that depends on it. A file whose
effect is unknown counts for all parts. CI always runs all of them."""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# Nothing in the app reads these; other checks cover them.
APART = ("docs/", "site/", "server/", "prototypes/", ".github/")


def dependents(uses: dict[str, set[str]], names: set[str]) -> set[str]:
    while more := {name for name, used in uses.items() if used & names} - names:
        names = names | more
    return names


def parts(files: list[str], uses: dict[str, set[str]]) -> list[str]:
    changed = set()
    for file in files:
        folder, _, rest = file.partition("/")
        name = rest.partition("/")[0] if folder == "packages" else folder
        if name in uses:
            changed.add(name)
        elif not file.startswith(APART) and not file.endswith(".md"):
            changed |= set(uses)
    found = dependents(uses, changed)
    return ["static", *(name for name in uses if name in found)]


def git(*command: str) -> list[str]:
    done = subprocess.run(["git", *command], cwd=ROOT, check=True, capture_output=True, text=True)
    return [line for line in done.stdout.split("\0") if line]


if __name__ == "__main__":
    folders = [*sorted((ROOT / "packages").iterdir()), ROOT / "app"]
    uses = {
        folder.name: set(re.findall(r"^  (app_\w+):", (folder / "pubspec.yaml").read_text(encoding="utf-8"), re.M))
        for folder in folders
        if (folder / "pubspec.yaml").exists()
    }
    base = subprocess.run(["git", "merge-base", "origin/main", "HEAD"], cwd=ROOT, capture_output=True, text=True)
    if base.returncode:
        sys.exit("origin/main is missing, so nobody knows what changed")
    # Without renames, a file that moved to another package counts for both.
    files = git("diff", "--name-only", "--no-renames", "-z", base.stdout.strip())
    files += git("ls-files", "--others", "--exclude-standard", "-z")
    print(*parts(files, uses))
