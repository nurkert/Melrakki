# SPDX-License-Identifier: AGPL-3.0-or-later
"""Prints a result file as one line per run: python3 tool/results.py <file>"""
import json
import sys

for name, run in json.load(open(sys.argv[1])).items():
    if not isinstance(run, dict) or "rasterMs" not in run:
        print(name, run)
        continue
    stats = " | ".join(
        f"{key} {run[key]['p50']}/{run[key]['p99']}/{run[key]['max']}"
        for key in ("buildMs", "rasterMs", "graphUiMs")
    )
    rest = {k: v for k, v in run.items() if not isinstance(v, dict)}
    print(f"{name}\n  p50/p99/max {stats}\n  {rest}")
