#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Talks to the bots of the pinned bridges and compares what they say.

  record.py                  fails if a bot says something else than recorded
  record.py --write          records again
  record.py sign-in meta     only these scripts

Starts a throwaway copy of the reference server without a way to the internet,
so no real service is asked. Needs Docker. See README.md.
"""
import difflib
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
SERVER = HERE.parent
RECORDED = SERVER.parent / "packages/app_bridges/test/data/dialogues"
# script: (service, name of the bot, prefix of its commands)
REAL = {
    "whatsapp": ("whatsapp", "whatsappbot", "!wa"),
    "telegram": ("telegram", "telegrambot", "!tg"),
    "signal": ("signal", "signalbot", "!signal"),
    "linkedin": ("linkedin", "linkedinbot", "!linkedin"),
    "instagram": ("instagram", "instagrambot", "!ig"),
    "meta": ("meta", "facebookbot", "!fb"),
    "discord": ("discord", "discordbot", "!discord"),
}
INVENTED = ("sign-in", "chats", "rooms", "untrusted", "unencrypted", "restart")
SCRIPTS = {**REAL, **{name: ("simulated", "examplebot", "!ex") for name in INVENTED}}
# What the app reads of a message.
KEPT = ("msgtype", "body", "m.relates_to", "m.new_content", "fi.mau.bridge_state")
# Discord's bot says these two from different threads, in any order.
RACING = ("Error connecting to login websocket", "Failed to encode QR code")
ACCOUNTS = re.compile(r"(\* `[^`\n]+` \([^\n]*\) - `[A-Z_]+`\n?)+")

# The scripts write faster than Synapse lets people write by default.
FREE = "{per_second: 1000, burst_count: 1000}"
FAST = f"""
rc_message: {FREE}
rc_invites: {{per_room: {FREE}, per_user: {FREE}, per_issuer: {FREE}}}
rc_joins: {{local: {FREE}, remote: {FREE}}}
rc_room_creation: {FREE}
"""


class Server:
    def __init__(self, services):
        self.folder = Path(tempfile.mkdtemp(prefix="recording-", dir=SERVER))
        # Not the name of the folder: Docker refuses some of the signs in it.
        self.project = f"recording-{secrets.token_hex(4)}"
        self.environment = {
            **os.environ, "COMPOSE_PROJECT_NAME": self.project,
            "COMPOSE_FILE": f"compose.yaml{os.pathsep}offline.yaml",
        }
        self.services = services

    def __enter__(self):
        for name in ("compose.yaml", "setup.py", "config", "simulated"):
            source = SERVER / name
            (shutil.copytree if source.is_dir() else shutil.copy)(source, self.folder / name)
        shutil.copy(HERE / "offline.yaml", self.folder)
        with (self.folder / "config/homeserver.yaml.in").open("a") as file:
            file.write(FAST)
        try:
            # The talking program comes from the image of the simulated bridge.
            self.run("docker", "compose", "build", "-q", "simulated", RUN_AS="0", POSTGRES_PASSWORD="none")
            self.run(sys.executable, "setup.py", *self.services)
            self.compose("up", "-d", "--wait", "--quiet-pull")
        except BaseException:
            subprocess.run(["docker", "compose", "logs", "--tail", "15"], cwd=self.folder,
                           env=self.environment, check=False)
            self.__exit__()
            raise
        return self

    def __exit__(self, *_):
        subprocess.run(["docker", "compose", "down", "-v", "--rmi", "local", "--remove-orphans"], cwd=self.folder,
                       env=self.environment, check=False, capture_output=True)
        shutil.rmtree(self.folder)

    def run(self, *command, **environment):
        subprocess.run(command, cwd=self.folder, env={**self.environment, **environment}, check=True)

    def compose(self, *arguments, **options):
        return subprocess.run(["docker", "compose", *arguments], cwd=self.folder,
                              env=self.environment, text=True, **options)

    def talk(self, name, again=False):
        _, bot, prefix = SCRIPTS[name]
        lines = (HERE / f"scripts/{name}.txt").read_text()
        if name in REAL and name != "discord":
            lines = (HERE / "scripts/common.txt").read_text().replace("PREFIX", prefix) + lines
        user = f"{name}-again" if again else name
        if again and name in INVENTED:
            freed = self.say(f"{name}-helper", bot, f"invite\n> forget @{name}:matrix.test\n~ Forgotten\n")
            if freed.returncode:
                print(f"\n{name}: the accounts were not freed: {freed.stderr[-300:]}")
        done = self.say(user, bot, lines, trusted=name != "untrusted")
        if done.returncode:
            print(f"\n{name} stopped: {done.stderr[-600:]}\n{done.stdout[-1500:]}")
            return None
        return dialogue([json.loads(line) for line in done.stdout.splitlines()])

    def say(self, user, bot, lines, trusted=True):
        self.compose("exec", "-T", "synapse", "register_new_matrix_user", "-u", user, "-p", "invented",
                     "--no-admin", "-c", "/data/homeserver.yaml", "http://127.0.0.1:8008",
                     check=True, capture_output=True)
        return self.compose(
            "run", "--rm", "-T", "--no-deps", "--entrypoint", "/usr/bin/talk", "simulated",
            "-user", user, "-password", "invented", "-bot", f"@{bot}:matrix.test", "-encrypted",
            *(["-trusted"] if trusted else []), input=lines, capture_output=True)


def dialogue(events):
    """The lines of the script, each with what the bot said after it."""
    messages, own, turns = set(), set(), []
    for event in events:
        if "line" in event:
            turns.append({"line": event["line"], "replies": []})
            continue
        if not event["isBot"]:
            own.add(event["id"])
            continue
        messages.add(event["id"])
        if event["type"] == "m.room.redaction":
            reply = {"deletes": event["redacts"] or event["content"].get("redacts")}
        elif event["type"] == "m.room.message":
            content = {key: event["content"][key] for key in KEPT if key in event["content"]}
            if "m.new_content" in content:
                content["m.new_content"] = {
                    key: content["m.new_content"].get(key) for key in ("msgtype", "body")}
            content.get("fi.mau.bridge_state", {}).pop("timestamp", None)
            if ACCOUNTS.fullmatch(content.get("body", "")):  # in any order
                content["body"] = "\n".join(sorted(content["body"].split("\n")))
            reply = {"content": content}
        else:
            reply = {"type": event["type"]}
        turns[-1]["replies"].append(reply)
    for turn in turns:
        said = turn["replies"]
        for i in range(1, len(said)):
            if all(body(reply).startswith(RACING) for reply in said[i - 1:i + 1]):
                said[i - 1:i + 1] = sorted(said[i - 1:i + 1], key=body)
    text = json.dumps(turns, ensure_ascii=False)
    # Messages get a number when something refers to them.
    referred = [found for found in dict.fromkeys(re.findall(r"\$[A-Za-z0-9_-]{43}", text))
                if found in messages]
    for event in own:
        text = text.replace(event, "$own")
    for number, event in enumerate(referred, 1):
        text = text.replace(event, f"${number}")
    # What differs from run to run.
    text = re.sub(r"%21[A-Za-z0-9_-]{20,}", "%21room", text)
    text = re.sub(r"![A-Za-z0-9_-]{20,}(:matrix\.test)?", "!room", text)
    text = re.sub(r"\b\d+\.\d+\.\d+\.\d+:\d+", "192.0.2.1:53", text)
    # The same version is built at another time for each kind of processor.
    text = re.sub(r"\b\d\d:\d\d:\d\d(?= UTC with |\))", "12:00:00", text)
    return json.loads(text)


def body(reply):
    return reply.get("content", {}).get("body", "")


def replies(turns):
    # A reply can come just before or after the next line of the script.
    # Deletions and news about an account overtake the answers.
    said = [{key: value for key, value in reply.items() if key != "is"}
            for turn in turns for reply in turn["replies"]]
    return sorted(said, key=lambda reply: (
        "deletes" in reply, "fi.mau.bridge_state" in reply.get("content", {})))


def recorded(name):
    file = RECORDED / f"{name}.json"
    return json.loads(file.read_text()) if file.exists() else []


def is_as_recorded(name, turns):
    old = recorded(name)
    return replies(old) == replies(turns) and [t["line"] for t in old] == [t["line"] for t in turns]


def pretty(value):
    return json.dumps(value, ensure_ascii=False, indent=1) + "\n"


def with_meanings(turns, old):
    """Keeps the reviewed meaning of what is unchanged; "?" makes the test fail."""
    known = {}
    for turn in old:
        for reply in turn["replies"]:
            if "content" in reply:
                known.setdefault(json.dumps([turn["line"], reply["content"]["body"]]), reply["is"])
    for turn in turns:
        for i, reply in enumerate(turn["replies"]):
            if "content" in reply:
                key = json.dumps([turn["line"], reply["content"]["body"]])
                turn["replies"][i] = {"is": known.get(key, "?"), **reply}
    return turns


def main():
    write = "--write" in sys.argv
    names = [argument for argument in sys.argv[1:] if argument != "--write"] or list(SCRIPTS)
    if set(names) - set(SCRIPTS):
        sys.exit(f"Scripts: {', '.join(SCRIPTS)}")
    services = sorted({SCRIPTS[name][0] for name in names} | {"simulated"})
    failed = changed = False
    with Server(services) as server, ThreadPoolExecutor(6) as pool:
        # "restart" takes the bridge away from the others.
        together = [name for name in names if name != "restart"]
        said = dict(zip(together, pool.map(server.talk, together)))
        if "restart" in names:
            said["restart"] = server.talk("restart")
        if not write:
            # Two answers can overtake each other. A changed sentence stays changed.
            for name, turns in said.items():
                if turns is not None and not is_as_recorded(name, turns):
                    said[name] = server.talk(name, again=True)
    for name, turns in said.items():
        if turns is None:
            failed = True
            continue
        old = recorded(name)
        if write:
            RECORDED.mkdir(parents=True, exist_ok=True)
            (RECORDED / f"{name}.json").write_text(pretty(with_meanings(turns, old)))
        elif not is_as_recorded(name, turns):
            changed = True
            print(f"\n{name}: the bot talks differently")
            print("".join(difflib.unified_diff(
                pretty(replies(old)).splitlines(True), pretty(replies(turns)).splitlines(True),
                "recorded", "now", n=2)))
    if failed:
        sys.exit("Not every dialogue came to its end.")
    if changed:
        sys.exit("If this is right: record.py --write, then review the profiles and the meanings.")
    print("Recorded." if write else "All bots say what is recorded.")


if __name__ == "__main__":
    main()
