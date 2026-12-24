#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Says what a traced program wrote, listened to and connected to, and whether
content of the media stands in any file changed since /work/start."""
import os
import re
import sys
from pathlib import Path

calls = [line.split(None, 1)[1] for line in open(sys.argv[1], errors="replace") if " " in line]
content = Path(sys.argv[2]).read_bytes()
needles = [b"MARKER-7f3a91c2"] + [content[len(content) * i // 10:][:24] for i in range(1, 10)]
opened = [c for c in calls if c.startswith(("open", "creat"))]
written = sorted({re.sub(r"\s*=.*", "", c.strip()) for c in opened
                  if re.search(r"O_WRONLY|O_RDWR|O_CREAT|O_TMPFILE|creat\(", c) and "= -1" not in c})
print(f"{len(opened)} files opened, of these to write:", *written or ["none"], sep="\n  ")
print("memory files:", len([c for c in calls if c.startswith("memfd")]))
for name in ("bind", "listen", "accept"):
    print(name + ":", sorted({c.strip() for c in calls if c.startswith(name)}) or "none")
print("connect:", sorted({c.strip() for c in calls if c.startswith("connect")}) or "none")
# Planted on purpose, to show that the search would notice.
planted = Path("/tmp/planted")
planted.write_bytes(b"x" * 5000 + needles[5] + b"x" * 5000)
start, hits, searched = os.stat("/work/start").st_mtime, [], 0
for top in ("/tmp", "/root", "/home", "/var", "/run", "/dev/shm", "/work"):
    for folder, _, names in os.walk(top):
        for name in names:
            path = Path(folder) / name
            try:
                if path.is_symlink() or not path.is_file() or path.stat().st_mtime < start:
                    continue
                data = path.read_bytes()
            except OSError:
                continue
            searched += 1
            if any(n in data for n in needles):
                hits.append(str(path))
print("planted file found:", str(planted) in hits)
planted.unlink()
hits = [x for x in hits if x != str(planted)]
print(f"searched {searched} changed files; with content of the media:", hits or "none")
