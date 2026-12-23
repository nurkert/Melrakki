# Prototype 1: SQLCipher under the Matrix SDK

**Verdict: go**, tested in plain Dart on macOS. One correction to the plan: the hook source is called `sqlcipher`, not `sqlcipher4`.

## Question

Does the Matrix SDK run on an encrypted database, without leaving plain text in any file and without a noticeably slower first sync?

## Setup

- MacBook with Apple M1 Max, 10 cores, 32 GB, macOS (Darwin 27.0.0), Dart 3.12.2, programs compiled ahead of time with `dart build cli`. Other builds ran at the same time (load 10 to 20). Dart 3.12.2 came with Flutter 3.44.8; all numbers belong to it unless Dart 3.14.2 (Flutter 3.50.2) is named.
- `matrix` 20.0.0, `vodozemac` 0.10.0 with its prebuilt library (hash checked), `sqlite3` 3.9.3 with `source: sqlcipher`, `sqflite_common_ffi` 2.4.7, `sqflite_common` 2.5.17.
- The library reports SQLCipher 4.21.0 community, SQLite 3.54.1, CommonCrypto; 4096-byte pages, HMAC-SHA512.
- Synapse v1.167.0 (`sha256:f71842bc…3138a`) in Docker with SQLite; invented users, registered by shared secret.
- Code: `prototypes/vault/`, mainly `test/sqlcipher_test.dart` and `bin/sync_comparison.dart`.

Exact versions are in `pubspec.lock`; all were at least 14 days old. Five transitive packages are held back for that reason.

## Measurements

| Criterion | Result | |
|---|---|---|
| Sign in, sync, send and read encrypted messages | Two new devices in an encrypted room exchange text both ways and an encrypted file; the server saw `m.room.encrypted` | pass |
| Restart | New process, same device ID, no sign-in; old messages come from the database, a new one is sent and read | pass |
| `PRAGMA cipher_version` not empty | `4.21.0 community` | pass |
| Marker in no file | No hit in either journal mode after chat, restart, 10 forced kills each, and another restart | pass |
| A wrong key does not open it | One changed bit, no key, and the system's `sqlite3` all fail; the file stays usable | pass |
| First sync at most 25 % slower | See below | pass |

**How the marker was searched.** Besides the marker (message text, room name, file name, file content) the scan looks for both access tokens, room ID, user name, password and database key; as raw bytes, UTF-16, hexadecimal and Base64 at three alignments.

- *Control:* the same run without encryption finds all of them except password and key, so the scan works.
- *Every file:* the process ran under `sandbox-exec` and could write only the database files and their `-wal`, `-shm` and `-journal`. The system log shows no attempt to write any other file, also no temporary one; a forbidden write by `touch` does appear there. **The log can drop single entries:** in a check with five forbidden writes per run, the first was missing in 2 of 9 runs. So it shows that there are no systematic writes elsewhere; it does not prove that there was not a single one.
- *Forced kills:* `SIGKILL` while messages were being sent, as soon as a journal with content existed. In the last full run a filled journal was left behind in 10 of 10 kills in WAL mode and 10 of 10 in DELETE mode (9 of 10 in an earlier run). Each time `cipher_integrity_check` and `integrity_check` were clean.

**First sync**, median (range) of 15 runs per variant in milliseconds. Each run is a new process, device and database; variants alternate; WAL mode. "Processing" is the part from the server's answer to the committed transaction, where the database matters.

| Account | Part | Plain | Encrypted | Difference |
|---|---|---|---|---|
| 200 rooms, 30 messages each | total | 1745 (1379–2095) | 1668 (1359–1905) | −4.4 % (noise) |
| | processing | 142 (124–179) | 151 (135–161) | +6.7 % |
| 600 rooms, 20 messages each | total | 5491 (5393–5947) | 5590 (5347–6026) | +1.8 % |
| | processing | 542 (510–577) | 565 (544–618) | +4.2 % |

A second series, measured independently on the same Mac and Dart 3.12.2 with a fresh Synapse, gave +4.7 % for 200 rooms (1430 to 1497 ms, 15 runs) and +3.2 % for 600 rooms (4364 to 4502 ms, 9 runs). **Result: within noise, at most about 5 % of the total in two series.** Encryption does not make anything faster; the −4.4 % is noise.

Most of the total is Synapse computing the answer. The rooms in this comparison are unencrypted.

**Wrong library** (`tool/check_guard.sh`). With `source: sqlite3` or `system`, our check refuses before the first write; an empty file of 0 bytes remains. `source: sqlcipher4` stops the build with "Unknown source".

**Dart 3.14.2.** All tests and `tool/check_guard.sh` pass again with the same package versions, with a filled journal after 10 of 10 kills in both modes. The first sync was not timed again on this version.

**Linux, extra.** In `dart:3.12.2` (Debian 13, arm64) the hook delivers SQLCipher 4.21.0 with OpenSSL 4.1.1 linked in statically, and the version check passes. The Matrix run and the marker test were not done there.

## Not tested

- Flutter, a packaged app, and every platform except macOS arm64 (Linux: only the version check). In Flutter another plugin may load the system's SQLite, so the plan's check in the packaged app stays necessary. **Open for stage 1a:** the marker test and the `cipher_version` check in the packaged app.
- Power loss, a crash with a crash report, swap, playing media, several accounts, an account with 1,000 rooms (prototype 4), and a slow disk.
- The marker scan covers files, not the memory of the process.

## What the next stage must know

- **Opening.** `databaseFactoryFfi.openDatabase` with `onConfigure`: first `PRAGMA cipher_version`, then ``PRAGMA key = "x'<64 hex digits>'"``, then read `sqlite_master`. `PRAGMA key` itself never reports a wrong key; the first read does. See `lib/encrypted_database.dart`. Pass the result to `MatrixSdkDatabase.init(name, database: …)`.
- **Raw key only.** The `x'…'` form skips SQLCipher's PBKDF2, which a random key does not need. The SDK's `SQfLiteEncryptionHelper.applyPragmaKey` wraps the key in single quotes, so the raw form does not fit into it, and it checks the result only with `assert`. Do not use it.
- **Exceptions and `print` leak** (read in the source). The text of a `sqflite` exception contains the SQL and its arguments: message text, tokens, or the key. `sqflite_common` also calls `print` with it when opening or closing fails. Catch at our boundary, never log these exceptions, and run the database in a zone whose `print` discards.
- **The SDK deletes on failure** (read in its source, not provoked). If `Client.init` throws for almost any reason, it calls `clear()` and wipes the local session, including message keys that are not backed up; if that fails it deletes the database. Open and check the database before handing it over. `ClientInitException` also carries the access token and the pickled Olm account.
- **Attachments.** `fileStorageLocation` must stay unset, since the SDK would write files there in plain text. Without it nothing is cached, and a file whose upload is interrupted is gone after a restart, although the plan wants it kept in the outbox. Way out, untested: a subclass of `MatrixSdkDatabase` that overrides `supportsFileStoring`, `storeFile`, `getFile` and `deleteFile` to use a table.
- **Secrets.** `secureStorage` must stay unset, otherwise the SDK keeps tokens and backup secrets in a second place.
- **The key passes through Dart strings,** because it is set by SQL. It cannot be wiped with certainty; the plan already says so for Dart memory.
- **`cipher_integrity_check`** returns no rows when all is well; `integrity_check` returns `ok`.
- **vodozemac.** Plain Dart needs the prebuilt library of exactly the same version (`tool/fetch_vodozemac.sh`); Flutter uses `flutter_vodozemac`.
- `matrix` 20 uses the types `RoomId`, `UserId`, `EventId` and `DeviceId` instead of plain strings.
