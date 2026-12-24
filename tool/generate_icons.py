#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Turns docs/design/icons.json into Dart drawing code for app_ui. With --check, only compares."""
import json
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "docs/design/icons.json"
TARGET = ROOT / "packages/app_ui/lib/src/icons/icons.g.dart"
# Short names of the draft that would not be clear in code.
NAMES = {"find": "search", "x": "close", "all": "replyAll", "fwd": "forward", "arch": "archive", "mode": "moon",
         "news": "newspaper", "down": "chevronDown", "up": "send", "rule": "rules", "eyeoff": "eyeOff", "belloff": "bellOff", "soundoff": "soundOff", "shieldopen": "shieldOpen", "next": "chevron", "finger": "fingerprint", "E-Mail": "mail"}
COUNT = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "A": 7, "Z": 0}


def num(value):
    text = f"{value:.4f}".rstrip("0").rstrip(".")
    return "0" if text in ("-0", "") else text


def tokens(data):
    """Arc flags may be written without separators, so they are read one digit at a time."""
    position, command, index = 0, None, 0
    pattern = re.compile(r"[-+]?(?:\d*\.\d+|\d+\.?)")
    while True:
        while position < len(data) and data[position] in " ,\n":
            position += 1
        if position == len(data):
            return
        if data[position].isalpha():
            command, index = data[position], 0
            yield command
            position += 1
        elif command in ("a", "A") and index % 7 in (3, 4):
            yield float(data[position])
            position += 1
            index += 1
        else:
            match = pattern.match(data, position)
            if not match:
                raise ValueError(f"cannot read {data[position:]}")
            yield float(match[0])
            position = match.end()
            index += 1


def path_code(data):
    out, stream = [], list(tokens(data))
    x = y = start_x = start_y = 0.0
    control = None
    i, command = 0, None
    while i < len(stream):
        if isinstance(stream[i], str):
            command = stream[i]
            i += 1
        kind = command.upper()
        args = stream[i:i + COUNT[kind]]
        if len(args) != COUNT[kind] or any(isinstance(a, str) for a in args):
            raise ValueError(f"{command} has too few numbers in {data}")
        i += COUNT[kind]
        dx, dy = (x, y) if command.islower() else (0, 0)
        previous, control = control, None
        if kind == "Z":
            out.append("..close()")
            x, y = start_x, start_y
        elif kind in "ML":
            x, y = args[0] + dx, args[1] + dy
            out.append(f"..{'moveTo' if kind == 'M' else 'lineTo'}({num(x)}, {num(y)})")
            if kind == "M":
                start_x, start_y = x, y
                command = "l" if command == "m" else "L"  # further pairs are lines
        elif kind in "HV":
            x, y = (args[0] + dx, y) if kind == "H" else (x, args[0] + dy)
            out.append(f"..lineTo({num(x)}, {num(y)})")
        elif kind in "CS":
            if kind == "S":
                args = [*((2 * x - previous[0] - dx, 2 * y - previous[1] - dy) if previous else (x - dx, y - dy)), *args]
            points = [a + (dx if n % 2 == 0 else dy) for n, a in enumerate(args)]
            out.append(f"..cubicTo({', '.join(num(p) for p in points)})")
            control, (x, y) = points[2:4], points[4:]
        elif kind == "A":
            rx, ry, turn, large, sweep, ex, ey = args
            x, y = ex + dx, ey + dy
            out.append(f"..arcToPoint(const Offset({num(x)}, {num(y)}), radius: const Radius.elliptical({num(rx)}, "
                       f"{num(ry)}), rotation: {num(turn)}, largeArc: {str(bool(large)).lower()}, "
                       f"clockwise: {str(bool(sweep)).lower()})")
    return "".join(out)


def layer(element, filled):
    get = lambda name, default=0.0: float(element.get(name, default))
    if element.tag == "path":
        code = path_code(element.get("d"))
    elif element.tag == "circle":
        code = f"..addOval(Rect.fromCircle(center: const Offset({num(get('cx'))}, {num(get('cy'))}), radius: {num(get('r'))}))"
    elif element.tag == "rect":
        code = (f"..addRRect(RRect.fromLTRBR({num(get('x'))}, {num(get('y'))}, {num(get('x') + get('width'))}, "
                f"{num(get('y') + get('height'))}, const Radius.circular({num(get('rx'))})))")
    else:
        raise ValueError(f"unknown element {element.tag}")
    fill = element.get("fill")
    solid = filled if fill is None else fill != "none"
    # A stroke in the ground colour cuts a line out of a filled shape.
    cut = "var(--gi" in element.get("stroke", "")
    options = [f"fill: {str(solid).lower()}"]
    if element.get("stroke-width"):
        options.append(f"strokeWidth: {num(get('stroke-width'))}")
    if cut:
        options.append("cut: true")
    return f"IconLayer(Path(){code}, {', '.join(options)})"


def render():
    data = json.loads(SOURCE.read_text(encoding="utf-8"))
    out = ["// SPDX-License-Identifier: AGPL-3.0-or-later",
           "// Generated by tool/generate_icons.py from docs/design/icons.json. Do not edit.",
           "import 'dart:ui';", "", "import 'icon_data.dart';", "",
           "/// Every icon, drawn on a 24 by 24 grid.", "abstract final class AppIcons {"]
    for group, filled in (("line", False), ("service", True)):
        for key, markup in data[group].items():
            name = NAMES.get(key, key[0].lower() + key[1:]) if not filled else NAMES.get(key, key.lower())
            layers = ", ".join(layer(e, filled) for e in ET.fromstring(f"<g>{markup}</g>"))
            out.append(f"static final {name} = AppIconData('{name}', [{layers}]);")
    out.append("}")
    code = "\n".join(out) + "\n"
    return subprocess.run(["dart", "format", "-o", "show", "--summary=none", "--language-version=3.12"],
                          input=code, capture_output=True, text=True, check=True).stdout


def main():
    code = render()
    if "--check" in sys.argv:
        if not TARGET.exists() or TARGET.read_text(encoding="utf-8") != code:
            sys.exit("icons in app_ui are out of date; run python3 tool/generate_icons.py")
        return
    TARGET.write_text(code, encoding="utf-8")


if __name__ == "__main__":
    main()
