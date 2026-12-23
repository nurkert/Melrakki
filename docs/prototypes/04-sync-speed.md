# 4 Sync speed

**Question:** Is classic sync with the Matrix SDK fast enough for the chat list, with 150 and with 1,000 rooms, without blocking the interface?

**Verdict: fallback.** The SDK as it comes misses two criteria with 1,000 rooms. With the slim filter for the first sync, plus decoding the answer in a helper isolate, every series meets all limits by its median. The first sync has no safe margin, though: of 28 cold runs with 1,000 rooms at least 2 took longer than 15 s (up to 15.8 s), both on a busy Mac.

## Setup

- MacBook with M1 Max, 10 cores, 32 GB, macOS (Darwin 27.0). Development machine, shared with other work; load average 4 to 10 during the runs on Dart 3.12.2; the later ones name theirs.
- Reference server from `server/`: Synapse 1.167.1 and PostgreSQL 17.11 in colima (4 cores, 8 GB), over loopback.
- `matrix` 20.0.0, `vodozemac` 0.10.0 (prebuilt library), `sqflite_common_ffi` 2.4.7, `sqlite3` 3.9.3, Dart 3.12.2 (Flutter 3.44.8), compiled ahead of time with `dart build cli`; series E to G with Dart 3.14.2 (Flutter 3.50.2) and the same packages. Numbers without a version are from 3.12.2. No Flutter engine; database not encrypted.
- Accounts made by `seed.py`: 60 % direct chats, 30 % groups of 5 to 30, 9 % of 31 to 150, 1 % of 300 to 500 members; 20 messages per room; 70 % of the rooms encrypted.
- Each run: new device and empty database, first sync, another user sends one real encrypted message into each of 50 rooms, resume in a new process, sign out. "Cold" restarts Synapse before each first sync.
- "Usable" means: all rooms are there, sorted, each with name and preview, counted from the start of the sign-in. Resume counts from opening the database and includes the decrypted previews (50 of 50 in every run).
- Blocking: a 1 ms timer in the isolate; the longest gap counts. Idle (5 times 5 s, not compiled ahead of time), the meter itself shows 8 to 13 ms, so values up to about 13 ms are noise.

## Measurements

Median [min .. max], Synapse cold.

| 1,000 rooms | Limit | SDK default (3 runs) | Slim start + offload (series C, 5 runs, the fastest on 3.12.2) |
|---|---|---|---|
| First sync until usable | 15 s | **16.1 s** [16.0 .. 16.1], fails | 11.1 s [11.1 .. 11.2] |
| Resume, 50 changed rooms | 2 s | 0.24 s [0.23 .. 0.27] | 0.19 s [0.18 .. 0.22] |
| Longest block, first sync | 16 ms | **177 ms** [172 .. 178], fails | 5.7 ms [5.2 .. 6.0] |
| Longest block, resume | 16 ms | 12.7 ms [12.7 .. 14.6] | 12.6 ms [12.0 .. 12.9] |

| 150 rooms (3 runs) | Limit | SDK default | Slim start + offload |
|---|---|---|---|
| First sync until usable | 5 s | 2.7 s [2.3 .. 3.1] | 2.6 s [2.3 .. 2.6] |
| Resume, 50 changed rooms | 1 s | 0.20 s [0.16 .. 0.24] | 0.22 s [0.18 .. 0.22] |
| Longest block | 16 ms | 12.0 ms [11.8 .. 13.0] | 8.6 ms [3.5 .. 10.0] |

One earlier single run of the default with 150 rooms blocked for 22.8 ms, so the default is borderline there too.

**All cold series of slim + offload, 1,000 rooms:**

| Series | Dart | Runs | First sync | Longest block, first sync | Resume | Longest block, resume |
|---|---|---|---|---|---|---|
| A | 3.12.2 | 3 | 13.0 s [12.3 .. 14.4] | 8.8 ms [5.4 .. 15.3] | 0.22 s | 12.6 ms [12.6 .. 12.7] |
| B | 3.12.2 | 5 | 12.5 s [12.3 .. 13.9] | 6.6 ms [5.8 .. 12.6] | 0.21 s | 13.3 ms [12.2 .. 13.8] |
| C | 3.12.2 | 5 | 11.1 s [11.1 .. 11.2] | 5.7 ms [5.2 .. 6.0] | 0.19 s | 12.6 ms [12.0 .. 12.9] |
| E | 3.14.2 | 5 | 12.9 s [12.8 .. **15.3**] | 6.8 ms [6.0 .. 7.6] | 0.21 s | 12.8 ms [12.4 .. 13.1] |
| F | 3.14.2 | 5 | 13.8 s [12.7 .. **15.8**] | 6.1 ms [5.4 .. 10.2] | 0.18 s | 11.9 ms [11.6 .. 13.5] |
| G | 3.14.2 | 5 | 10.9 s [10.9 .. 13.1] | 5.5 ms [5.1 .. 5.7] | 0.19 s | 11.9 ms [11.5 .. 12.4] |

On Dart 3.12.2 the range over all runs is 11.1 to 14.4 s. These are 13 runs (3 + 5 + 5); an earlier count of 11 was wrong. Series B was missing from the first version of this file. It was possibly built with the `timeout=0` variant named below; the program was not kept.

E to G ran on a freshly created server without the ephemeral limit (see below). Load average (1 minute) at the start and end: E 5.8 and 5.8, F 10.6 and 4.3, G 3.0 and 4.9; other builds and measurements ran on the Mac. The slow runs lie in the server's answer: the SDK's share stayed at about 0.3 s. Load is the likely cause, not a proven one.

**Read receipts.** The slim filter used to contain `ephemeral: limit 0`. It is removed: the filter is used once, and later syncs deliver only changed receipts, so on a server that honours the limit the existing ones would stay missing. Synapse 1.167.1 ignores it. Asked three times with and three times without it, in turn, it sent the same 3.76 MB with ephemeral events in 721 of 1,000 rooms; times were 12.5 to 13.3 s with and 12.1 to 16.5 s without it. A test keeps the limit out of the filter.

With warm caches: default 9.8 s, slim + offload 5.6 s (3 runs each).

**Each part alone, 1,000 rooms cold, 3 runs:** slim only 12.7 s but 97 ms blocked; offload only 14.5 s [14.3 .. 15.6], and 45 ms blocked shortly after. Both are needed.

**Where the time goes.** Almost all of it is Synapse. Asked without the SDK (`server_time.py`, separate runs), it needs 11.5 to 11.9 s for the slim answer (3.8 MB) and 11.7 to 13.8 s for the default (9.7 MB), roughly 12 ms per room. The SDK adds about 0.3 s (slim) or 1.3 s (default). The block is `jsonDecode` of the whole answer in the generated `sync` method.

**Whole SDK in its own isolate** (slim, 8 runs): the interface isolate stayed below 16 ms in all first syncs but one, which had 17.4 ms. Five of these runs also sent `timeout=0` on the retry, which made no measurable difference and was removed. Possible cause: isolates of one program share a heap and its collector; not investigated. It is no better than offloading here.

## Open for stage 1a

- **Repeat inside the app with SQLCipher and on an iPhone.** This is an acceptance item: the 16 ms are about the interface isolate, but were measured in a command-line program without Flutter. The 12 to 14 ms at resume leave little room for drawing on the same isolate.
- **The 15 s for the first sync have no safe margin.** Repeat on a quiet machine with a server of realistic size, and look at Synapse's time per room.

## Not tested

- iPhone, slow PC, Linux; Flutter's own frame timing; SQLCipher under it (prototype 1); a real network. The block at resume (12.6 ms) sits at the meter's noise here, but a slower machine may exceed 16 ms.
- 50 different senders: all 50 messages came from one device. Restoring keys from key backup: seeded messages stay unreadable, as on a new device before recovery.
- More than one new message per room, and gaps larger than the timeline limit.

## For the next stage

- Subclass `Client` and override `sync()`, see `TunedClient` in `prototypes/server/sync_speed/lib/clients.dart`: about 40 lines, no fork. Compare it with the generated method on every SDK update.
- **Slim filter only while `since == null`.** The constructor's `syncFilter` is stored on the server and in the database and used for good; a timeline limit of 1 there would tear holes into every chat.
- **`init` and `login` give the first sync 10 s** (`timeout` zero plus 10 s) and then swallow the failure: they return without rooms. With 1,000 rooms cold that happened every time. The sync loop tries again and succeeds, so keep `backgroundSync` on, and take readiness from `onSync`, never from the future of `login`. The interface must not show this first error.
- After the first sync the SDK asks for the members of every encrypted room, one request after the other, before it syncs again: 12 s more with 1,000 rooms (settled after 22.7 s). New messages wait that long. Worth a contribution upstream or a look in stage 1a.
- sqflite resolves relative database paths to a folder of its own; pass absolute ones.
