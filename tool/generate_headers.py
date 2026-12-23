#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Draws the section banners in brand/headers. Standard library only.

A new section needs one line in BANNERS. Then:
  python3 tool/generate_headers.py                     writes the pictures
  python3 tool/generate_headers.py --heading FILE SLUG prints the heading for FILE, a path from the root
  python3 tool/generate_headers.py --check             compares the pictures and every heading that uses one
"""
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "brand/headers"

# File name: (title, motif). Titles have room for about 20 letters; the script refuses longer ones.
BANNERS = {
    "idea": ("The idea", "bubble"),
    "read-more": ("Read more", "page"),
    "name": ("The name", "fox"),
    "license": ("License", "copyleft"),
    "plan": ("Implementation plan", "flag"),
    "status": ("Status", "tracks"),
    "design": ("Design system", "brush"),
    "product": ("Product", "resting_fox"),
    "threat-model": ("Threat model", "lock"),
    "prototypes": ("Stage 0 prototypes", "flask"),
    "server": ("Reference server", "rack"),
}

# Colours of brand/logo.svg (light) and brand/title.svg (dark), lanes from top to bottom.
THEMES = {
    "light": {"ink": "#111827", "lanes": ("#0b8a55", "#0c7c8a", "#2f62e8", "#7a4bd1"),
              "snow": "#c3cddc"},
    "dark": {"ink": "#f4f7fc", "lanes": ("#3ddc97", "#22c3e6", "#5b8cff", "#b07cff"),
             "snow": "#c3cddc"},
}
FUR, FUR_MID, FUR_LIGHT, WHITE, DARK = "#b4c3d6", "#d5dfec", "#e6edf6", "#fff", "#111827"

WIDTH, HEIGHT = 1200, 120
SHOWN = 830                         # width on the page, the same as the README's title picture
SCALE = .32                         # letters keep their size on every banner
PEN = 25                            # stroke of the wordmark
ROWS = (37.5, 52.5, 67.5, 82.5)     # the lanes fill the capital height exactly
PITCH, LANE = 15, 10.4
BASELINE = 83.7
GROUND = 110
MOTIF = 1040                        # motifs stand between here and the right edge

# Letters as centre lines, drawn with a round pen like the wordmark: baseline 200, small letters
# from 107, capitals from 52. Name: (width, space left, space right, path).
BOWL = "M0 153A46 46 0 1 0 92 153A46 46 0 1 0 0 153"
GLYPHS = {
    "a": (92, 19, 24, BOWL + "M92 107V200"),
    "b": (92, 24, 19, BOWL + "M0 44V200"),
    "c": (79, 19, 14, "M79 121A46 46 0 1 0 79 185"),
    "d": (92, 19, 24, BOWL + "M92 44V200"),
    "e": (92, 19, 18, "M0 153H92A46 46 0 1 0 79 185"),
    "f": (54, 13, 9, "M54 44A32 32 0 0 0 22 76V200M0 107H50"),
    "g": (92, 19, 24, BOWL + "M92 107V204A42 42 0 0 1 50 246H46A46 46 0 0 1 14 233"),
    "h": (84, 24, 23, "M0 44V200M0 149A42 42 0 0 1 84 149V200"),
    "i": (0, 24, 24, "M0 107V200"),
    "j": (26, 4, 24, "M26 107V214A32 32 0 0 1 0 245"),
    "k": (70, 24, 11, "M0 44V200M66 107L25 142M25 143L70 200"),
    "l": (0, 24, 24, "M0 44V200"),
    "m": (152, 24, 23, "M0 107V200M0 145A38 38 0 0 1 76 145V200M76 145A38 38 0 0 1 152 145V200"),
    "n": (84, 24, 23, "M0 107V200M0 149A42 42 0 0 1 84 149V200"),
    "o": (92, 19, 19, BOWL),
    "p": (92, 24, 19, BOWL + "M0 107V246"),
    "q": (92, 19, 24, BOWL + "M92 107V246"),
    "r": (46, 24, 9, "M0 200V107M0 150C0 122 18 107 46 107"),
    "s": (66, 17, 17, "M62 121C56 112 46 107 33 107C16 107 4 115 4 129C4 145 18 149 34 153"
                      "C52 157 66 162 66 178C66 192 52 200 34 200C19 200 7 194 0 183"),
    "t": (56, 13, 13, "M22 64V168A32 32 0 0 0 54 200H56M0 107H54"),
    "u": (84, 23, 24, "M0 107V158A42 42 0 0 0 84 158M84 107V200"),
    "v": (84, 14, 14, "M0 107L42 200L84 107"),
    "w": (136, 14, 14, "M0 107L34 200L68 112L102 200L136 107"),
    "x": (74, 13, 13, "M0 107L74 200M74 107L0 200"),
    "y": (86, 14, 14, "M0 107L43 200M86 107L31 226A32 32 0 0 1 2 245"),
    "z": (72, 15, 15, "M0 107H72L0 200H72"),
    "A": (124, 13, 13, "M0 200L62 52L124 200M21 150H103"),
    "B": (92, 24, 17, "M0 52V200H52A40 40 0 0 0 52 120H0M0 52H46A34 34 0 0 1 46 120"),
    "C": (126, 18, 14, "M126 73A74 74 0 1 0 126 179"),
    "D": (116, 24, 18, "M0 52V200H42A74 74 0 0 0 42 52Z"),
    "E": (84, 24, 15, "M84 52H0V200H84M0 124H72"),
    "F": (82, 24, 10, "M82 52H0V200M0 126H70"),
    "G": (148, 18, 20, "M126 73A74 74 0 1 0 148 128H92"),
    "H": (106, 24, 24, "M0 52V200M106 52V200M0 124H106"),
    "I": (0, 24, 24, "M0 52V200"),
    "J": (72, 14, 24, "M72 52V156A44 44 0 0 1 0 184"),
    "K": (98, 24, 11, "M0 52V200M92 52L0 136M36 104L98 200"),
    "L": (80, 24, 11, "M0 52V200H80"),
    "M": (116, 24, 24, "M0 200V52L58 136L116 52V200"),
    "N": (110, 24, 24, "M0 200V52L110 200V52"),
    "O": (148, 18, 18, "M0 126A74 74 0 1 0 148 126A74 74 0 1 0 0 126"),
    "P": (96, 24, 13, "M0 200V52H51A45 45 0 0 1 51 142H0"),
    "Q": (148, 18, 18, "M0 126A74 74 0 1 0 148 126A74 74 0 1 0 0 126M98 150L148 206"),
    "R": (98, 24, 12, "M0 200V52H51A45 45 0 0 1 51 142H0M50 142L98 200"),
    "S": (96, 18, 17, "M90 76C82 61 68 52 48 52C24 52 6 66 6 88C6 112 26 119 49 124"
                      "C74 130 96 137 96 161C96 185 76 200 49 200C25 200 7 190 0 172"),
    "T": (112, 11, 11, "M0 52H112M56 52V200"),
    "U": (108, 23, 23, "M0 52V146A54 54 0 0 0 108 146V52"),
    "V": (120, 13, 13, "M0 52L60 200L120 52"),
    "W": (184, 13, 13, "M0 52L46 200L92 66L138 200L184 52"),
    "X": (106, 13, 13, "M0 52L106 200M106 52L0 200"),
    "Y": (108, 13, 13, "M0 52L54 130L108 52M54 130V200"),
    "Z": (98, 15, 15, "M0 52H98L0 200H98"),
    "0": (104, 19, 19, "M0 104A52 52 0 0 1 104 104V148A52 52 0 0 1 0 148Z"),
    "1": (40, 16, 24, "M0 82L40 52V200"),
    "2": (92, 17, 16, "M2 90A44 44 0 1 1 78 122L0 200H92"),
    "3": (90, 16, 18, "M4 52H84L42 108A46 46 0 1 1 0 172"),
    "4": (104, 15, 15, "M66 52L0 158H104M80 114V200"),
    "5": (92, 18, 18, "M82 52H14L8 114A48 48 0 1 1 0 182"),
    "6": (96, 19, 18, "M70 52L8 126M0 152A48 48 0 1 0 96 152A48 48 0 1 0 0 152"),
    "7": (92, 14, 12, "M0 52H92L32 200"),
    "8": (92, 18, 18, "M10 86A36 34 0 1 0 82 86A36 34 0 1 0 10 86M0 160A46 40 0 1 0 92 160A46 40 0 1 0 0 160"),
    "9": (96, 18, 19, "M26 200L88 126M0 100A48 48 0 1 0 96 100A48 48 0 1 0 0 100"),
    "-": (46, 20, 20, "M0 153H46"),
    ".": (0, 20, 20, "M0 198V200"),
    ",": (8, 16, 20, "M8 198L0 222"),
    "'": (0, 18, 18, "M0 46V74"),
    "/": (60, 12, 12, "M0 214L60 44"),
    " ": (0, 32, 32, ""),
}
DOTTED = "ij"                       # their dot is violet, as in the wordmark
PAIRS = {"Th": 0, "Te": -30, "To": -30, "Tr": -24, "Pr": -2, "ro": -5, "re": -5, "ra": -5, "rv": 10, "ve": -5, "ti": 7}


def num(value):
    text = f"{value:.2f}".rstrip("0").rstrip(".")
    return "0" if text in ("-0", "") else text


def tag(name, body=None, **attributes):
    attrs = "".join(f' {k.rstrip("_").replace("_", "-")}="{num(v) if isinstance(v, (int, float)) else v}"'
                    for k, v in attributes.items())
    return f"<{name}{attrs}/>" if body is None else f"<{name}{attrs}>{body}</{name}>"


def path(d, **attributes):
    return tag("path", d=d, **attributes)


def line(d, color, width, **attributes):
    return path(d, fill="none", stroke=color, stroke_width=width, **attributes)


def round_line(d, color, width, **attributes):
    return line(d, color, width, stroke_linecap="round", stroke_linejoin="round", **attributes)


def write_title(title, theme):
    """The title and the x position of its last stroke. The first stroke touches the left edge."""
    x, out = 0, []
    for i, char in enumerate(title):
        if char not in GLYPHS:
            raise SystemExit(f"No letter {char!r} yet; add its centre line to GLYPHS.")
        width, left, right, d = GLYPHS[char]
        x += (left if i else 0) + PAIRS.get(title[i - 1:i + 1] if i else "", 0)
        if d:
            out.append(path(d, transform=f"translate({num(x)})"))
        if char in DOTTED:
            out.append(tag("circle", cx=x + (0 if char == "i" else width), cy=58, r=17, fill=theme["lanes"][3], stroke="none"))
        x += width + right
    x -= right
    place = f"translate({num(PEN / 2 * SCALE)} {num(BASELINE - 200 * SCALE)}) scale({SCALE})"
    return tag("g", "".join(out), transform=place, fill="none", stroke=theme["ink"], stroke_width=PEN,
               stroke_linecap="round", stroke_linejoin="round"), (x + PEN) * SCALE


def lanes(theme, start, ends, finish="flat"):
    """One lane leaves the title; the others branch off with a round corner and run parallel to it.

    ends: the rest of each path, from its row on. finish "outline" means that it is not a line but
    an outline, from the lower edge of the lane to its upper edge. The lower lane is drawn first,
    so that the lane it comes from covers the joint.
    """
    step = (MOTIF - start) / 4
    out = []
    for i in (3, 2, 1, 0):
        color, row, x, half = theme["lanes"][i], ROWS[i], start + step * i, LANE / 2
        if finish == "outline":
            if i:
                outer, inner = PITCH + half, PITCH - half
                head = f"M{num(x - half)} {ROWS[i - 1]}A{num(outer)} {num(outer)} 0 0 0 {num(x + PITCH)} {num(row + half)}"
                foot = f"H{num(x + PITCH)}A{num(inner)} {num(inner)} 0 0 1 {num(x + half)} {ROWS[i - 1]}Z"
            else:
                head = f"M{num(x)} {num(row - half)}A{num(half)} {num(half)} 0 0 0 {num(x)} {num(row + half)}"
                foot = "Z"
            out.append(path(head + ends[i] + foot, fill=color))
            continue
        if i:
            head = f"M{num(x)} {ROWS[i - 1]}A{PITCH} {PITCH} 0 0 0 {num(x + PITCH)} {row}"
        else:
            out.append(tag("circle", cx=x, cy=row, r=half, fill=color))
            head = f"M{num(x)} {row}"
        out.append(line(head + ends[i], color, LANE))
        if finish == "round":
            out.append(tag("circle", cx=float(ends[i][1:]), cy=row, r=half, fill=color))
    return "".join(out)


def ground(theme, x, reach):
    """The flat patch under whatever stands, as in the title picture."""
    return tag("ellipse", cx=x, cy=GROUND + 1, rx=reach, ry=4, fill=theme["snow"])


def straight(x):
    return [f"H{num(x)}"] * 4


def fox_parts():
    """The sitting fox without its tail, and its head, both straight from the logo."""
    logo = (ROOT / "brand/logo.svg").read_text(encoding="utf-8")
    body = logo[logo.index('<path fill="#b4c3d6" d="M300 420'):]
    body = body[:body.rindex("</g>", 0, body.rindex("</svg>"))]
    head = body[body.rindex('<g transform="translate('):].strip()
    return body.strip(), head


# Motifs. Each returns how the four lanes end, what is drawn under and over them, and how lanes() finishes them.

def bubble(theme):
    """Four services arrive in one conversation."""
    shape = "M1078 14H1168A30 30 0 0 1 1198 44V66A30 30 0 0 1 1168 96H1104L1082 112Q1076 116 1076 108V96A30 30 0 0 1 1048 66V44A30 30 0 0 1 1078 14Z"
    dots = "".join(tag("circle", cx=x, cy=55, r=7.5, fill=DARK) for x in (1097, 1123, 1149))
    return straight(1070), "", path(shape, fill=FUR_MID) + dots


def page(theme):
    """The lanes become the lines of a page."""
    sheet = path("M1096 4H1162L1196 38V106A10 10 0 0 1 1186 116H1096A10 10 0 0 1 1086 106V14A10 10 0 0 1 1096 4Z", fill=FUR_MID)
    fold = path("M1162 4L1196 38H1172A10 10 0 0 1 1162 28Z", fill=FUR)
    return ["H1140", "H1174", "H1156", "H1128"], sheet + fold, "", "round"


def tail(left, right, middle, outline, place):
    """The lanes sink in one long, soft S and narrow like a tail towards the fox, who covers their ends.

    Returns the outlines of the ends and the soft shadow of the fox on them.
    """
    narrow = 2 / 3
    centre = sum(ROWS) / 4
    slope = 2 * (middle - centre) / (right - left)
    lean = slope / (1 + (1 + slope * slope) ** .5)      # tan of half the angle: keeps the edges parallel
    half = (right - left) / 2

    def edge(y):
        """Both ends of one edge; the edges above the centre turn later, as in parallel curves."""
        up = centre - y
        return left + up * lean, y, right + up * narrow * lean, middle - up * narrow

    ends = []
    for row in ROWS:
        ax, ay, bx, by = edge(row - LANE / 2)
        cx, cy, dx, dy = edge(row + LANE / 2)
        ends.append(f"H{num(cx)}C{num(cx + half)} {num(cy)} {num(dx - half)} {num(dy)} {num(dx)} {num(dy)}H{num(right + 12)}"
                    f"V{num(by)}H{num(bx)}C{num(bx - half)} {num(by)} {num(ax + half)} {num(ay)} {num(ax)} {num(ay)}")
    shapes = "".join(path(f"M{num(left - 20)} {num(row + LANE / 2)}{end}H{num(left - 20)}Z") for row, end in zip(ROWS, ends))
    shade = path(outline, transform=f"translate(-3 -1) {place}".strip(), fill=DARK, fill_opacity=.26)
    return ends, tag("clipPath", shapes, id="tail") + tag("g", shade, clip_path="url(#tail)")


def fox(theme):
    """The fox paints the lanes with its tail."""
    body, _ = fox_parts()
    k = .129
    place = f"translate({num(1130 + 650 * k)} {num(GROUND - 944 * k)}) scale({-k} {k})"
    ends, shade = tail(1000, 1138, 87, re.search(r' d="([^"]*)"', body)[1], place)
    return ends, "", shade + ground(theme, 1157, 40) + tag("g", body, transform=place), "outline"


def copyleft(theme):
    """Freedom that is passed on: the copyright sign turned round."""
    disc = tag("circle", cx=1142, cy=60, r=54, fill=FUR_MID)
    ring = tag("circle", cx=1142, cy=60, r=42, fill="none", stroke=DARK, stroke_width=8)
    return straight(1106), "", disc + ring + round_line("M1128 46A20 20 0 1 1 1128 74", DARK, 9)


def flag(theme):
    """The lanes are the stripes of the flag that marks the goal."""
    shape = "M1098 26H1198L1178 60L1198 94H1098Z"
    stripes = "".join(line(f"M1098 {y}H{WIDTH}", color, LANE) for y, color in zip(ROWS, theme["lanes"]))
    cloth = path(shape, fill=FUR_MID) + tag("clipPath", path(shape), id="flag") + tag("g", stripes, clip_path="url(#flag)")
    pole = round_line(f"M1098 14V{GROUND}", FUR, 10) + tag("circle", cx=1098, cy=13, r=9, fill=FUR)
    return straight(1100), "", cloth + ground(theme, 1098, 26) + pole


def tracks(theme):
    """The lanes go on as a trail in the snow: how far we have come."""
    pad = "M0 1C8 1 13 9 13 14C13 21 6 20 0 20C-6 20 -13 21 -13 14C-13 9 -8 1 0 1Z"
    toes = "".join(tag("ellipse", cx=x, cy=y, rx=4.4, ry=6.6, transform=f"rotate({a} {x} {y})")
                   for x, y, a in ((-14.5, -3, -24), (-5.5, -11, -8), (5.5, -11, 8), (14.5, -3, 24)))
    out = "".join(tag("g", path(pad) + toes, transform=f"translate({1046 + 34.5 * i} {48 if i % 2 else 72}) rotate(90) scale(.74)", fill=FUR)
                  for i in range(5))
    return straight(1010), "", out, "round"


def brush(theme):
    """A flat brush paints the four lanes; its hair still carries the colours."""
    hair = path("M1052 29H1100V91H1052Z", fill=FUR_MID)
    ferrule = path("M1096 26H1120A4 4 0 0 1 1124 30V90A4 4 0 0 1 1120 94H1096Z", fill=FUR)
    handle = path("M1124 36C1142 36 1142 50 1158 50H1190A10 10 0 0 1 1190 70H1158C1142 70 1142 84 1124 84Z", fill=FUR_MID)
    return ["H1078", "H1086", "H1080", "H1072"], hair, ferrule + handle, "round"


def resting_fox(theme):
    """Everything in one place, so the fox can rest."""
    _, head = fox_parts()
    head = re.sub(r"<ellipse[^>]*/>", "", head)
    eyes = round_line("M-148 32Q-122 60 -96 36M96 36Q122 60 148 32", DARK, 18)
    head = head[:head.rindex("</g>")] + eyes + "</g>"
    head = re.sub(r'transform="[^"]*"', 'transform="translate(1158 76) rotate(4) scale(.112)"', head, count=1)
    outline = f"M1062 {GROUND}C1046 {GROUND} 1041 100 1042 80C1043 56 1054 43 1080 43C1122 43 1158 60 1164 90V{GROUND}Z"
    body = path(outline, fill=FUR)
    haunch = path(f"M1078 {GROUND}C1056 {GROUND} 1054 74 1085 73C1110 73 1116 96 1108 {GROUND}Z", fill=FUR_MID)
    paw = path(f"M1116 {GROUND}A6.5 6.5 0 0 1 1116 {GROUND - 13}H1152V{GROUND}Z", fill=FUR_LIGHT)
    ends, shade = tail(930, 1052, 84, outline, "")
    return ends, "", shade + ground(theme, 1116, 82) + body + haunch + paw + head, "outline"


def lock(theme):
    """The lanes end in a closed lock."""
    shackle = line("M1118 50V38A28 28 0 0 1 1174 38V50", FUR, 12)
    case = tag("rect", x=1096, y=43, width=100, height=67, rx=14, fill=FUR_MID)
    hole = tag("circle", cx=1146, cy=71, r=9, fill=DARK) + round_line("M1146 72V89", DARK, 7)
    ends = straight(1110)
    ends[0] = "H1118"
    return ends, "", shackle + case + hole


def flask(theme):
    """The lanes fill a flask in layers."""
    glass = "M1127 14V38L1088 97A12 12 0 0 0 1098 116H1186A12 12 0 0 0 1196 97L1157 38V14Z"
    inner = "M1134 14V40L1095 101A5 5 0 0 0 1099 109H1185A5 5 0 0 0 1189 101L1150 40V14Z"
    layers = "".join(line(f"M1080 {y}H{WIDTH}", color, LANE) for y, color in zip(ROWS, theme["lanes"]))
    rim = round_line("M1124 10H1160", FUR, 10)
    return ["H1140", "H1128", "H1116", "H1104"], "", (
        path(glass, fill=FUR_MID) + tag("clipPath", path(inner), id="flask") + tag("g", layers, clip_path="url(#flask)") + rim)


def rack(theme):
    """Four bridges, one lane plugged into each."""
    out = ""
    for y, color in zip(ROWS, theme["lanes"]):
        out += tag("rect", x=1092, y=y - 6.4, width=104, height=12.8, rx=4, fill=FUR_MID)
        out += tag("circle", cx=1184, cy=y, r=3.2, fill=color)
    return straight(1100), "", out


def draw(slug, mode):
    title, motif = BANNERS[slug]
    theme = THEMES[mode]
    letters, end = write_title(title, theme)
    start = end + 34
    if start > MOTIF - 150:
        raise SystemExit(f"{slug}: the title is {num(end)} wide and leaves no room for the lanes; shorten it.")
    ends, under, over, *finish = globals()[motif](theme)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {HEIGHT}" role="img" aria-label="{title}">\n'
            f"{letters}\n{under}{lanes(theme, start, ends, *finish)}{over}\n</svg>\n")


def heading(document, slug, level):
    """A real Markdown heading. The picture shows the title and its alternative text says it once.

    <rp> holds the title as text: browsers never show or read it, but GitHub builds the link
    to the section from it. With a picture alone, that link would be empty.
    """
    folder = Path(os.path.relpath(TARGET, (ROOT / document).parent)).as_posix()
    title = BANNERS[slug][0]
    return (f'{"#" * level} <picture><source media="(prefers-color-scheme: dark)" srcset="{folder}/{slug}-dark.svg">'
            f'<img src="{folder}/{slug}-light.svg" alt="{title}" width="{SHOWN}"></picture><rp>{title}</rp>')


def check(files):
    errors = [f"brand/headers/{name} is out of date; run tool/generate_headers.py" for name, text in files.items()
              if not (TARGET / name).is_file() or (TARGET / name).read_text(encoding="utf-8") != text]
    errors += [f"brand/headers/{f.name} is not in BANNERS" for f in TARGET.glob("*.svg") if f.name not in files]
    documents = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "*.md"],
        cwd=ROOT, check=True, capture_output=True, text=True).stdout.split("\0")
    used = set()
    for document in filter(None, documents):
        if document.startswith("third_party/") or not (ROOT / document).is_file():
            continue
        for number, text in enumerate((ROOT / document).read_text(encoding="utf-8").splitlines(), 1):
            for slug in set(re.findall(r"brand/headers/([\w-]+)-(?:light|dark)\.svg", text)):
                used.add(slug)
                level = len(text) - len(text.lstrip("#"))
                if slug not in BANNERS or not level or text != heading(document, slug, level):
                    errors.append(f"{document}:{number}: write this heading with --heading {document} {slug}")
    errors += [f"no document uses the banner {slug}" for slug in BANNERS if slug not in used]
    return errors


def main():
    arguments = sys.argv[1:]
    if len(arguments) == 3 and arguments[0] == "--heading" and arguments[2] in BANNERS:
        print(heading(arguments[1], arguments[2], 2 if arguments[1] == "README.md" else 1))
        return 0
    files = {f"{slug}-{mode}.svg": draw(slug, mode) for slug in BANNERS for mode in THEMES}
    if arguments == ["--check"]:
        errors = check(files)
        print("\n".join(errors) if errors else "Section banners are up to date.")
        return 1 if errors else 0
    if arguments:
        raise SystemExit(__doc__)
    TARGET.mkdir(exist_ok=True)
    for old in TARGET.glob("*.svg"):
        if old.name not in files:
            old.unlink()
    for name, text in files.items():
        (TARGET / name).write_text(text, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
