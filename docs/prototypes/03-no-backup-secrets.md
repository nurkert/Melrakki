# Prototype 3: SDK without backup secrets

**Question.** Can a workplace device sign in, be verified and read new encrypted messages without ever storing or requesting the key backup key, the recovery key or cross-signing keys? Does a second own device refuse to send them?

**Verdict: go.** The SDK has no switch for it and asks for the secrets by default, but two small subclasses of public classes stop it. No fork and no cryptography of our own. The plan's "marked workplace device" should become an allowed list (see below).

## Setup

| Part | Version |
|---|---|
| Machine | Apple M1 Max, macOS 27.0; numbers are from this Mac |
| Dart | 3.14.2 (Flutter 3.50.2) for the test runs and restart counts below; the first version was measured on 3.12.2 (Flutter 3.44.8), marked where it matters. Dart VM, not in Flutter |
| `matrix` | 20.0.0 (2026-12-08) |
| `vodozemac` | 0.10.0, official prebuilt macOS library, SHA-256 `f1e439b1…abf23` |
| `sqflite_common_ffi`, `sqlite3` | 2.4.7, 3.9.3, database unencrypted so that files can be searched |
| Synapse | 1.167.0, image digest `f71842bc…3138a`, in Docker (colima) |

All packages were at least 14 days old; five indirect ones are held back in `pubspec.yaml` for that. Code and rerun: `prototypes/trust/README.md`.

## What the SDK does (paths in `matrix-20.0.0/lib`)

- **It asks on its own.** After verifying the own master key it requests all missing secrets at once, after 10 s and after 70 s (`encryption/utils/key_verification.dart:734`). Later, any to-device or room event from the own user triggers a request, at most every 15 minutes (`encryption/encryption.dart:120-141`, `encryption/ssss.dart:564`).
- **It asks for three secrets:** self-signing key, user-signing key, backup key (`ssss.dart:19`). It never caches the master key or the recovery key.
- **It stores them in plain text** in the table `box_ssss_cache`, and in `secureStorage` too if one is set (`src/database/matrix_sdk_database.dart:1374`).
- **It answers any verified own device** (`ssss.dart:599-620`), and forwards any room key it holds to one (`key_manager.dart:1066-1071`). There is no callback to refuse.
- **It can ask for old room keys**, for example through `event.requestKey()`. That request goes out unencrypted, through `Client.sendToDevicesOfUserIds` (`key_manager.dart:853`). An answer is accepted only while the request is pending (`key_manager.dart:1114-1129`).
- **All other messages named here pass `Client.sendToDeviceEncrypted`** (`src/client.dart:3940`). A subclass can override both methods. `m.secret.request` and `m.secret.send` are sent from one place each (`ssss.dart:553`, `:620`).

## The barriers (`prototypes/trust/lib/guards.dart`)

1. `WorkplaceClient` drops `m.secret.request` and removes the pending entry, so the SDK ignores any answer. It also drops outgoing `m.room_key_request`, ignores incoming `m.forwarded_room_key` by keeping no request pending, and forwards no room keys to the user's own devices. A contact who already had a key can still get it again, as with every client.
2. `WorkplaceDatabase` never writes or returns the secret cache.
3. A sync filter leaves out the encrypted copies of the secrets in the account data. The SDK then does not even try to ask.
4. `GuardedClient`, for the user's other devices, sends `m.secret.send` and `m.forwarded_room_key` only to own devices on an allowed list. An entry is the device ID **plus the Ed25519 key**, because a client can choose its ID at sign-in.

## Measurements

On Dart 3.14.2 the full test run passed twice in a row (18 tests, 3 min 10 s each), and once with the corrected SDK file (29 tests including the SDK's own `box_test.dart`). The first version (8 tests, 2 min 56 s) ran on Dart 3.12.2.

| Criterion | Measured | Result |
|---|---|---|
| Sign in, be verified | Password sign-in, number comparison with the phone, cross-signed afterwards | pass |
| Read new messages | Message from a contact read, answer read by the contact, another one read after a restart | pass |
| Never stores the secrets | Five secrets (recovery key, master, self-signing, user-signing, backup key), each as raw bytes, Base64, unpadded, URL-safe and hex, the recovery key also as text: none in any table of the opened database, none in its files, after 75 s and after a restart | pass |
| Never requests them | In 75 s the SDK tried 12 requests and all were stopped (count from Dart 3.12.2); with the filter it tried none. Two own devices, one unmodified, received no request | pass |
| Older messages stay locked | With an unmodified second own device that has the key, `requestKey()` sent nothing and the message stayed locked. When the test sent the request past the barrier, that device answered and the key was ignored | pass |
| Second own device refuses | An unmodified SDK posing as a workplace device asked for four secrets and for old room keys. Its device ID was on the allowed list with another key. The phone received the requests and sent nothing; no secret in the asker's database, old messages stay locked | pass |
| Database refuses alone | `storeSSSSCache` called directly on `WorkplaceDatabase` leaves nothing in the tables; a secret already there is not returned. The SDK's own class does both | pass |
| Search is not blind | Control: the same search finds the three cached secrets in the database and files of a normal device. The SDK never stores the recovery and master key, so all five were also planted in every spelling, and each was found in both places | pass |

An unrequested `m.secret.send` with the real backup key was also ignored. A message from before sign-in stayed unreadable, as intended.

**Known limit, confirmed:** an own device with the unmodified SDK gives the same asker all three secrets, and the old room key after `requestKey()`. The plan already says so for other Matrix clients.

## Plan change proposed

Section 6 says the phone marks the workplace device and other devices refuse *marked* devices. The SDK asks in the moment of verification, and the mark travels separately through sync. A device that sees the new signature before the mark would answer. Turn it round: **Melrakki gives secrets and old room keys only to own devices listed as full devices, by ID and Ed25519 key; unknown means no.** The prototype does this. The race itself was derived from the source, not reproduced.

## SDK defect found: messages missing after a restart

A new message arrives in sync but never appears in the timeline. This is the unmodified SDK, so the barriers are not the cause. `test/restart_loop_test.dart` counts it; the number varies from run to run.

| Restarts, three runs of 200 | Messages lost |
|---|---|
| Unmodified SDK, Dart 3.14.2 | 9 of 600 (2, 0, 7) |
| With the corrected file, Dart 3.14.2 | 0 of 600 |
| Unmodified SDK, Dart 3.12.2, first measurement | 10 of 600 (2, 3, 5). **Not reproducible from this repository:** its throwaway loop was not kept. The loop here is a new one |

Cause: three methods of `Box` (`src/database/sqflite_box.dart`) read from the database and then overwrite the memory cache. If a sync writes meanwhile, the old value wins. `test/database_race_test.dart` shows each case every time.

| Method | Effect until the next restart |
|---|---|
| `get` | Returns the old value, or a deleted one. The next message is added to the old list, which is then stored, so the message is gone from the local timeline for good |
| `getAll` | The same. Inside a transaction it needs no overlap: one uncached key is enough to hide a value just written |
| `getAllKeys` | Misses an added key or keeps a deleted one. The SDK uses it for room state, members, room account data and stored room keys; effects there were not tested |

It needs a chat being opened for the first time after a start while a message for it arrives, which is ordinary use. The file is identical in 21.0.0.

Reported as [matrix-dart-sdk #2641](https://github.com/famedly/matrix-dart-sdk/issues/2641). The report names `get` and `getAll`, **not `getAllKeys`**.

`prototypes/trust/patches/matrix-20.0.0-sqflite_box.patch` corrects all three. `tool/test_patched.sh` applies it to a copy of the SDK and runs the tests there. It does not cover a read that overlaps with clearing the cache, or `indexeddb_box.dart` (web), which has a similar pattern.

Without the patch, the other tests avoid the defect by reading the room once before the message is sent, which an app cannot rely on.

## Not tested

- The barriers on top of SQLCipher (prototype 1) and in a Flutter app; other platforms
- Verification by QR code; it uses the same request function
- The 15-minute repeat in real time; a forced request was tested instead
- Memory of the running process; only database and files were searched
- Element and other clients as the second own device
- Discarding room keys of chats that were not selected, and the encrypted mark itself

## What the next stage must know

- Create clients only through a factory that picks `GuardedClient` or `WorkplaceClient`. A plain `Client` has no barrier. Add a lint test, as planned for room creation.
- Put a device, with ID and Ed25519 key, on the allowed list **before** its verification finishes, or the first requests are refused; it asks again after 10 s, 70 s and later.
- A workplace device must not call `getCryptoIdentityState()` (fetches the encrypted copies despite the filter), `restoreCryptoIdentity()`, `OpenSSSS.unlock()` or `selfSign()`.
- Do not pass `secureStorage` to the workplace database, and leave `enableDehydratedDevices` off (the default).
- The filter ID is stored in the database: changing the filter later needs a new one.
- Without the filter, a workplace device that starts a verification stops at `askSSSS`; continue with `openSSSS(skip: true)`. It cannot sign other people or devices, so contacts are verified from the phone.
- `ShareKeysWith.crossVerified` was used throughout and works; the SDK's default is weaker (`crossVerifiedIfEnabled`).
- The timeline defect needs the pinned patch before 1a, until it is fixed upstream. The proof for the patch is the deterministic race test: an independent repeat of the loop lost 0 of 400 also without the patch.
- The workplace client has to be tested again after every SDK update: ignoring forwarded keys relies on the SDK reading `Client.encryption` before it handles each to-device event.
- `matrix` 21.0.0 (2026-12-19) changes key verification and adds an App Store exception for Famedly's code. 20.0.0 has no such file. Rerun these tests with every SDK update.
