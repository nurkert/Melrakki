#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Prototype 4: creates an account with many invented, bridge-like rooms.

    python3 seed.py 150      writes build/account-150.json

The mix per 1,000 rooms: 600 direct chats, 300 small groups (5 to 30 members),
90 medium ones (31 to 150) and 10 large ones (300 to 500). Seven of ten rooms are
encrypted; their seeded messages are random bytes in the shape of ciphertext, as
a new device without keys sees them. The first 60 encrypted rooms also contain
the user "sender", who sends real encrypted messages later (see sync_speed/).
"""
import base64
import json
import random
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import quote

from matrix import DOMAIN, SERVER, call, create_user, sql

GHOSTS = 600
MESSAGES = 20
SENDER_ROOMS = 60
FIRST = "Ada Ben Cleo Dario Elif Finn Greta Hugo Ida Jonas Kira Levi Mona Nils Olga Pia".split()
LAST = "Ahorn Birke Clausen Dorn Eiche Falk Ginster Hagen Iris Jasper Kiefer Linde".split()
WORDS = "the train is late again see you at eight bring some bread and thanks for photos".split()

token_line = next(line for line in (SERVER / "data/synapse/registrations/doublepuppet.yaml")
                  .read_text().splitlines() if line.startswith("as_token:"))
AS_TOKEN = token_line.split('"')[1]


def act(user, method, path, body):
    """Acts as any local user through the double puppeting registration, without rate limits."""
    separator = "&" if "?" in path else "?"
    return call(method, f"/_matrix/client/v3/{path}{separator}user_id={quote(user)}", body, AS_TOKEN)


def ensure_ghost(index, rng):
    name = f"ghost_{index}"
    user = f"@{name}:{DOMAIN}"
    try:
        call("POST", "/_matrix/client/v3/register",
             {"type": "m.login.application_service", "username": name, "inhibit_login": True}, AS_TOKEN)
    except RuntimeError as error:
        if "M_USER_IN_USE" not in str(error):
            raise
        return user
    act(user, "PUT", f"profile/{quote(user)}/displayname",
        {"displayname": f"{rng.choice(FIRST)} {rng.choice(LAST)}"})
    return user


def room_size(index, total):
    share = index / total
    if share < 0.6:
        return 1
    if share < 0.9:
        return random.Random(index).randint(5, 30)
    if share < 0.99:
        return random.Random(index).randint(31, 150)
    return random.Random(index).randint(300, 500)


def message(rng, encrypted):
    if encrypted:
        return "m.room.encrypted", {
            "algorithm": "m.megolm.v1.aes-sha2",
            "ciphertext": base64.b64encode(rng.randbytes(rng.randint(150, 400))).decode().rstrip("="),
            "session_id": base64.b64encode(rng.randbytes(32)).decode().rstrip("="),
        }
    text = " ".join(rng.choices(WORDS, k=rng.randint(2, 25)))
    return "m.room.message", {"msgtype": "m.text", "body": text}


def create_room(index, total, me, sender, ghosts):
    rng = random.Random(f"{total}-{index}")
    members = rng.sample(ghosts, room_size(index, total))
    direct = len(members) == 1
    encrypted = index % 10 < 7
    bot = ghosts[0]
    initial_state = [
        {"type": "m.bridge", "state_key": f"test://{index}", "content": {
            "bridgebot": bot, "protocol": {"id": "test", "displayname": "Test"},
            "channel": {"id": str(index)}, "com.beeper.room_type.v2": "dm" if direct else "group"}},
        {"type": "m.room.history_visibility", "content": {"history_visibility": "shared"}},
    ]
    if encrypted:
        initial_state.append({"type": "m.room.encryption",
                              "content": {"algorithm": "m.megolm.v1.aes-sha2"}})
    name = f"{rng.choice(FIRST)} {rng.choice(LAST)}" if direct else f"{rng.choice(LAST)} group {index}"
    room = act(bot, "POST", "createRoom", {
        "preset": "public_chat", "visibility": "private", "name": name,
        "initial_state": initial_state})["room_id"]
    path = f"rooms/{quote(room)}"

    with_sender = encrypted and direct and index // 10 * 7 + index % 10 < SENDER_ROOMS
    joining = [me, *(m for m in members if m != bot), *([sender] if with_sender else [])]
    for user in joining:
        act(user, "POST", f"join/{quote(room)}", {})
    act(bot, "PUT", f"{path}/state/m.room.join_rules", {"join_rule": "invite"})

    event = None
    for number in range(MESSAGES):
        kind, content = message(rng, encrypted)
        event = act(rng.choice(members), "PUT", f"{path}/send/{kind}/seed{number}", content)["event_id"]
        if number == MESSAGES - 4 and rng.random() < 0.7:
            act(me, "POST", f"{path}/receipt/m.read/{quote(event)}", {})
    return {"id": room, "with": members[0] if direct else None, "sender": with_sender}


def main():
    total = int(sys.argv[1])
    me, _, password = create_user(f"reader{total}")
    sender, _, sender_password = create_user(f"sender{total}")
    sql(f"INSERT INTO ratelimit_override VALUES ('{sender}', 0, 0)")  # it writes to 50 rooms at once
    started = time.monotonic()
    with ThreadPoolExecutor(8) as pool:
        ghosts = list(pool.map(lambda i: ensure_ghost(i, random.Random(i)), range(GHOSTS)))
        done, lock = [0], threading.Lock()

        def create(index):
            room = create_room(index, total, me, sender, ghosts)
            with lock:
                done[0] += 1
                if done[0] % 50 == 0:
                    print(f"{done[0]}/{total} rooms, {time.monotonic() - started:.0f} s", flush=True)
            return room

        rooms = list(pool.map(create, range(total)))
    direct = {}
    for room in rooms:
        if room["with"]:
            direct.setdefault(room["with"], []).append(room["id"])
    act(me, "PUT", f"user/{quote(me)}/account_data/m.direct", direct)

    target = Path(__file__).with_name("build") / f"account-{total}.json"
    target.parent.mkdir(exist_ok=True)
    target.write_text(json.dumps({
        "rooms": total, "user": me, "password": password,
        "sender": sender, "senderPassword": sender_password,
        "senderRooms": [room["id"] for room in rooms if room["sender"]]}))
    print("wrote", target)


if __name__ == "__main__":
    main()
