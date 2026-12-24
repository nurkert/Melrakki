#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""For tool/test_player.sh: judges what the test app wrote and which ports it opened."""
import re
import sys
from pathlib import Path

# The test's own file. If it is missing, nothing was watched.
PLANTED = "planted-by-test"
# What the systems keep for themselves, without anything of what is played.
ALLOWED = [
    r"^/dev/", r"^/proc/",
    r"/com\.apple\.metal/",  # compiled shaders
    r"/mesa_shader_cache", r"/orcexec\.\w+$",  # the same, and GStreamer's machine code
    r"/gstreamer-1\.0/registry\.",  # the list of its parts
    r"/fontconfig/", r"/dconf/user$",
]

log, calls = Path(sys.argv[1]), Path(sys.argv[2])
output = log.read_text(encoding="utf-8", errors="replace")
files = set(re.findall(r"^TRACE file (.+)$", output, re.M))
ports = set(re.findall(r"^TRACE port (.+)$", output, re.M))
if calls.exists():
    for line in calls.read_text(encoding="utf-8", errors="replace").splitlines():
        if re.search(r"O_WRONLY|O_RDWR|creat\(", line) and "= -1 " not in line:
            files.update(re.findall(r'"([^"]*)"', line)[:1])
        if "bind(" in line and re.search(r"AF_INET", line):
            ports.add(line.split(None, 1)[1])
found = [name for name in sorted(files) if not any(re.search(rule, name) for rule in ALLOWED)]
strange = [name for name in found if not name.endswith(PLANTED)]
print(f"written: {len(files)} files, of these not expected: {strange or 'none'}; ports: {sorted(ports) or 'none'}")
if len(strange) == len(found):
    sys.exit("the test's own file was not seen, so nothing was watched")
# The title that stands in every file must not reach the output either.
if "MARKER-" in "\n".join(line for line in output.splitlines() if not line.startswith("TRACE ")):
    sys.exit("the output says what was played")
if strange or ports:
    sys.exit("playing wrote a file or opened a port")
