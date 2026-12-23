# Prototype 2: key slots

**Verdict: go** for libsodium and the slot format. The device slot was tested only with a simulated key holder; Keychain, Touch ID and Face ID are still unproven.

## Question

Can a random 256-bit vault key be wrapped in independent device, passphrase and recovery slots with nothing but libsodium's high-level functions?

## Setup

- MacBook with Apple M1 Max, 10 cores, 32 GB, macOS (Darwin 27.0.0), Dart 3.12.2 (Flutter 3.44.8). Numbers are from that version unless Dart 3.14.2 (Flutter 3.50.2) is named.
- `sodium` 4.0.4 (BSD-3-Clause), which compiles libsodium 1.0.21 (ISC) from the source archive inside the package.
- Code: `prototypes/vault/lib/key_slots.dart`, tests in `test/key_slots_test.dart` and `test/libsodium_vectors_test.dart`.

**Choice of the binding**

| Version | Needs Dart | |
|---|---|---|
| `sodium` 4.0.4, 2026-08-04 | 3.12 | used; the newest for Dart 3.12, still used on 3.14.2 |
| `sodium` 4.1.0 to 4.1.2+1 | 3.13 | |
| `sodium` 4.1.5 and later | 3.14 | |
| `sodium_libs` 4.0.1 | 3.12, Flutter 3.44 | a Flutter wrapper around `sodium` ^4.0.3; not needed, since `sodium` 4 builds the library itself |

The binding is maintained (last release 2026-12-19) but its licence names a single author, and its repository has no security policy; GitHub shows "Report a vulnerability" there, so a way to report exists. libsodium itself is the reviewed part. Section 6 of the plan names `sodium` as a trusted library, with the version pinned and known test vectors in CI because the binding has a single maintainer. Fixes appear only for newer Dart versions, so the app has to follow Dart releases. Dart 3.14.2 now allows `sodium` 4.1.5 and later; moving there is open and needs the tests below again.

## How it works

In the prototype each slot is a file of its own: one line of JSON (format, slot, parameters), a nonce, and the wrapped key.

| Job | libsodium function |
|---|---|
| Vault key, salts, nonces, IDs | `randombytes_buf` |
| Device and recovery key | `crypto_aead_xchacha20poly1305_ietf_keygen` |
| Passphrase to key | `crypto_pwhash`, Argon2id 1.3 |
| Wrapping | `crypto_aead_xchacha20poly1305_ietf_encrypt`, with the JSON line as additional data |

A slot is written to a temporary file, flushed and renamed. For the device slot the new key is stored under a new ID first, and the old one is deleted last.

**Where this differs from the plan:** on Apple and Android the passphrase slot is stored only in the system's key store, for this device only and never in a file. A copied vault then lacks it and cannot be attacked by guessing; nothing is encrypted twice. The file and its write-and-rename therefore stand for the passphrase slot on Windows and Linux only. The slot's content can stay the same.

## Measurements

| Criterion | Result | |
|---|---|---|
| Only high-level functions | The four above; no primitive is combined by hand | pass |
| Each slot opens alone | Yes, with the other two files deleted | pass (device simulated) |
| Removing or changing one leaves the others | Yes; the other files stay identical byte for byte | pass (device simulated) |
| A changed byte is detected | Every byte of all three files (136, 177 and 103 bytes) changed. Device and recovery: each of the 8 bits. Passphrase: one bit per byte, because each try costs an Argon2id run. Also truncated files and a slot copied onto another | pass |
| The header is authenticated | For each slot, the test finds the wrapping key itself and decrypts through the AEAD: the original header works, a header with any one byte changed, or none, is refused. A header with an added space, the same JSON and the same key, does not open through the library either. With the additional data removed from a copy of the library, all six of these tests fail, while the byte-change tests above still pass | pass |
| An interrupted write loses nothing | 100 `SIGKILL`s during 1,574 rewrites of the recovery slot; 10 left a temporary file (29 and 35 in earlier runs). Every time exactly one of the last two keys opened the slot, and the other slots still worked. Replacing the device slot was interrupted after each step | pass (files only) |
| Passphrase unlock 0.3 to 1.0 s | **566 ms** (541–596) with 256 MiB and 4 passes | pass |

Opening the passphrase slot, from reading the file to the vault key, median (range) of 15 in milliseconds, on the Mac while other builds ran (load about 11):

| Memory | 3 passes | 4 passes | 5 passes | 6 passes |
|---|---|---|---|---|
| 64 MiB | 96 (94–105) | 134 (129–140) | 161 (157–167) | 190 (181–197) |
| 128 MiB | 213 (200–256) | 267 (258–279) | 340 (328–352) | 416 (399–479) |
| 256 MiB | 432 (416–451) | **566 (541–596)** | 713 (693–818) | 913 (844–936) |

**Known answers.** XChaCha20-Poly1305 matches the start of the ciphertext and the tag of the example in `draft-irtf-cfrg-xchacha-03`. Argon2id matches `argon2-cffi` 25.1.0, which contains the reference implementation.

**Dart 3.14.2.** All 28 slot and vector tests pass, with 100 kills during 1,014 rewrites, 47 of which left a temporary file. Passphrase unlock with 256 MiB and 4 passes: 575 ms (561–588) at a load of about 4. An earlier run on this version, while the Mac was overloaded (load about 55), took 1126 ms (563–1581): on a busy computer unlocking can exceed 1 s.

**Linux, extra.** The 22 tests that existed then, including the 100 kills, also pass in `dart:3.12.2` (Debian 13, arm64) with `build-essential` installed.

## Not tested

- The real device slot: Keychain, Secure Enclave, Touch ID, Face ID, Android Keystore, Windows Hello. The interface `DeviceKeyHolder` is held in memory here.
- **The passphrase slot in the system key store** (Apple and Android), and there above all **an interrupted replacement of the entry**. Write-and-rename does not apply to a Keychain or Keystore entry, so the 100 kills say nothing about it. Due together with the real device slot: write the new entry under a new ID, check that it opens, delete the old one last, and kill the process at every step.
- iPhone, Android, Windows, x86 and slow computers, neither for time nor for the 256 MiB of memory.
- Power loss. `SIGKILL` proves only that a stopped process does no harm. Dart flushes the file, but cannot flush the directory.
- Progressive delay after wrong passphrases.

## What the next stage must know

- **API.** `SodiumSumoInit.init()` returns `FutureOr<SodiumSumo>`. `crypto_pwhash` exists only on `SodiumSumo`. Keys are `SecureKey` in protected native memory; call `dispose()`. Run Argon2id through `sodium.runIsolated`, otherwise the interface stops for half a second.
- **Cost limits apply to reading too.** The parameters are read before anything is authenticated. Without limits a changed file could ask for gigabytes of memory. The prototype accepts 64 MiB to 1 GiB and 3 to 16 passes. Measure on the oldest iPhone and a slow PC before fixing the standard.
- **Changing a passphrase does not change the vault key.** Whoever copied the old slot file and knows the old passphrase can still open the vault, also a later copy. If a passphrase or recovery key may be known to others, a new vault key and `PRAGMA rekey` are needed. The interface has to say this. An old slot file put back is not detected either.
- **Removing a slot** must also delete its temporary file, or a working copy stays behind; `remove` does this. On SSDs a deleted file is not certainly gone.
- **Recovery key:** show and confirm it before the old slot is replaced. The 64 hex digits here are a placeholder; the form for paper is a design question.
- **Unicode:** the same passphrase can be typed as different bytes (`ü` as one or two code points). Normalise it before hashing, with an established package; the prototype does not.
- **Build:** `sodium` runs libsodium's `configure` and `make` in the build hook. CI and developers need a C toolchain, on Windows also bash; compiling both libraries' hooks and one program took 45 s here the first time. It pins `code_assets` to 1.x.
