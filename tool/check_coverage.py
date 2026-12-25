#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""At least 90 % line coverage where a mistake costs data or security. See section 7 of the plan."""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIMITS = {"app_core": 90, "app_vault": 90, "app_matrix": 90, "app_bridges": 90, "app_player": 90, "app_streams": 90}
failed = False
# With names, only these packages.
for name, limit in LIMITS.items():
    if sys.argv[1:] and name not in sys.argv[1:]:
        continue
    package = ROOT / "packages" / name
    code = [p for p in (package / "lib/src").rglob("*.dart") if not p.name.endswith(".g.dart")]
    if not code:
        continue
    found = hit = 0
    report = package / "coverage/lcov.info"
    covered_files = set()
    skip = False
    for line in report.read_text(encoding="utf-8").splitlines() if report.exists() else []:
        key, _, value = line.partition(":")
        if key == "SF":
            skip = value.endswith(".g.dart") or "/lib/" not in f"/{value}" or (
                f"/{name}/" not in value and not value.startswith("lib/"))
            covered_files.add(Path(value).name)
        elif not skip and key == "LF":
            found += int(value)
        elif not skip and key == "LH":
            hit += int(value)
    # A file no test ever loads is missing from the report and would look fine.
    unseen = [p.name for p in code if p.name not in covered_files and " => " in p.read_text(encoding="utf-8")]
    percent = 100 * hit / found if found else 0
    print(f"{name}: {percent:.1f} % of {found} lines" + (f", never loaded: {', '.join(unseen)}" if unseen else ""))
    failed |= percent < limit or bool(unseen)
sys.exit("coverage is too low" if failed else 0)
