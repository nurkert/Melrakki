#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Check A: Synapse as a normal process answers within 60 s and a client signs in.

Run with the Python of the environment that install.sh creates.
"""
import json
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
PORT = 18108
BASE = f"http://127.0.0.1:{PORT}"
LIMIT_SECONDS = 60


def request(method, path, body=None, token=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data, headers, method=method)
    with urllib.request.urlopen(req, timeout=10) as response:
        return json.load(response)


def write_config(folder):
    values = {"DIR": str(folder), "PORT": str(PORT)}
    for name in ("REGISTRATION_SECRET", "MACAROON_SECRET", "FORM_SECRET"):
        values[name] = secrets.token_hex(32)
    for name in ("homeserver.yaml", "log.yaml"):
        text = (HERE / f"{name}.in").read_text()
        for key, value in values.items():
            text = text.replace(f"@{key}@", value)
        (folder / name).write_text(text)
    config = folder / "homeserver.yaml"
    subprocess.run([sys.executable, "-m", "synapse.app.homeserver",
                    "--generate-keys", "-c", config], check=True)
    return config


def wait_until_ready(server):
    start = time.monotonic()
    while time.monotonic() - start < LIMIT_SECONDS:
        if server.poll() is not None:
            sys.exit(f"Synapse ended early with code {server.returncode}")
        try:
            request("GET", "/_matrix/client/versions")
            return
        except (urllib.error.URLError, ConnectionError):
            time.sleep(0.05)
    sys.exit(f"No answer within {LIMIT_SECONDS} s")


def sign_in_and_use(config):
    """Registers a user with Synapse's own tool, then acts as a client."""
    password = secrets.token_urlsafe(24)
    tool = Path(sys.executable).with_name("register_new_matrix_user")
    subprocess.run([tool, "-c", config, "-u", "alice", "-p", password,
                    "--no-admin", BASE], check=True, stdout=subprocess.DEVNULL)
    login = request("POST", "/_matrix/client/v3/login", {
        "type": "m.login.password", "password": password,
        "identifier": {"type": "m.id.user", "user": "alice"}})
    token = login["access_token"]
    room = request("POST", "/_matrix/client/v3/createRoom", {"name": "Check"}, token)["room_id"]
    request("PUT", f"/_matrix/client/v3/rooms/{room}/send/m.room.message/1",
            {"msgtype": "m.text", "body": "hello"}, token)
    timeline = request("GET", "/_matrix/client/v3/sync", token=token)["rooms"]["join"][room]["timeline"]
    assert any(e["content"].get("body") == "hello" for e in timeline["events"])
    return login["user_id"]


def main():
    with tempfile.TemporaryDirectory() as name:
        folder = Path(name).resolve()
        config = write_config(folder)
        started = time.monotonic()
        server = subprocess.Popen([sys.executable, "-m", "synapse.app.homeserver", "-c", config])
        try:
            wait_until_ready(server)
            ready = time.monotonic() - started
            user = sign_in_and_use(config)
            print(f"ready after {ready:.2f} s; {user} signed in, sent and synced "
                  f"after {time.monotonic() - started:.2f} s")
        finally:
            server.terminate()
            server.wait(30)


if __name__ == "__main__":
    main()
