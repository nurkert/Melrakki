#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""For tool/test_player.sh: judges what the test app wrote, and which ports and connections it opened."""
import re
import sys
from pathlib import Path

# The test's own files. If they are missing, nothing was watched. The same goes
# for the connection to its own listener.
PLANTED = "planted-by-test"
LISTENER = "the test listens on port "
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
connections = set(re.findall(r"^TRACE connection (.+)$", output, re.M))
if calls.exists():
    for line in calls.read_text(encoding="utf-8", errors="replace").splitlines():
        if re.search(r"O_WRONLY|O_RDWR|creat\(", line) and "= -1 " not in line:
            files.update(re.findall(r'"([^"]*)"', line)[:1])
        call = re.search(r"\b(bind|connect)\(", line)
        if call and "AF_INET" in line:
            port = re.search(r"port=htons\((\d+)\)", line)
            host = re.search(r'inet_addr\("([^"]+)"|inet_pton\(AF_INET6, "([^"]+)"', line)
            name = f"{(host[1] or host[2]) if host else '?'}:{port[1] if port else '?'}"
            (ports if call[1] == "bind" else connections).add(name)
found = [name for name in sorted(files) if not any(re.search(rule, name) for rule in ALLOWED)]
strange = [name for name in found if PLANTED not in name.rsplit("/", 1)[-1]]
own = {f"127.0.0.1:{port}" for port in re.findall(re.escape(LISTENER) + r"(\d+)", output)}
was_seen = len(strange) < len(found) and own and own <= ports and own <= connections
ports -= own
connections -= own
print(
    f"written: {len(files)} files, of these not expected: {strange or 'none'};"
    f" ports: {sorted(ports) or 'none'}; connections: {sorted(connections) or 'none'}"
)
if not was_seen:
    sys.exit("the test's own file or listener was not seen, so nothing was watched")
# The title that stands in every file must not reach the output either.
if "MARKER-" in "\n".join(line for line in output.splitlines() if not line.startswith("TRACE ")):
    sys.exit("the output says what was played")
if strange or ports or connections:
    sys.exit("playing wrote a file, opened a port or connected to somebody")
