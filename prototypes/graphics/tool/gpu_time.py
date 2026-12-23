# SPDX-License-Identifier: AGPL-3.0-or-later
"""Busy time of the graphics card per 120 Hz frame, from exported traces.

Overlapping work (vertex and fragment stages) counts once. The card clocks down
under light load, so these times are longer than at full speed.
Fails if a trace holds no work of the app: its window was not drawing then.
"""
import sys
import xml.etree.ElementTree as ET

APP = "graphics_prototype"
FRAME = 1 / 120


def intervals(path):
    known = {}
    for row in ET.parse(path).getroot().iter("row"):
        for node in row.iter():
            if "id" in node.attrib:
                known[node.attrib["id"]] = node
        start, duration, process = (
            known.get(node.get("ref"), node) if node is not None else None
            for node in (row.find(tag) for tag in ("start-time", "duration", "process"))
        )
        if process is not None and APP in process.get("fmt", ""):
            begin = int(start.text)
            yield begin, begin + int(duration.text)


empty = []
for path in sys.argv[1:]:
    spans = sorted(intervals(path))
    if not spans:
        empty.append(path)
        continue
    busy, end = 0, 0
    per_frame = {}
    origin = spans[0][0]
    for a, b in spans:
        fresh = max(0, b - max(a, end))
        busy += fresh
        end = max(end, b)
        frame = int((a - origin) / 1e9 / FRAME)
        per_frame[frame] = per_frame.get(frame, 0) + fresh
    seconds = (end - origin) / 1e9
    drawn = len(per_frame) / max(1, seconds / FRAME)
    values = sorted(per_frame.values())
    print(
        f"{path}: {busy / 1e6 / (seconds / FRAME):.3f} ms/frame mean, "
        f"p50 {values[len(values) // 2] / 1e6:.3f}, "
        f"p99 {values[int(len(values) * .99)] / 1e6:.3f}, {seconds:.2f} s, "
        f"work in {min(1, drawn):.0%} of the frames"
    )
if empty or len(sys.argv) < 2:
    sys.exit(f"no work of {APP} in: {', '.join(empty) or 'no trace given'}")
