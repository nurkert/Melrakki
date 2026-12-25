# <picture><source media="(prefers-color-scheme: dark)" srcset="../../brand/headers/prototypes-dark.svg"><img src="../../brand/headers/prototypes-light.svg" alt="Stage 0 prototypes" width="830"></picture><rp>Stage 0 prototypes</rp>

The pass criteria below were written on 2026-12-23, before any prototype started. They are not changed afterwards; if one turns out to be wrong, the result says so and gives the reason.

Every result file has the same parts: question, setup with exact versions, measurements, verdict (**go**, **fallback** or **plan change**), what was not tested, and what the next stage must know. Prototype code lives in `prototypes/` and is never imported by the app. Numbers from the development Mac are marked as such; they do not stand for an iPhone or a slow PC.

| # | Prototype | Passes when | Fallback if not |
|---|---|---|---|
| 1 | SQLCipher under the Matrix SDK | The SDK runs on an encrypted database: sign in, sync, send and read encrypted messages, restart. `PRAGMA cipher_version` is not empty. A marker text is found in no file, including journals and temporary files. A wrong key does not open it. Initial sync takes at most 25 % longer than unencrypted | None: plan change |
| 2 | Key slots | A random 256-bit key is wrapped in independent device, passphrase and recovery slots, using only libsodium's high-level functions. Each slot opens alone; removing or changing one leaves the others working; a changed byte is detected; an interrupted write loses nothing. Passphrase unlock takes 0.3 to 1.0 s on the Mac | None: plan change |
| 3 | SDK without backup secrets | A device can sign in, be verified and read new encrypted messages without ever storing or requesting the key backup key, the recovery key or cross-signing keys, proven by searching its opened database. A second own device refuses to send them | None: plan change |
| 4 | Sync speed | Account with 1,000 rooms on the reference server: first sync until the chat list is usable at most 15 s, resume with 50 changed rooms at most 2 s, and the interface isolate is never blocked longer than 16 ms. Realistic account with 150 rooms: 5 s and 1 s | Slim filter first, rest in the background; otherwise plan change |
| 5 | OpenID token with four bridges | WhatsApp, Signal, Telegram and Meta bridges accept `openid:` tokens at `whoami` in the reference setup, refuse a wrong and an expired one, and list their login flows. No real account is used | Bot commands, as named in the plan |
| 6 | OpenPGP | Encrypt, sign, decrypt and verify in both directions with GnuPG, v4 Ed25519/X25519 and RSA import. Refuses missing integrity protection, SHA-1 and MD5 signatures, expired and revoked keys. The licence of the chosen library allows the App Store together with our exception | rPGP plus rpgpie |
| 7 | Mail rendering | At least 40 hostile and 40 ordinary invented mails: no script, no request, no form, no hidden text shown as visible; ordinary mails keep text, links, lists, tables and images. A 1 MB mail renders without blocking the interface isolate longer than 16 ms | Plain text plus the original view |
| 8 | Glass | Refraction, frosted and solid level behind one component on macOS; frosted on Linux without Impeller. At most 4 ms extra per frame for one header and one composer at 1440 × 900 on the Mac | Frosted, then solid |
| 9 | Lanes | 10,000 rows with random heights, four lanes, paging and late messages: no visible seam, no scroll jump, 99 % of frames within 8.3 ms on the Mac, the graph at most 1 ms of it | Simpler lanes without bends inside rows |
| 11 | [Playback and recording](11-playback.md) | Sound, video and voice recording on all five platforms with decrypted media only in memory: no file, no port. Ogg/Opus, AAC, MP3, H.264, WebM; the 17 criteria stand in the result file | libmpv through its stream callback |
| 14 | [Threads, and holding a message](14-threads-and-holding.md) | Criteria of 24 December 2026, from the build plan of stage 1b. Threads right in both directions with Element; 1,000 thread messages known after 100 deletions and a restart; all 8 orders of receipts give the same count here and on the server; a held message moves 0 px at rest and at most 1 px in a fling over 500 random changes; pictures of the lines at five pixel ratios | Our own relation; a note in Dart; only receipts for all; a cross-fade; lines 3 / 1.5 / 2 at distance 18 |

| # | Check | Passes when |
|---|---|---|
| A | Homeserver as a normal process | Synapse starts without Docker on macOS from pinned packages, answers within 60 s, and a client signs in |
| B | Hosting of the Linux repositories | A place for a signed apt and Flatpak repository exists that allows the expected size and traffic, at no or named cost, with rules quoted from its documentation |
| C | Threads | The Matrix SDK's thread support is described by reading its source and a test; for each of the four bridges it is known whether it delivers `m.thread` |
