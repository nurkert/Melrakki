#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Writes the emoji for the picker, with their names and search words in every language of the app.

The data comes from the Unicode Consortium and is fetched only here, never by the app. Needs the network.
With --check, only compares.
"""
import hashlib
import io
import json
import re
import sys
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "app/assets/emoji"
# address: SHA-256. CLDR 48.2.0 is from 2026-03-18, the list from 2025-08-04.
LIST = ("https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt",
        "1d8a944f88d7952f7ef7c5167fef3c67995bcae24543949710231b03a201acda")
WORDS = {
    "annotations": ("https://registry.npmjs.org/cldr-annotations-full/-/cldr-annotations-full-48.2.0.tgz",
                    "28576e51225deb51e3ddd734b0f824a0079682cb5d8c27faa9f68149317a14d1"),
    "annotationsDerived": ("https://registry.npmjs.org/cldr-annotations-derived-full/-/cldr-annotations-derived-full-48.2.0.tgz",
                           "4be946ff5815f806ec78b50363d577a769f2fbfb90c6380a44e161a92436996e")}
# Newer ones are empty boxes on many systems.
NEWEST = 15.1
GROUPS = {"Smileys & Emotion": "smileys", "People & Body": "people", "Animals & Nature": "nature", "Food & Drink": "food",
          "Travel & Places": "places", "Activities": "activities", "Objects": "objects", "Symbols": "symbols", "Flags": "flags"}
TONES = re.compile("[\U0001F3FB-\U0001F3FF]")


def fetch(address, checksum):
    with urllib.request.urlopen(address, timeout=60) as answer:
        data = answer.read()
    if hashlib.sha256(data).hexdigest() != checksum:
        sys.exit(f"{address} has another checksum")
    return data


def symbols():
    """Group and symbol, in the order of the consortium. One entry for all skin colours and genders."""
    found, group = [], None
    for line in fetch(*LIST).decode().splitlines():
        if line.startswith("# group: "):
            group = GROUPS.get(line.removeprefix("# group: "))
        elif m := re.match(r"([0-9A-F ]+?) *; fully-qualified +# \S+ E([\d.]+) ", line):
            found.append((group, "".join(chr(int(c, 16)) for c in m[1].split()), float(m[2])))
    every = {symbol for _, symbol, _ in found}
    for group, symbol, version in found:
        if group is None or version > NEWEST or TONES.search(symbol):
            continue
        if re.search("\u200d[\u2640\u2642]", symbol):
            continue
        if symbol[0] in "\U0001F468\U0001F469" and "\u200d" in symbol and "\U0001F9D1" + symbol[1:] in every:
            continue
        yield group, symbol


def render():
    rows = list(symbols())
    archives = {kind: tarfile.open(fileobj=io.BytesIO(fetch(*source))) for kind, source in WORDS.items()}
    languages = sorted(p.stem.removeprefix("app_") for p in (ROOT / "app/lib/l10n").glob("app_*.arb"))
    files = {"LICENSE": archives["annotations"].extractfile("package/LICENSE").read().decode()}
    for language in languages:
        words = {}
        for kind in ("annotationsDerived", "annotations"):
            data = json.load(archives[kind].extractfile(f"package/{kind}/{language}/annotations.json"))
            words |= data[kind]["annotations"]
        out, last = [], None
        for group, symbol in rows:
            entry = words[symbol.replace("\ufe0f", "")]
            if group != last:
                out.append(f"#{group}")
                last = group
            name = entry["tts"][0]
            out.append("\t".join([symbol, name, " ".join(w for w in entry["default"] if w.lower() not in name.lower())]))
        files[f"{language}.txt"] = "\n".join(out) + "\n"
    return files


def main():
    files = render()
    if "--check" in sys.argv:
        for name, text in files.items():
            if not (TARGET / name).exists() or (TARGET / name).read_text(encoding="utf-8") != text:
                sys.exit(f"{name} is out of date; run python3 tool/generate_emoji.py")
        return
    TARGET.mkdir(parents=True, exist_ok=True)
    for name, text in files.items():
        (TARGET / name).write_text(text, encoding="utf-8")


if __name__ == "__main__":
    main()
