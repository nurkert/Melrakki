#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Runs the test app on macOS and watches it from outside.

  watch.py PROGRAM MEDIA_FOLDER NAME SECONDS

Polls lsof for open files and sockets, measures processor and memory, and
afterwards searches every file changed since the start for the marker in the
title and for pieces out of the middle of the media.
"""
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path

program, media, name, seconds = sys.argv[1], Path(sys.argv[2]), sys.argv[3], int(sys.argv[4])
content = (media / name).read_bytes()
needles = [b"MARKER-7f3a91c2"] + [content[len(content) * i // 10:][:24] for i in range(1, 10)]
started = time.time() - 1
environment = {**os.environ, "PLAYBACK_RUN": f"play,{name},{seconds}"}
app = subprocess.Popen([program], env=environment, stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL, text=True)
files, sockets, looks, load = set(), set(), 0, []


HELPERS = re.compile(r"VTDecoder|mediaplaybackd|mediaserverd|coreaudiod|playback_host$")


def load_now():
    """Processor seconds used so far, by the app and the system's media services."""
    out = subprocess.run(["ps", "-Ao", "pid=,time=,rss=,comm="], capture_output=True, text=True).stdout
    found = {}
    for line in out.splitlines():
        pid, used, rss, command = line.split(None, 3)
        if HELPERS.search(command):
            used = sum(float(x) * 60 ** i for i, x in enumerate(reversed(used.split(":"))))
            key = "app" if int(pid) == app.pid else f"{Path(command).name} {pid}"
            found[key] = used, int(rss) // 1024
    return time.time(), found


output = []
threading.Thread(target=lambda: output.extend(iter(app.stdout.readline, "")), daemon=True).start()
while app.poll() is None:
    out = subprocess.run(["lsof", "-nP", "-p", str(app.pid)], capture_output=True, text=True).stdout
    looks += 1
    for line in out.splitlines()[1:]:
        columns = line.split(None, 8)
        if len(columns) < 9:
            continue
        kind, path = columns[4], columns[8]
        if kind in ("IPv4", "IPv6", "unix"):
            sockets.add(f"{kind} {path}")
        elif kind == "REG" and columns[3] not in ("txt", "cwd"):
            files.add(f"{columns[3][-1]} {path}")
    text = "".join(output)
    if "RESULT at=" in text and "RESULT end" not in text:
        load.append(load_now())
    time.sleep(.05)
print("".join(x for x in output if x.startswith("RESULT")), end="")
if len(load) > 1:
    (begin, before), (end, after) = load[0], load[-1]
    for key in after:
        if key in before:
            share = 100 * (after[key][0] - before[key][0]) / (end - begin)
            print(f"{key}: {share:.1f} % of a core over {end - begin:.0f} s, {max(x[1][key][1] for x in load if key in x[1])} MB")
print(f"looked {looks} times; sockets: {sorted(sockets) or 'none'}")
print("open files:")
for entry in sorted(files):
    print("  ", re.sub(r"/Users/[^/]+", "~", entry))

temporary = Path(subprocess.run(["getconf", "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True).stdout.strip())
home = Path.home()
places = [temporary, temporary.parent / "C", Path("/private/tmp"), home / "Library/Caches",
          home / "Library/Containers/org.example.playbackHost", home / "Library/Containers/org.example.playback_host"]
# Two files planted on purpose, one with a single piece out of the middle, show
# that the search would notice.
planted = [temporary / "planted-piece", home / "Library/Containers/org.example.playbackHost/Data/tmp/planted-title"]
planted[0].write_bytes(b"x" * 5000 + needles[5] + b"x" * 5000)
planted[1].write_bytes(b"x" * 5000 + needles[0])
searched, hits = 0, []
for place in places:
    for folder, _, names in os.walk(place, onerror=lambda e: None):
        for file in names:
            path = Path(folder) / file
            try:
                if path.is_symlink() or not path.is_file() or path.stat().st_mtime < started:
                    continue
                data = path.read_bytes()
            except OSError:
                continue
            searched += 1
            if any(n in data for n in needles):
                hits.append(str(path))
for path in planted:
    print("planted file found:", str(path) in hits)
    path.unlink()
    hits = [x for x in hits if x != str(path)]
print(f"searched {searched} files changed since the start; with content of the media: {hits or 'none'}")
