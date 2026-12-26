# Prototype 12: sharing between devices, and the workplace profile

**Verdict: go for sharing, with smaller limits than planned. Go for the workplace profile, whose protection has to come from the app and not from the filter.** S1 to S4, W2 and W3 passed. S5 passed for time and failed for volume. W1 failed, read strictly.

| # | Question | Passes when | Result | What follows |
|---|---|---|---|---|
| **S1** | Second key of secret storage with a kind of our own, umlauts | Written, read by another client and after a restart | **Passed** | Sharing can be built on account data |
| **S2** | Our key reaches a full device and never another | As prototype 3 | **Passed** | Only full devices are asked for it |
| **S3** | Two writers at once | 1,000 rounds, both equal, no endless exchange | **Passed**, at most 4 writes in a round | No read before each write is needed |
| **S4** | Element stays calm, also after a new recovery key and a reset | No warning, no odd entry, by script | **Passed**: the same with and without sharing | A new recovery key needs an act of ours |
| **S5** | Time and volume | 256 KiB block at most 16 ms, else in an isolate; a day below 5 MB | **Time passed**: 5.1 ms at worst. **Volume failed**: 5.63 MB in the form of the plan | The fallback counts: smaller limits. A leaner form is proposed below |
| **W1** | Filter with chosen chats: first request, later ones, an added chat | Nothing of others but what section 2 of the study names | **Failed.** No message, member list or receipt of another chat comes, but more than was named. The added chat is complete, in one order only | The fallback counts: barriers two and three hold, and they have to cut the list below |
| **W2** | Names of 1,000 chats | Below 15 s | **Passed**: 7.30 s at worst after a restart of the server, 3.30 s warm | One request is enough |
| **W3** | Does the sweep leave the SDK whole? | 1,000 messages, sweep, open, read, send, receive, 0 faults | **Passed**, for the sweep together with a cut of what the server sends again | Delete rows, shorten keys, cut answers by age |

The criteria stand in the build plan of stage 1b since 24 December 2026 and are unchanged. What open words in S1 to S5 mean was written down before the first run. For W1, the study names two things that still come: invitations, and IDs of chats, for example with counts. For W3, a fault is what the SDK logs as a warning or worse and does not also log when the same device only closes and opens.

**Corrected after a review, before this was merged.** The first version of the sweep kept a key whole if a message on each side of the limit used it, and such a key still opened the deleted messages. The list of W1 lacked whole message keys, topics, pictures and spaces. S3 had the same winner in every collision, and S4 compared only the hint on top until the reset. All of it was repaired and run again; the numbers here are the new ones.

## Setup

Synapse 1.167.1 and Element Web 1.12.36, both pinned by digest. W2 used our reference server with PostgreSQL 17.11, everything else SQLite. `matrix` 20.0.0 with our corrections, `vodozemac` 0.10.0, Dart 3.14.2, Flutter 3.50.2. MacBook with M1 Max, macOS 27.0, 25 December 2026. Invented accounts on throwaway servers, no TLS, no distance. The times of S5 and W2 were measured alone on the computer; other work ran beside the rest.

Types are named `org.example.app…`, because the real prefix waits for the domain. All cryptography is that of the SDK and of vodozemac. Nothing here needed more.

## S1: a second key

- The recovery key stays the default one. The sharing key is stored for it as a secret. "Grüße aus Köln – „später“ 🦊" comes back whole in a second client of ours, in an unchanged SDK client, and after a restart without the recovery key.
- What the server holds shows neither text nor chat.
- `IdentityGuard` lets the description of a key through without the user's yes. No code of the app was changed.

**Two faults of the SDK**, each with a test that fails once the SDK is repaired:

| Fault | Way around |
|---|---|
| `decryptAes` gives one character for each byte, so umlauts break | Base64 inside, as planned, or `utf8.decode(latin1.encode(…))` when reading. The reader takes both, and text from a repaired SDK |
| `OpenSSSS.store` waits in a loop without an end if the entry changes just after it came back | Encrypt with `encryptAes`, write with `setAccountData` and wait for nothing. `SSSS.store`, which gives up after 60 s, only for the key itself |

**The check value covers the ciphertext, not the IV.** A server can change the IV of an entry, and the SDK returns garbage without an error. In both forms our reader refused it for each of the 128 bits. Without the Base64 inside, only the strict reading of UTF-8 and JSON stands between such an entry and the merge, so it must stay strict. An entry passed off as another kind is refused by the SDK.

## S2: who gets the key

A manipulated device was compared and then asked for the key.

| State of the device | Answer | Key in its database and files, five spellings |
|---|---|---|
| Compared, question open | none | not found |
| "Somebody else's" | none | not found |
| "Mine" (control) | the key | found |
| Taken back | none | not searched, it has the key |

An own device got the key about 0.1 s after asking. With the barrier in `sendToDeviceEncrypted` taken out, the test fails.

**A key that the server knows.** The server can write a description under our name, so a key that fits a description proves nothing. A confirmed device that is not a full one could answer with such a key, and the server could then read everything. So only full devices are asked, and a key that nobody asked for is ignored. The SDK takes an empty list for "all devices": without a full device nothing may be asked at all.

### An old key that the server brings back

Nothing in the entry of the sharing key says that it is the current one. A test shows what follows:

1. A device is lost. The user makes a new sharing key and keeps the recovery key.
2. The server puts the old entry back. It is valid for the same recovery key.
3. The next new device reads the old key and writes with it. Whoever has the lost device reads that with the server's help. A device that had the new key only in the SDK's store loses it at the same moment.

**A new sharing key therefore protects only together with a new recovery key.** Then the old entry opens for nobody who has just the new one; the same test shows that too.

## S3: two writers

Two of our clients change different drafts, the same one, one that the other deletes, or three each. In every second round both read before either writes. Their clocks are a minute apart, and every eight rounds the other one is ahead. The wait after a lost write was shortened from 1 to 5 s to 20 to 100 ms.

| Form | Rounds | Writes in a round | Won |
|---|---|---|---|
| Reads before each write (plan) | 1,000 | 2 in 250, 3 in 745, 4 in 5 | first device 126, second 124; deletion 126, text 124 |
| Trusts the last sync | 1,000 | 2 in 257, 3 in 743 | the same |

The later clock always won. All 376 texts that lost were still on a device. After every round both devices and the server were equal; afterwards 10 s passed without a write. Before the review each form had passed 1,000 rounds in which the first device or the deletion always won, and 40 with the real wait.

## S4: Element

The same account once with and once without sharing. Compared are titles, dialogs, the list of chats and the hint on top at every step. From the new recovery key on, the test also puts away one hint after the other and compares them all, and the page of the settings about encryption. The steps are signing in, loading again, a new recovery key made in Element, our key stored again, and a reset made in Element. Our type names appear nowhere. Element leaves our entries as they are, and our client can open them throughout.

What Element said, word for word the same in both accounts:

| Step | Hints | Settings, encryption |
|---|---|---|
| Signed in | "Turn on key storage" (on top) | not opened |
| Loaded again | "Notifications" (on top) | not opened |
| New recovery key | "Notifications"; a dialog about sections, a novelty of Element | Key storage on, "Change recovery key" |
| Our key stored again | none | the same |
| Reset | "Back up your chats", "You have unverified devices" | "Create recovery key" |

So Element does warn after a reset, but of the reset and not of us.

Six runs in a row passed in this form. As a control, once only the account with sharing got one more device that nobody had confirmed: Element said "You have unverified devices", and the test failed.

- **After a new recovery key** our entry is still for the old one, so a new device with only the new key reads nothing. A device that has the sharing key stored it for the new one, and then the new device could read it.
- **The old recovery key still leads to the sharing key** if that stays the same, as in this test. Whoever knows the old recovery key and has a copy of the old entry goes on reading. That matters if the recovery key was changed because somebody saw it.
- **After a reset** ours says that the identity changed. A new sharing key after a reset was not tried.

The test failed seven times while it was written. Four times the script did not get on. Three times it compared what differs by itself: a third device that only one account had, the order of the hints, which is chance, and the ID of the session. No failure came from our entries.

## S5: time and volume

Compiled as for a release, 50 times, in ms:

| State | Writing, median / worst | Reading, median / worst | Sent |
|---|---|---|---|
| 16 KiB | 0.31 / 0.41 | 0.23 / 0.29 | 30 KB |
| 64 KiB | 1.13 / 1.25 | 0.83 / 0.89 | 117 KB |
| 256 KiB | 4.81 / 5.06 | 3.57 / 3.81 | 467 KB |

Making the request adds 3.4 ms at worst, merging 0.06 ms. No isolate is needed on this Mac. A slow phone was not measured.

**Volume** of a real TCP connection in both directions, in MB, writing device / other device. *Ordinary day:* 10 drafts of 300 characters lie there; 40 more are begun, continued once and sent, 120 writes. *Heaviest day:* 240 writes, the limit of piece 30.

| Form | Ordinary day | Heaviest day | Ordinary day, 240 drafts sent before |
|---|---|---|---|
| **Plan: reads first, Base64 inside** | **5.63 / 1.90** | 17.54 / 5.89 | 18.18 / 6.11 |
| Without the read | 3.77 / 1.90 | 11.72 / 5.89 | 12.15 / 6.11 |
| Without the Base64 inside | 4.31 / 1.46 | 13.34 / 4.48 | 13.72 / 4.62 |
| Without both | 2.89 / 1.46 | 8.92 / 4.48 | 9.17 / 4.62 |

The days ran one after the other on the same account, so the later ones also carry the sent drafts of the earlier ones. The whole state travels with each change, and a sent draft stays listed for 90 days with about 85 bytes.

**Smaller limits.** Without the read and the Base64, an ordinary day with a state of 12 KiB took **4.19 / 2.12 MB**. In the form of the plan the limit would be 4 KiB, less than ten such drafts; that is calculated, not run.

**How soon 12 KiB are full:** they hold the ten drafts and 99 sent ones. One entry for each chat is enough, however often somebody writes there. So whoever sends drafts in about 100 different chats within 90 days fills it, and then new drafts stay on their device until old deletions run out, which can take weeks.

## W1: what the server still tells

The account has a chosen chat in a space, a group and a direct chat that were not chosen, an invitation, a request to join, and a chat it has left. Everything in them carries a marker, and the test searches the raw answers for it. Without a filter it finds all of them but the chat left before.

| Place in the answer | First | Later | None chosen, first |
|---|---|---|---|
| `rooms.invite`: ID, name, **topic, picture**; who invites, with **name and picture** | yes | yes | no, but in the later ones |
| `rooms.knock`: ID, name, topic, picture, people | **yes** | not tested | no |
| State of the chosen chat: **ID of its space**, in `m.space.parent` and in the rule who may join | **yes** | only if it changes | no |
| `account_data`: `m.direct` (people and chats), push rules (chats) | yes | nothing had changed | yes |
| `to_device`: sender and content, so **message keys of other chats** | **yes** | **yes** | **yes** |
| `device_lists.changed` and `left`: people of other chats | does not exist | **yes** | in the later ones |
| Messages, member lists, receipts, typing, tags, presence, other account data | no | no | no |

Bold is what the study does not name. A chosen chat that is left elsewhere is reported in `rooms.leave`.

**Members loaded late betray more.** With `lazy_load_members`, which our filter uses today, the first answer also holds every chat without a name: its ID and the other person with name and picture. The app would show the direct chat that was not chosen. Without that option it stays away. But then an unnamed chosen chat has no name in our app until it is made from the member list.

**An invitation never ends.** That one was accepted or declined elsewhere is not said, because the filter hides the chat. In our app all three stay as invitations.

**What gets into our database with this barrier alone:**

| Table | What |
|---|---|
| **`box_inbound_group_session`** | **Whole message keys of chats that were not chosen.** A real client wrote in such a chat, and the SDK stored its key, although it does not know the chat |
| `box_inbound_group_sessions_upload_queue` | The ID of that chat |
| `box_seen_device_ids`, `box_device_keys_list` | People who write there |
| `box_account_data` | People and chats of `m.direct`, chats of push rules |
| `box_rooms`, `box_preload_room_states`, `box_non_preload_room_states`, `box_room_members` | Invitations with everything above; the space of a chosen chat |
| `asked_chats` (ours) | Request to join |

**The added chat.** Fetched by a sync without `since` whose filter names only this chat: name, members and newest messages are there in our app. Order decides:

1. Set the new filter and wait until a sync with it is running.
2. Then fetch the chat, and use neither `next_batch` nor `to_device` of that answer.

The other way round loses messages: one written after the fetch, while a sync with the old filter still waited, never came. Two more facts: Synapse gives the same answer to the same question for two minutes, so an equal request can return an old state; a slightly different `timeout` avoids it. And keys in the fetched answer come again in the ordinary sync.

**Size.** The filter inside the address works for 250 chats (14,168 characters) and fails for 300 (16,918): the server closes the connection. Defined on the server first, one with 1,001 chats works.

## W2: names of 1,000 chats

880 chats with a name, 120 direct ones without. Four runs, each after a restart of Synapse (its database kept running), then one warm. Load of the computer 3.7 to 6.

| Request | Size | After a restart | Warm |
|---|---|---|---|
| **Names only** (`timeline.limit` 0, two state types, `m.direct`) | 664 KB | **5.73 to 7.30 s** | **3.30 s** |
| The same with members as a third type | 967 KB | 5.46 to 5.83 s | 3.30 s |
| Our present slim filter | 3,775 KB | 11.17 to 11.40 s | 6.01 s |
| Simplified sliding sync, all 1,000 | 254 KB | 1.74 to 1.81 s | 0.69 s |
| Simplified sliding sync, first 20 | 5 KB | 0.05 to 0.06 s | 0.02 s |

All names could be made from every answer. Decoding took 4 to 6 ms in Python and was not measured in the app. Most of the time passes on the server, so a slower one can miss the 15 s, and the page needs a sign that it is waiting.

## W3: the sweep

One chat with 1,000 messages, half written here and half by an unchanged SDK client. 800 of them are old, with a change, a reaction, a deletion and answers across the limit. A second chat in which nobody has written since, with a message that was never sent. All encrypted. The sweep works on the tables of the SDK while no client has them open.

- **834 of 1,038 rows** went, in about 50 ms with opening the database. All others are unchanged. Of 13 message keys 11 were shortened, two of them used on both sides of the limit. The other 2 had opened nothing that was deleted.
- Afterwards: all new messages readable and still marked as confirmed; received with a key used before; sent, also what had waited; the same after another start. The SDK logged nothing that it did not log before.

**The sweep alone is not enough.** The SDK stores a new `prev_batch` with every sync. After the next message and a restart more than 700 old messages came back from the server. After a gap in the sync the SDK even fetches an old message for the chat list by itself. With answers of `/messages` cut by age nothing came back.

**A key opens more than the message it came with.** Its sender uses it for up to 7 days or 100 messages.

- If it stays whole, it opens the deleted messages for whoever gets them from the server.
- If it goes with its last message, the next one stays locked for good, as a workplace device has no backup and asks nobody. A test shows it.
- So it is moved forward with `exportAt` and `import` of vodozemac: to the first message that stays, or else past the last one that is gone. No cryptography of our own.

The test takes every key left after the sweep, in both forms in which it is stored, and tries it on the server's text of every deleted message. **None opens one.** The same keys open more than 800 of them before the sweep. What stays can still be opened. A key also counts as used by an old message that was never opened, because it came before its key.

**What a key can still open:**

- One that has opened nothing stays whole, because nobody can tell where its messages begin. It goes once it is so old that its sender no longer uses it. Until then it opens messages that this device never had, for example from a gap in the sync.
- If an old message has a higher number than one that stays, it can still be opened. That needs wrong clocks or a scheduled message, which is encrypted long before it is sent.

**Where old things hide:**

| Place | What |
|---|---|
| `box_events` | Rows that are in no list any more: after a gap the SDK deletes only the list. So go by rows |
| `box_rooms.last_event` | The whole last message |
| `box_inbound_group_session` | The key twice: in `pickle` and as `session_key` in `content`; in `indexes` IDs of messages |
| `box_last_sent_olm_messages` | The last thing sent to each device, in plain text: most often a whole message key (read in the code; the test finds no old key there after the sweep) |
| `box_outbound_group_session` | The own key. If only its inbound twin goes, a debug build stops (read in the code) |
| `matrix_search` | Old text until the index has caught up **after** opening |
| Answers of other apps | They copy the answered text into the new message, where it lives on up to the limit of the answer |

**In the raw file:** with `secure_delete` off, deleted text is still in the pages; with it on, neither in the database nor in `-wal` nor `-shm`, after a checkpoint. It is on in our databases already, by the build of SQLCipher and not by a line of ours. Searched in a copy without encryption, which holds the text before the sweep.

## What runs where

| Where | What |
|---|---|
| Every pull request | `sharing_sdk_test.dart`; against Synapse `integration/sharing_test.dart` with 40 rounds for both forms and both days of the leanest one below 5 MB, `integration/chosen_chats_test.dart`; the sweep is built, and its tests with it (`kept_*_test.dart`) |
| Merge to main, and by hand | `element/sharing_test.dart` |
| By hand | `SHARING_ROUNDS=1000` for the numbers of S3 and S5; `SHARING_PAUSE=real`; `prototypes/sharing` for the times, alone. W2: its scripts are not in the repository; the account is that of [prototype 4](04-sync-speed.md) with every fifth direct chat unnamed |

All tests lie in `packages/app_matrix/test`, their helpers in `support/sharing.dart` and `support/chosen_chats.dart`. The helpers are sketches: without storage, retries or answers to 429.

## Decisions for the maintainer

1. **The lean form:** no read before a write once the first sync of the session is there, and no Base64 inside. It changes the plan. With it drafts get 12 KiB, without it 4 KiB. We advise the lean form.
2. **A full state:** 12 KiB are full after about 100 chats with sent drafts in 90 days. Deletions could be kept for less time, or in an entry of their own; neither was tried.
3. **A new recovery key:** make a new sharing key with it, or say in the app that the old recovery key still opens shared drafts. We advise a new one each time. It costs that everything is written again and that other devices ask for the key once more.
4. **The space of a chosen chat:** cut its ID, or accept it as named. We advise to cut `m.space.parent`, and the rooms in the rule who may join.

## What the next pieces must know

**17, barriers**
- Barrier two removes: invitations and requests to join; chats that were not chosen in every part of `rooms`; entries of `m.direct` and push rules; people in `device_lists` who are in no chosen chat; message keys for other chats. "0 invitations" cannot come from the filter.
- Barrier three refuses a key of another chat in `storeInboundGroupSession`. The SDK calls it without asking whether it knows the chat. The same for the upload queue and the seen devices.
- No `lazy_load_members` there. Chats without a name then need theirs from the members.
- The SDK defines its filter only once, so `sync()` has to choose it. Define it on the server and again after each change.
- Before anything is chosen the list is empty and stays in the filter as `[]`. Left out, it would mean all chats.

**20, chats and days**
- The order for an added chat as above, guarded like `reloadNewest`.
- The sweep as in `lib/src/kept_days.dart`, plus a cut by age in `getRoomEvents` and in the timelines of a sync. Take over the test that tries every key that is left.
- `kept_keys` needs the time a key arrived. Without a message that stays, it goes after the days kept or the rotation time of the chat, whichever is longer. `confirmed_senders` of a shortened key stays, or its messages lose their mark.
- A key that comes a second time from its beginning replaces the shortened one (read in `setInboundGroupSession`). Shorten it again before it is stored.
- The index has to be swept before the first screen, not by its own catching up.
- `origin_server_ts` comes from the sender's server, so a date in the future would keep a message for ever: note the arrival. A chat without a last message sinks in the list: keep its time alone. Decide what happens to texts that other apps copied into an answer.

**23, nothing more on disk**
- The tables above belong in the list, first of all `box_inbound_group_session`. The control needs a real client that writes in another chat.
- Set `secure_delete` ourselves and test it, together with the checkpoint.
- The raw search needs a copy without encryption as its control: in the encrypted file nothing is ever found.

**26, scheduled messages**
- `sealForLater` uses the current key of the chat. A workplace device that has shortened or dropped this key cannot open the message when it comes (read in the code, not tried). A key of its own for each scheduled message would avoid the first; the second needs an answer too.

**30, key and transport**
- "Change the key" after a loss makes a new sharing key **and** a new recovery key.
- Keep the sharing key and its ID in a store of our own, and never go back to an earlier one. The SDK forgets its copy as soon as the entry on the server changes, so an emptied entry would take the key from every device.
- The test about the old key stays. Add one for a new key after a reset, in which the old one opens nothing that is written afterwards.
- Never use `OpenSSSS.store`. Ask only full devices, never with an empty list, and check the answer with `checkKey`. Look for the key by checking every description with our name.
- `_unanswered` in `own_identity.dart` remembers only the SDK's four secrets. Add ours, or a request made before the yes is never answered.
- `<prefix>.shared_key` is not guarded today: `IdentityGuard` must cover it, with `IdentityPermit.sharing()`.
- "At most 30 writes an hour" is too many for 5 MB a day. With 12 KiB about 120 a day fit.

**35, screens**
- One more state with a text: the recovery key was changed elsewhere, and new devices cannot join until it is entered here.
- A full kind is ordinary with 12 KiB. "This draft stays on this device" needs a place.

**38, shortcuts**
- The same transport with few changes. Not run with this kind: all tests used drafts.

## Not tested

- Sharing: more than two writers, several kinds at once, a kill between the steps, two devices that create the key at once, switching off, 429 and 413, swapping entries between two accounts.
- Workplace: 10,000 rows, a sweep killed halfway, files and our own tables, a clock set back, dates in the future, chats with very many members. That keys last 7 days or 100 messages was read, not waited for.
- Element X, other apps, other servers, phones, Windows and Linux, slow lines. Element's developer tools show account data to whoever opens them.
- Whether "Turn on key storage", which Element shows for a moment after signing in, comes from how our identity is set up. It appears without sharing too.
