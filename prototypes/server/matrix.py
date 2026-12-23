# SPDX-License-Identifier: AGPL-3.0-or-later
"""Small helpers around the reference server in ../../server. Standard library only."""
import json
import secrets
import subprocess
import urllib.error
import urllib.request
from pathlib import Path

SERVER = Path(__file__).resolve().parents[2] / "server"
HOMESERVER = "http://127.0.0.1:18008"
DOMAIN = "matrix.test"


def request(method, url, body=None, token=None):
    """Returns (status, decoded JSON body), also for error answers."""
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    data = None if body is None else json.dumps(body).encode()
    try:
        with urllib.request.urlopen(
                urllib.request.Request(url, data, headers, method=method), timeout=120) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        return error.code, json.load(error)


def call(method, path, body=None, token=None):
    """Client API call that has to succeed."""
    status, answer = request(method, HOMESERVER + path, body, token)
    if status != 200:
        raise RuntimeError(f"{method} {path}: {status} {answer}")
    return answer


def compose(*arguments, **options):
    return subprocess.run(["docker", "compose", *arguments], cwd=SERVER, check=True,
                          capture_output=True, text=True, **options).stdout


def sql(statement):
    return compose("exec", "-T", "postgres", "psql", "-U", "synapse", "-qAt", "-c", statement)


def create_user(prefix):
    """Creates a throw-away user; returns (user ID, access token, password)."""
    name, password = f"{prefix}-{secrets.token_hex(4)}", secrets.token_urlsafe(16)
    compose("exec", "-T", "synapse", "register_new_matrix_user", "-c", "/data/homeserver.yaml",
            "-u", name, "-p", password, "--no-admin", "http://127.0.0.1:8008")
    login = call("POST", "/_matrix/client/v3/login", {
        "type": "m.login.password", "password": password,
        "identifier": {"type": "m.id.user", "user": name}})
    return login["user_id"], login["access_token"], password
