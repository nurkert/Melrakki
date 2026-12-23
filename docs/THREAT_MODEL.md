# <picture><source media="(prefers-color-scheme: dark)" srcset="../brand/headers/threat-model-dark.svg"><img src="../brand/headers/threat-model-light.svg" alt="Threat model" width="830"></picture><rp>Threat model</rp>

What Melrakki protects, against whom, and where it stops. Every pull request that touches encryption, sign-in, storage, notifications, bridges or mail rendering checks this file and updates it. The measures are specified in section 6 of the [plan](PLAN.md); the "Proof" column says how we know they work. Until the named stage is built, a measure is planned, not present.

## What is worth protecting

| Asset | Where it is |
|---|---|
| Message and mail text, attachments, drafts, search index | Vault (encrypted database) |
| Matrix access token, message keys, cross-signing and backup keys | Vault |
| Mail passwords and tokens, PGP private keys | Vault |
| Vault key | Only wrapped, in the key slots |
| Who talks to whom, and when | Vault; also known to the homeserver, bridges and mail servers |
| People, rules, topics | Vault; synced only in encrypted form |
| Copy of the system address book, if the user allows it | Vault of this device; never synced |
| Trust in updates | Signing keys, kept outside the repository |

## Who attacks, and what they can do

| # | Attacker | Able to |
|---|---|---|
| A1 | Thief or finder of a device | Copy the disk, try passphrases offline, read backups |
| A2 | Person at the unlocked computer | Use the app until it locks |
| A3 | Another program of the same user | Read files, clipboard, keyring on Linux, temporary files |
| A4 | Administrator or malware with system rights | Everything, including memory, keyboard and replacing the app |
| A5 | Network, including a company proxy with its own certificate | Read and change traffic outside end-to-end encryption |
| A6 | Homeserver or its operator | Withhold, reorder and inject events; add devices; see metadata |
| A7 | Bridge or bridge operator | Read and forge everything of the bridged network |
| A8 | Sender of a message or mail | Choose every byte of text, HTML, attachments, links, names and headers |
| A9 | Contact who leaves or turns hostile | Keep copies, send crafted events |
| A10 | Someone who changes a dependency, build or download | Run code in our app or in CI |

## What we do about it

| # | Threat | Attacker | Measure | Proof | Stage |
|---|---|---|---|---|---|
| T1 | Reading files of a locked or closed app | A1, A3 | SQLCipher for everything, key only in slots, `cipher_version` checked before any write | Marker-text test over all files, also after killing a process, among others while it is sending; cipher check in each packaged app. Outside the vault lies only whether the app is light or dark, so that it does not flash when it starts | 0, 1a |
| T2 | Guessing the passphrase from a copied vault | A1 | Argon2id with a fixed minimum cost; on Android and in signed Apple builds the slot lies only in the system's key store, so a copy lacks it; on Linux, Windows and in an unsigned Mac build it is a file and Argon2id is the protection; random recovery key; wrong passphrases are delayed, also after a restart | Known test vectors; cost measured in stage 0; the options sent to the key store are tested | 0, 1a |
| T3 | Open computer | A2 | Automatic lock that closes the database and drops keys, even if a transaction hangs; a clock set back locks at once. The screen is empty before the files close, and drafts are stored first. A lock or sleep of the computer also counts while the passphrase is still being checked. Restarting the desktop process is planned | Lock test looks for keys and text in files; timing and clock tests; widget tests look for texts, labels and state after a lock, and lock in the middle of opening, sending, signing out and closing. Looked at by hand on 23 December 2026: the heap of a profile build on a Mac held messages and a draft while open and none of them after a lock | 1a |
| T4 | Leaks beside the vault: temporary files, logs, clipboard, previews | A3 | Decrypt in memory, the app prints event codes only and drops every other output, including Flutter's error reports; covered app switcher, on Android also no screenshots. Password managers and the system's autofill are offered only the user name and password of the server, nothing else that is typed. The sensitive clipboard flag is planned | Marker-text test after opening media; logger has no text parameter; test that the Matrix SDK's own logger prints nothing; `tool/test_real_app.sh` searches the data and the output of the real app | 1a |
| T5 | Sending to a device the user never approved, or to the wrong person | A6, A9 | Keys only to cross-signed devices, stop on changed identity. The first identity seen is trusted and kept in our own table, because the SDK forgets it. Listed keys count only under their own name and for their own use. Two members with the same name are shown with their Matrix IDs; letters that only look alike are not found. Both sides can see and compare the same value for an identity | Tests against Synapse with unsigned device, changed identity and contact without keys; tests with a server that lists false identities and devices of others | 1a |
| T6 | A chat that is silently unencrypted | A6 | Rooms created in one place with encryption in the initial state. A chat that was ever encrypted stays so in our own table, whatever the server says | `tool/check_rules.py` finds the SDK's create functions outside `app_matrix`; tests with every one of them, and with a server that leaves the encryption out or removes it by a leave and a join | 1a |
| T7 | Forged bridged messages | A6, A7 | A message counts as bridged only when a cross-signed device of the confirmed bot encrypted it; label "secured up to the bridge" | Forged ghost message test | 2 |
| T8 | Hostile mail content: scripts, forms, trackers, hidden text | A8 | Allow-list into our own blocks, no browser engine, no remote content unasked | Corpus of hostile mails; fuzzing | 0, 3a |
| T9 | EFAIL and unsafe OpenPGP input | A8, A5 | No external content in decrypted mail; refuse missing integrity protection, SHA-1 and MD5 signatures | EFAIL tests; both directions with GnuPG | 0, 3b |
| T10 | False sender | A8 | Show who really sent it; DKIM through a library; signature valid only for the From address | Invented mails with mismatching senders | 3a, 3b |
| T11 | Reading or changing traffic | A5 | TLS only, also after redirects, no plain-text fallback, system certificates | Test servers without TLS and with a wrong certificate are refused | 1a, 3a |
| T12 | Denial of service by huge or endless input | A8, A6 | Size limits, parsing off the interface isolate, `re2` for user rules | Tests with oversized input and slow patterns | 1a, 3a, 4 |
| T13 | Workplace computer collects long-term secrets | A4 | Never requests or stores backup, recovery or cross-signing keys; other Melrakki devices send them only to listed full devices | A signed device that is not listed asks for secrets and old room keys; database searched | 0, 1b |
| T14 | Notices reveal content on a locked phone | A2 | "New message" only; the opt-in uses a separate small store and says that it weakens the lock | Test gateway sees neither sender nor subject | 3b, 5 |
| T15 | Poisoned dependency or build | A10 | Exact versions, 14 days waiting time, actions pinned to commits, vulnerability scan, also of the Rust packages in the Matrix encryption library, with every exception explained and limited in time; one fixed Rust version; no release secrets in pull requests. Gap: the build tool of that library resolves a few packages of its own at build time. They are scanned, but only after they ran, and not held back for 14 days | CI checks; SBOM and provenance per release | 0, 6 |
| T16 | Malicious update | A10, A5 | Signed packages, separate keys, manual approval of releases | A wrongly signed package is refused | 5, 6 |
| T17 | Prompt injection into classifiers or the later companion | A8 | Message text is data only; results are suggestions, sending needs a click | Hostile sample mails | 4 |
| T18 | The address book leaves the device, or helps a forger to look known | A6, A7, A8 | Off by default, read only, never uploaded or synced; a number is looked up at a service only one by one after a tap; an entry never replaces the check of the sender | Search for contact data in all requests, logs and synced data; forged mail from a known address | 2, 4 |
| T19 | Changing or deleting the words of somebody else: forged edits and deletions, answers to another message, odd or endless relations | A6, A8, A9 | An edit counts only from the sender and only if it is protected as well as the message; otherwise the old text stays and the message says that a newer version is hidden. The server can still move an honest edit to another message of the same sender, see below. A deletion or a change of the chat inside an encrypted event is not carried out, because no server could check it, and neither is a deletion that names two messages. What the server adds to an event is dropped except for a few checked fields. An answer shows one message and not its own one, so circles end. A deletion that was chosen is remembered on the device until it was carried out, also for a message that is not loaded, and a refusal is said. Symbols and pins are limited, names and texts are cut and cleaned | Tests with forged edits, hidden deletions, a stranger's keys, circles, thousands of reactions and odd names; edits and deletions between three accounts and a hidden deletion against Synapse | 1a |
| T20 | A stranger gets in touch: false invitations, names that pass for somebody else, links that lead elsewhere | A6, A8, A9 | An invitation shows the full ID of the inviter, and nothing it points to is loaded. What it says about the chat, also that it is encrypted, is dropped after joining. A link becomes a checked value or nothing; only a tap asks a server about it, and joining is a second step. The same holds for `matrix:` links from other apps; one of them waits in memory while the app is locked, and nothing else of the system reaches the navigation. A name that has the form of a Matrix ID is not shown, unless it is the person's own, so nobody can carry the address of a friend; the ID beside a chat with a common name is never taken from a name inside it. Two people or chats with the same name are shown with their IDs, but letters that only look alike are not recognised. A chat with one person is taken again only if it is encrypted and nobody else is in it, and is shown as one only as long as nobody else is in it, whatever the inviter said. Names and texts are cut and cleaned. A thousand invitations take the room of two, behind people the user knows | Tests with odd and false invitations, names that pose as IDs, about 40 malformed links, and servers that answer nonsense or without an end; three accounts against Synapse | 1a |
| T21 | A picture for a chat tells where it was taken | A6, A9 | It is decoded and drawn again by Flutter at a small size, never sent as the file it was | A picture with a hidden place is sent through Synapse and searched | 1a |

## What we do not protect against

- **An open app on a computer someone else controls (A4).** Screen, keyboard and memory are readable then. No app can prevent it.
- **A replaced app or a recorded passphrase (A4).** The next unlock gives everything away.
- **Remains in memory.** Dart cannot guarantee that memory is overwritten. We overwrite native key buffers and end processes or isolates; copies in the managed heap may stay until the memory is reused. On iOS and Android keys can remain in a suspended process until the lock time is checked on return. SQLite cannot be stopped inside a statement: one that runs longer than the lock waits (two seconds) keeps its database and key until it ends.
- **Android's key store holds a key, not our entry.** The passphrase slot and the device key lie in the app's private preferences, encrypted with a key that never leaves the Android Keystore. A copy to another device is useless; someone who runs code as this app on the unlocked device can read the passphrase slot and then guess.
- **Old slots.** Changing the passphrase or recovery key does not change the vault key. An old copy of a slot still opens the vault with the old secret.
- **Swap and hibernation files.** They depend on the disk encryption of the system.
- **Metadata.** Homeserver, bridges and mail providers see who communicates and when. The network sees which servers are used.
- **What a message belongs to.** Matrix does not encrypt relations: the homeserver sees reactions with their symbol, which message is answered, edited or pinned, and the reason for a deletion. It can invent or hide reactions and pins and make an answer point to another message. It can also assign an edit to another message of the same sender, which then shows words they wrote for something else. Against this every edited message is marked and shows its versions, and a hidden newer version is a warning. The screens say that reactions and the reason for a deletion are not encrypted. In an encrypted chat nothing but a single emoji can leave as a reaction.
- **What a chat is.** Matrix does not encrypt its name, topic, picture, address, members, roles, or the reasons for removing somebody and for asking to join. The servers of its members see them, for a public chat everybody. Who put the user out of a chat, and why, is what the server says.
- **Lists of the account.** The homeserver knows which people are ignored, which chats are muted and which are chats with one person. It also sees what is searched in its directory, and which links the user looks at in a preview; the servers named in a link can learn that somebody asks.
- **Read receipts and typing.** The server always learns how far the user has read, the others in the chat only if the user allows it. Typing is told to both.
- **Bridges (A7).** They must decrypt to do their job.
- **A company proxy (A5)** reads mail, passwords and sign-ins, though not encrypted Matrix content.
- **Copies at recipients (A9).** Deleting "for everyone" is a request.
- **Other Matrix clients of the user** do not know the workplace mark and may answer requests for secrets.

## Open points

Debug builds are for invented data only. The development tools inside them keep old states of the app in memory, also after a lock, and let any program on the computer ask for them. Never put a real account into one, and never give one away.

The OpenPGP library (T9) is Sequoia-PGP. Hidden text in mail (T8) is detected as well as possible and can still pass; the source text is therefore on every mail.
