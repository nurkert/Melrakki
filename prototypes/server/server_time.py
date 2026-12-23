#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Prototype 4: how long Synapse alone needs for a first sync, without the SDK.

    python3 server_time.py 1000

Each request follows a restart of Synapse. "abandoned" gives up after 10 s, as
the SDK does, and asks again; the time counts from the first request.
"""
import json
import sys
import time
import urllib.request
from pathlib import Path
from urllib.parse import quote

from matrix import HOMESERVER, call, compose

FILTERS = {
    "default": {"room": {"state": {"lazy_load_members": True}}},
    "slim": {"presence": {"limit": 0}, "room": {
        "state": {"lazy_load_members": True},
        "timeline": {"lazy_load_members": True, "limit": 1}}},
}


def sync(token, name, limit):
    url = f"{HOMESERVER}/_matrix/client/v3/sync?timeout=0&filter={quote(json.dumps(FILTERS[name]))}"
    request = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(request, timeout=limit) as response:
        return len(response.read())


def main():
    account = json.loads((Path(__file__).with_name("build") / f"account-{sys.argv[1]}.json").read_text())
    for name in FILTERS:
        for way in ("patient", "abandoned"):
            compose("restart", "synapse")
            compose("up", "-d", "--wait")
            token = call("POST", "/_matrix/client/v3/login", {
                "type": "m.login.password", "password": account["password"],
                "identifier": {"type": "m.id.user", "user": account["user"]}})["access_token"]
            started = time.monotonic()
            if way == "abandoned":
                try:
                    sync(token, name, 10)
                except TimeoutError:
                    pass
            size = sync(token, name, 300)
            print(f"{name:8} {way:10} {time.monotonic() - started:5.1f} s  {size / 1e6:.1f} MB", flush=True)
            call("POST", "/_matrix/client/v3/logout", {}, token)


if __name__ == "__main__":
    main()
