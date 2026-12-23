#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Checks the rules in AGENTS.md that a script can check. Standard library only."""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PRODUCT_NAMES = re.compile(r"melrakki|omniko", re.I)
RAW_COLOR = re.compile(r"#[0-9a-fA-F]{3,8}\b|\b(?:rgba?|hsla?|oklch|oklab)\([^)]*\)")
# Files that tool/generate_brand.py writes; it checks them itself.
BRANDED = {
    "app/lib/src/brand.g.dart", "app/ios/Flutter/Brand.xcconfig", "app/macos/Runner/Configs/Brand.xcconfig",
    "app/linux/brand.cmake", "app/windows/runner/brand.h", "app/android/brand.properties"}
errors = []


def fail(path, line, message):
    errors.append(f"{path}:{line}: {message}" if line else f"{path}: {message}")


def line_of(text, pos):
    return text.count("\n", 0, pos) + 1


def tracked():
    out = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=ROOT, check=True, capture_output=True, text=True).stdout
    return [f for f in out.split("\0") if f and (ROOT / f).is_file()]


def read(path):
    try:
        return (ROOT / path).read_text(encoding="utf-8")
    except UnicodeDecodeError:
        return None


def check_css(path, text):
    """Colours, type sizes, radii and durations must come from the tokens."""
    for m in re.finditer(r"([\w-]+)\s*:\s*([^;{}]+)", text):
        prop, value, line = m[1], m[2], line_of(text, m.start())
        mask = "mask" in prop  # black in a mask means opacity, not colour
        if not mask and (raw := RAW_COLOR.search(value)):
            fail(path, line, f"raw colour {raw[0]} in {prop}; use a token")
        if not mask and "gradient(" in value and not re.search(
                r"linear-gradient\(var\(--base\),\s*transparent\)", value):
            fail(path, line, f"gradient in {prop}; surfaces are solid")
        if prop in ("font-size", "font") and re.search(r"\d(px|rem|em|pt)\b", value):
            fail(path, line, f"raw type size {value.strip()}; use --t-*")
        if prop.startswith("border-") and prop.endswith("radius") and re.search(r"[1-9]\d*(px|rem|em)\b", value):
            fail(path, line, f"raw radius {value.strip()}; use --r-*")
        if prop.startswith(("transition", "animation")) and re.search(r"(?<![\w.-])\d*\.?\d+m?s\b", value):
            fail(path, line, f"raw duration {value.strip()}; use a duration token")


def check_dart(path, text):
    """Cryptography only in the vault, the Matrix SDK only in app_matrix, design values only in app_ui.

    Prototypes are never shipped."""
    if "/app_vault/" not in f"/{path}" and not path.startswith("prototypes/"):
        for m in re.finditer(r"package:(pointycastle|encrypt|cryptography\w*|sodium\w*|libsodium\w*)/", text):
            fail(path, line_of(text, m.start()), f"{m[1]} outside app_vault; see Security in AGENTS.md")
    if not path.startswith(("packages/app_matrix/", "prototypes/")):
        # Every room is created in MatrixClient.createRoom, which sets the encryption.
        for m in re.finditer(
                r"package:matrix/|\b(?:createRoom|createGroupChat|createSpace|startDirectChat|upgradeRoom)\(", text):
            fail(path, line_of(text, m.start()), f"{m[0].rstrip('(')} outside app_matrix; use ChatAccount")
    if "/app_ui/" in f"/{path}" or path.startswith("prototypes/"):
        return
    for pattern, what in (
            (r"\bColor\(0x|\bColor\.from|\bColors\.", "colour"),
            (r"\bfontSize:\s*\d", "type size"),
            (r"\bRadius\.circular\(\s*\d|\bBorderRadius\.circular\(\s*\d", "radius")):
        for m in re.finditer(pattern, text):
            fail(path, line_of(text, m.start()), f"raw {what}; use app_ui")
    if path.startswith("app/lib/") and "package:app_ui/" in text:
        for m in re.finditer(r"\bDuration\((?!\))", text):
            fail(path, line_of(text, m.start()), "raw duration; use AppDurations")


def luminance(hex_color):
    h = hex_color.lstrip("#")
    h = "".join(c * 2 for c in h) if len(h) == 3 else h
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= .03928 else ((x + .055) / 1.055) ** 2.4 for x in c]
    return .2126 * c[0] + .7152 * c[1] + .0722 * c[2]


def check_tokens():
    path = "docs/design/tokens.json"
    tokens = json.loads(read(path))
    light, dark = tokens["light"], tokens["dark"]
    for key in dark.keys() - light.keys():
        fail(path, 0, f"dark token {key} has no light value")
    for mode, values in (("light", light), ("dark", {**light, **dark})):
        for text in ("ink", "mut", "warn"):
            for ground in ("bg", "base", "card", "pane", "them"):
                a, b = values[text], values[ground]
                if not (a.startswith("#") and b.startswith("#")):
                    continue
                hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
                ratio = (hi + .05) / (lo + .05)
                if ratio < 4.5:
                    fail(path, 0, f"{mode}: {text} on {ground} has contrast {ratio:.2f}, needs 4.5")
    # The scales printed in DESIGN.md must match the tokens.
    design = read("DESIGN.md")
    rows = {m[1]: m[2] for m in re.finditer(r"^\| (Type|Radii|Durations) \| (.+?) \|$", design, re.M)}
    expected = {
        "Type": ", ".join(f"{k} {v}" for k, v in tokens["type"]["sizes"].items()),
        "Radii": ", ".join(k if k == "full" else f"{k} {v}" for k, v in tokens["radii"].items()),
        "Durations": ", ".join(f"{k.removesuffix('-t')} {round(v * 1000)} ms" for k, v in tokens["durations"].items()),
    }
    for name, value in expected.items():
        if rows.get(name) != value:
            fail("DESIGN.md", 0, f"{name} should read: {value}")
    used = set(re.findall(r"var\(--([\w-]+)", "".join(
        read(f) for f in tracked() if f.startswith("docs/design/") and f.endswith((".css", ".js", ".html", ".py")))))
    prefixed = {f"t-{k}" for k in tokens["type"]["sizes"]} | {f"r-{k}" for k in tokens["radii"]}
    for name in used:
        if re.match(r"[tr]-", name) and name not in prefixed:
            fail("docs/design", 0, f"--{name} is not a token")


def check_name(path, text):
    if PRODUCT_NAMES.search(path):
        fail(path, 0, "product name in a file or folder name")
    free = path.endswith((".md", ".arb")) or path.startswith(("docs/", "brand/", "website/")) or path in (
        "brand.yaml", "LICENSE", "tool/check_rules.py") or path in BRANDED
    if not free:
        for m in PRODUCT_NAMES.finditer(text):
            fail(path, line_of(text, m.start()), "product name in code; use brand.yaml")


def check_license(path, text):
    if path.endswith((".dart", ".py", ".sh", ".js", ".mjs", ".css", ".rs", ".go")) \
            and "SPDX-License-Identifier: AGPL-3.0-or-later" not in "\n".join(text.split("\n")[:3]):
        fail(path, 1, "license header missing")


def check_private(path, text):
    if path == "tool/check_rules.py":
        return
    for pattern, what in (
            (r"/Users/\w+|/home/(?!runner\b)\w+/", "personal path"),
            (r"-----BEGIN [A-Z ]*PRIVATE KEY", "private key"),
            (r"DEVELOPMENT_TEAM\s*=\s*\"?[A-Z0-9]{10}\b", "Apple team ID"),
            (r"\bgh[pousr]_\w{20,}|\bgithub_pat_\w{20,}|\bAKIA[A-Z0-9]{16}\b|\bsyt_\w{10,}", "access token")):
        for m in re.finditer(pattern, text):
            fail(path, line_of(text, m.start()), f"{what} in a public repository")


def check_links(path, text):
    for m in re.finditer(r"\]\(([^)#\s]+)[^)]*\)|(?:src|srcset)=\"([^\"]+)\"", text):
        target = m[1] or m[2]
        if not re.match(r"[a-z]+:", target) and not (ROOT / path).parent.joinpath(target).exists():
            fail(path, line_of(text, m.start()), f"broken link {target}")


def main():
    for path in tracked():
        if path.startswith("third_party/matrix/"):
            continue  # published code, compared with its source by tool/vendor.py
        text = read(path)
        check_name(path, text or "")
        if text is None:
            continue
        check_private(path, text)
        check_license(path, text)
        if path.endswith(".css"):
            check_css(path, text)
        elif path.endswith(".dart"):
            check_dart(path, text)
        elif path.endswith(".md"):
            check_links(path, text)
    check_tokens()
    print("\n".join(errors) if errors else "All rules hold.")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
