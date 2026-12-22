#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Checks that all languages have the same keys and placeholders, and that every key is used."""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "app/lib"
errors = []


def messages(path):
    def unique(pairs):
        keys = [k for k, _ in pairs]
        errors.extend(f"{path.name}: {k} appears twice" for k in sorted({k for k in keys if keys.count(k) > 1}))
        return dict(pairs)
    data = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)
    return {k: v for k, v in data.items() if not k.startswith("@")}


def placeholders(text):
    return set(re.findall(r"\{(\w+)[,}]", text))


source = messages(ROOT / "l10n/app_en.arb")
for path in sorted((ROOT / "l10n").glob("app_*.arb")):
    texts = messages(path)
    errors += [f"{path.name}: {k} is missing" for k in sorted(source.keys() - texts.keys())]
    errors += [f"{path.name}: {k} does not exist in English" for k in sorted(texts.keys() - source.keys())]
    for key in sorted(source.keys() & texts.keys()):
        if not texts[key].strip():
            errors.append(f"{path.name}: {key} is empty")
        if placeholders(source[key]) != placeholders(texts[key]):
            errors.append(f"{path.name}: {key} has other placeholders than English")
code = "\n".join(p.read_text(encoding="utf-8") for p in ROOT.rglob("*.dart") if "generated" not in p.parts)
errors += [f"{k} is never used" for k in sorted(source) if not re.search(rf"\b{k}\b", code)]
print("\n".join(errors) if errors else "All texts are complete.")
sys.exit(bool(errors))
