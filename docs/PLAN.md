# <picture><source media="(prefers-color-scheme: dark)" srcset="../brand/headers/plan-dark.svg"><img src="../brand/headers/plan-light.svg" alt="Implementation plan" width="830"></picture><rp>Implementation plan</rp>

As of 2026-12-24. Confirmed by the maintainer; progress is in `docs/STATUS.md`.

## 1. What Melrakki is

A Matrix client in which every message lands with a person or a thing, whether it came through WhatsApp, Signal, Telegram, Matrix or email.

- **People:** one entry per human, even if they write through several services.
- **Mail:** senders such as shops or utilities. Mails that belong together become one object, such as an order.
- **Topics:** collections across senders, such as travel.

**Matrix and email come first.** Melrakki is a full Matrix client and a full email client, each complete without the other and without a single bridge. A native Matrix chat is the normal case. Bridges are a layer around it that is connected and removed while the app runs, and that feels as native as the service allows.

Target platforms, first priority: **iOS (with iPadOS), macOS, Linux desktop**. Then Windows and Android. All five build in CI from the start so nothing blocks them; polish and releases follow the priority.

## 2. Architecture

A Dart workspace of small packages. Dependencies only point inward to `app_core`; a CI test enforces it.

| Package | Job |
|---|---|
| `app_core` | Domain model (conversation, person, message, object, capability), pure Dart interfaces |
| `app_vault` | Keys, lock, encrypted database |
| `app_matrix` | Adapter around the Matrix SDK, sync, verification, rooms, attachments |
| `app_bridges` | Finding bridges, connectors, profiles, capabilities, native sign-in |
| `app_mail` | IMAP, SMTP, MIME, rendering, OpenPGP |
| `app_player` | Plays video, sound and voice messages with the player of each system, records voice messages, everything in memory |
| `app_streams` | Rules, suggestions, objects built from mails |
| `app_ai` | Provider interface, local inference, transcription, model files. Created when stage 1b first needs it |
| `app_ui` | Design system, own components |
| `app` | Composition, navigation, platform code |

Libraries: `matrix` (Famedly) with `vodozemac`, `sqlite3` with SQLCipher, `flutter_secure_storage`, `riverpod`, `re2`, and `enough_mail` (MPL-2.0) behind our own interface, at least 3.0.0 because older versions have serious security bugs. If it fails the stage 3a check (QRESYNC, IDLE, OAuth, large mailboxes, malformed mails), a Rust IMAP and MIME library takes its place.

Pictures are read by Flutter and written by `image`; `mime` names the type of a file. `blurhash_dart` has had no release since 2023. It stays because it only turns a short text into a tiny picture and back, and that text is checked for its length and its number of parts first. If it breaks, a preview without a blurhash takes its place.

For video and sound: AVPlayer on Apple systems, GStreamer (LGPL-2.1, from the Linux distribution, not shipped by us), Media3 (Apache-2.0) on Android, `record` (BSD-3-Clause) for the microphone, and `libogg`, `libopus`, `libopusenc` and `opusfile` (all BSD-3-Clause) for voice messages. A build hook downloads the sources of these four, checks their SHA-256 and compiles them. No scanner watches them, so their releases are checked by hand before each of ours.

**UI library:** none off the shelf. forui, shadcn_ui and Material give Melrakki the look of other apps. We build about 25 components of our own on Flutter's primitives for focus, keyboard and screen readers.

### Matrix first, bridges around it

- `app_matrix` knows no bridge and no service. `app_bridges` adds to a Matrix room what it knows about it: service, person, capabilities. Without that, a room is simply a Matrix chat.
- `app_bridges` depends on `app_core` only. `app` hands it two narrow interfaces: one for chats (open a private chat, send, watch, delete, members, bridge markers), which `app_matrix` implements, and one for HTTPS.
- A bridge can be connected, lose its connection or disappear at any time. Its chats keep their history and say what is missing; Matrix chats and mail notice nothing.
- Interface, lanes, search and notices work with capabilities, so a further service needs no change there. A service is an open text value, never an enumeration or the key of stored data.
- No Matrix feature is left out or weakened because a bridge lacks it. It is missing only in that bridge's chats.
- A test starts the app without bridges and without mail and runs the checks of stages 1a and 1b.

### The name can change

The product name may have to change, for example after a trademark objection. So it is a setting, not part of the structure.

**The name lives in one file,** `brand.yaml`: full name, short name for the place under the icon, package name, description, website, repository address, and paths to logo and icons. A small generator writes it into the platform projects, the Linux packages, the store texts and the website. CI fails if generated files are out of date.

**Neutral everywhere else:**

- Folders and Dart packages are named by their job (`app_core`, `app_mail`), and the main program's internal name is `app`. The prefix also avoids a clash with the public `matrix` package.
- Classes, tokens, database tables, environment variables and CI jobs do not contain the name. Shared components start with `App`, such as `AppButton`.
- Translated texts use the placeholder `{appName}`.

**Permanent IDs never contain the name,** because changing them later would lose data, sign-ins or updates: app ID, app group, keychain group, data directories, database and file formats, our own Matrix event and account data types, the login redirect scheme, the push app ID and the keys for signing updates. They are fixed once in `ids.yaml` and are based on a neutral domain the maintainer controls for the long term. The redirect scheme has to be that domain backwards, because servers refuse any other; `tool/generate_brand.py` checks it. That domain is chosen in stage 0, before the first build stores real data.

**Some visible places do carry the name** and have a prepared way to change it:

| Place | On a rename |
|---|---|
| Linux package names | The new package replaces the old one; an empty transitional package keeps `apt upgrade` working. AUR has its own replacement field |
| Update and package addresses | They run on the neutral domain, so installed apps keep finding updates |
| GitHub repository | GitHub redirects the old address as long as no new repository takes the old name |
| Stores, website, icon, screenshots | New texts and pictures from `brand.yaml` and the screenshot step; the store entry and its ID stay |

**Tests:** a CI check rejects the product name outside `brand.yaml`, generated files, documentation and legal texts. A second job builds the app with an invented name and looks for the old one in the interface, package details and file names. Before the beta, an installed version is updated to a renamed one on macOS and Debian: chats, sign-in and settings must survive.

### Stored data

- Melrakki and the Matrix SDK use separate database files in the same vault, each with its own schema version.
- Every Melrakki record that is or may be shared between devices has a random stable ID, account ID, version, change time, device and deletion marker from the first schema. Left out are tables that can be made again from the messages or belong to one device for good: transcripts, the note of which thread a message is in, and the columns of the lanes. Tables for mail locations and queued mail changes are part of the first schema draft.
- Drafts are the first of these records. There is one for each chat: its text, the message it answers or changes, its thread, and the new message that waits behind an edit. They have one home, the table for shared records; nothing of them is sent until the sync below is built. A deleted record keeps its row without the content, so that the deletion can be told to other devices. It holds the ID of the chat and goes with the account. Recordings and chosen files are not shared and stay outside.
- All queries, searches, rules, notices and consents go through an account scope enforced in `app_vault`. Tests with two accounts check that nothing crosses. Version 1 shows one Matrix account and any number of mail accounts; the schema allows more.
- Migrations are numbered, forward only and transactional. The number is given when a branch is merged, so that two branches never use the same one. An encrypted copy is kept until the first successful start. A build that meets a newer schema refuses to open it and changes nothing.
- CI migrates an encrypted sample database from every released version. The search index may be rebuilt; drafts, rules, people and keys may not be lost.

### Languages

- English and German at launch. English is the source language, and the fallback when a translation is missing.
- All text lives in ARB files (`app/lib/l10n/`) and is compiled by Flutter's `gen-l10n`. A new language is one new file, no code.
- ICU messages handle plurals and gender; dates, numbers and currencies follow the locale. No sentences glued together from fragments.
- CI fails on missing keys, unused keys, differing placeholders and hard-coded interface text.
- Golden tests also run with a pseudo-language (40 % longer) and right-to-left, so later languages do not break layouts.
- The language follows the system and can be changed in the app. The website uses the same two languages.
- Mail and bridge parsing never depends on the interface language.

The repository itself, meaning code, comments, commits, issues and documentation, is in English.

## 3. Bridges that feel native

### One interface, several ways to talk

Screens never know how Melrakki talks to a bridge. They see one **connector** per confirmed bridge, and every connector offers the same things:

- **Capabilities** instead of a name: ways to sign in, `contacts`, `search`, `resolveIdentifier`, `createDm`, `createGroup`, `joinByLink`, `communities`, `history`. What is missing is not offered; what is unknown is ignored. There is no `if (whatsapp)` anywhere.
- **Status** as a stream: reachable or not, the accounts with their state, and how old this information is.
- **Sign-in** as a stream of steps, see below. A closed screen finds its way back to the current step.
- **Where secrets go:** straight to the bridge, into an encrypted chat, or into a readable one. The screen says it before the first entry.

| Way to talk | When | State |
|---|---|---|
| **Chat with the bridge's bot,** in the background, described by a profile | Always. It is enough by itself and needs no change on the server | First, stage 2 |
| **Provisioning API** (mautrix bridgev2) over HTTPS; v4, and v3 if the bridge answers `M_UNRECOGNIZED` | Where it is reachable and names the confirmed bot | Second, stage 2, optional |
| **A protocol of our own** | See "Bridges of our own" | Prepared, not built |

Changing from the chat to the API needs no new sign-in, because both use the same bot and the same account IDs. The new address is confirmed once. A running sign-in never changes its way. A room without a bridge is plain Matrix.

**What the bot chat cannot do well:**

- Bots answer in English sentences without machine-readable fields. An update of the bridge can change them.
- There is no contact list, and older messages do not load on demand.
- For a web sign-in the bot names only the page, not the values it needs, so the profile carries them. Passkeys do not work.
- Answers do not say which command they belong to, so there is one command at a time per bot.
- The sign-in belongs to the person, not to the device: a second app can disturb it, and a restart of the bridge ends it silently.
- Commands, answers and entered secrets pass through a Matrix room, see "Secrets in the bot chat".

### Profiles: a bridge as data

A profile is a JSON file, never code. It holds no flow chart, because the bot leads; it says what each reply means: a question, a QR code, a code, a web page, a list, a note, done, refused, failed or not supported. It also names the service, the usual names of the bot, the command prefix, the ways to sign in, the actions and how risky the use is for the account.

- All mautrix bridgev2 bridges share one base profile. A service adds 10 to 40 lines. The old Discord bridge has a profile of its own, bound to the program and not to the service.
- Profiles are checked against a schema. Patterns run on RE2, match a whole message and take effect only on messages of the confirmed bot. Inserted values are checked and contain no line breaks.
- A profile contains no scripts and cannot name another recipient. Web pages need HTTPS and must lie within the listed domains.
- An imported profile shows its commands, domains, requested values and recipient before activation. It could ask for the cookies of any site, so Melrakki says that only profiles from a trusted source belong here.

**Adding a bridge** takes the smallest of these steps that is enough:

1. **Nothing.** A bridgev2 bridge without a profile works through the base profile. Its logo, web sign-in and joining by link are missing.
2. **A profile,** with recorded replies as its test. No line of Dart. Names, logos and colours of services are data too; an unknown service gets a neutral picture.
3. **A connector,** where a bot cannot be described this way, for example because silence means success or the result arrives outside the chat. The profile language is not extended into a programming language for such cases.

`docs/BRIDGES.md` explains all three with an example.

### What version 1 can do

Six mautrix bridges are supported first: WhatsApp, Telegram, Signal, Instagram, Discord and LinkedIn. They serve as examples for others. Messenger follows with them, as planned. Through the bot chat:

| | Sign in | Start chat | Create group | Join by link | Risk for the account |
|---|---|---|---|---|---|
| WhatsApp | QR code, phone number with pairing code | Phone number | Yes | Yes, shows the name first | Normal |
| Telegram | Phone number, QR code | Number, user name, link | Yes | Yes, some groups only in the official app | Normal |
| Signal | QR code | Number, user name, link | Yes | No | Low |
| Instagram | Web page; name and password in newer versions | After a search | Yes, at least two others | No | Raised |
| LinkedIn | Name and password with second factor; web page as fallback | After a search | Yes, at least two others | No | High |
| Discord 0.7.7 | QR code; web page if a security check blocks it | No | No | No | High |
| Messenger | Not examined yet | | | | Raised |

The table comes from reading source code, not from looking at a server; the versions read are listed in 3a. The risk is a judgement based on the bridges' documentation. LinkedIn and Discord forbid this kind of use in their own rules and name restriction or termination of the account. The table is checked against the pinned versions at the start of stage 2. `docs/BRIDGES.md` then extends it with media, reactions, edits and threads.

- **Discord** runs on the old generation of the framework. Its API accepts only a secret that acts for every user of the bridge, so Melrakki never asks for it and uses the bot chat alone. New private chats appear when a message arrives. Servers stay off until the person chooses them; the choice follows directly after the sign-in, and Melrakki never bridges a whole server on its own. A successor on bridgev2 is in development; when it answers, its flows are used without a new version of Melrakki.
- **Instagram** left the program `mautrix-meta` after v26.07 and is a program of its own since then. Both are recognized by greeting and flows, because the old one calls itself "Meta".

Where joining is not possible, Melrakki recognizes the link, offers to open it in the service's own app, and shows the group once the bridge delivers it. It never shows a button that fails. WhatsApp shows the group name before joining; Telegram cannot, and Melrakki says so. If several accounts exist at one service, Melrakki says which one will act. If a service demands a web view, the link opens in the official app.

### History without a fixed limit

Standard Matrix servers cannot insert older messages into an existing room, so a bridge imports history only when it first creates a chat. Beeper avoids this with a server of its own. Melrakki loads older messages itself:

1. When a chat is first bridged, the bridge imports the most recent messages (about 2,000), so there is something to read at once.
2. Scrolling past the oldest message asks the bridge for the next batch. Melrakki sorts it into the timeline by time and stores it in the vault. This also works for chats that were bridged long ago.
3. "Load everything" does the same in the background, for example to make a chat fully searchable.

**How:** the shared bridge framework (mautrix-go, MPL-2.0) already has `FetchMessages` with a cursor, and the source of all bridgev2 bridges named above implements it backwards. Our small addition exposes it as `history` in the provisioning API, with the same sign-in as the rest. It is offered upstream first; until it is accepted, `server/` builds the pinned bridges with the patch.

**Through the bot chat alone this does not work,** and neither does it with Discord 0.7.7. Steps 2 and 3 need the provisioning API and the addition. Without them the timeline ends with what the bridge imported, and its end says so.

**What each service allows** sets the real limit, and the end of the timeline names it:

| Service | Older messages |
|---|---|
| Telegram, Instagram, Messenger, LinkedIn | Fetched from the service at any time |
| WhatsApp | What the phone sent when linking (about 1 to 3 years with full sync), then on request from the phone while it is online |
| Signal | Only the history transferred from the phone when linking; it must be accepted then, and the bridge must keep it. Media older than about 45 days is missing |

**Limits:** these messages are not Matrix events. They can be read, searched, copied and quoted as text; reactions, edits and real replies to them are not possible at first. Each device loads them itself. The bridge sees them anyway, so nothing new is exposed, but a Signal transfer kept for this stays readable on the user's server; setup says so and offers to delete it.

**Proof in stage 2**, starting with Telegram, then WhatsApp: no gaps, no duplicates at the seam, no jump while scrolling. If the addition cannot be maintained, the fallback is to import everything the service offers when a chat is first bridged.

### Choosing the bot

Nobody has to dig out a bot. "Connect a service" shows the services, those with a bot found on the user's server first. There is no standard list of a server's bridges, so Melrakki collects evidence and writes to nobody while doing so:

| Evidence | Worth |
|---|---|
| Bridge markers (`m.bridge`, `uk.half-shot.bridge`) in rooms the user is in, sent by the bot they name; sender and bot are on the user's own server | A hint. Anybody who may change a room can name himself as its bot. It is strong only together with a reserved name, and finds only bridges already in use |
| The usual names from the profiles exist on the user's **own** server | Finds bots nobody has written to yet. An ordinary account looks the same. A refused lookup means "unknown", not "missing" |
| The server says that the name is reserved for an application service (`M_EXCLUSIVE`) | Strong. Most servers with closed registration do not say it |
| A private chat with it exists already | A hint; name and topic can be copied |

- **One bot found:** a page with service, server, why Melrakki trusts it, and the sentence that whoever runs this server can read the chats that go through the bridge. Its button is the confirmation. If the bot has exactly the usual name from the profile on the user's own server, its full ID is behind the information symbol; otherwise it stands on the page.
- **Several for one service:** all are shown with their use, such as the people one writes to there or "never used", and with the full ID below. Melrakki never chooses silently. Several can be connected at once, each with its own accounts.
- **Use is counted only** for a bridge that is already confirmed, or in rooms whose other members fit the ghost pattern of a name the server reports as reserved. Otherwise an ordinary account could make itself look used. Without that proof the page says "not proven" instead of a number.
- **None:** "Melrakki sees no bridge for this service on your server", with a link to the guide. The last resort is typing the bot's ID. A bot on another server or an ordinary account needs a second confirmation after a warning.
- **Never a suggestion:** a match by display name, a bot on another server, or a bot that invites the user.
- **Changing it later:** under "Services" the user connects another bot, sets which one is used for new chats, or removes one. Existing chats stay with the bridge that made them.

**Trust.** Room state and a bot's greeting are claims, not proof. A bridge counts only after the user has confirmed it. The confirmed bridge is stored as a record with a random ID of its own, tied to the bot ID. If the bot later announces another service or its encryption identity changes, Melrakki stops and asks again.

**First contact** happens only after the choice. Melrakki uses an existing private chat with the bot only if it is encrypted, has exactly the two members and lets the bot delete messages. Otherwise it opens a new encrypted one, which works beside the old one because of the prefix. Then it reads the greeting, and asks for version, prefix, accounts and ways to sign in, all without starting a sign-in. Where a bot has no harmless question for that, as with Discord, the profile names the ways. It always sends the prefix, because a second chat with the same bot otherwise stays silent. If accounts are connected already, they are shown and nothing has to be signed in.

| What happens | What Melrakki says |
|---|---|
| The bot does not join | It does not exist or the bridge is not running; from outside this looks the same |
| It joins and stays silent for about 10 seconds | The bridge probably cannot read encrypted chats. See "Secrets in the bot chat" |
| It declines | The server does not allow this user to use the bridge |
| It says that this device is not trusted | Leads to the verification of the device |

Reading the markers for all rooms at start needs an entry in the SDK's list of important state. Its effect on the first sync is measured, see 3a.

**The API, where it is reachable.** Melrakki calls `whoami`, and the bot ID in the answer must be the confirmed one. It sends a Matrix OpenID token (`openid:...`), which proves who the user is and gives no access to the Matrix account. The token is not bound to one bridge: until it expires, whoever receives it can use it at the user's other bridges. A bridge keeps accepting a token it has checked for up to an hour longer, so one can stay usable for about two hours, and bridges may write it to their log when a check fails. A bridge outside the user's own server therefore gets one only after a warning that says this; without consent the bot chat is used. The access token is used only if a bridge on the user's own server rejects the OpenID token, and after a warning; third-party bridges never get it. HTTPS only, no redirects to another host, nothing logged.

### Connecting a service: it just works

Nobody ever writes to a bot or copies a cookie, token or command. Connecting takes three steps: choose the service, sign in on a native screen, done. Behind it Melrakki sends the commands and turns every answer into one of these steps:

| Step | What the person sees |
|---|---|
| Ask | Phone number, code, name, password or a choice, with the right keyboard. The system may suggest phone numbers and one-time codes; passwords of a service are neither filled in nor offered for saving, because they would be filed under Melrakki. A refused entry keeps the question open and says why |
| Ask something unknown | Clearly marked as a question of the server, with the bot's own label as plain text, hidden like a password. The page says that Melrakki never asks for its own keys there. An entry with the format of the Matrix recovery key or the vault's recovery key is not sent; the existing library functions check the format |
| Show | QR code or pairing code, drawn by Melrakki from its content. A renewed code replaces the old one in place |
| Web page | The service's own page in a window of Melrakki |
| Passkey | The system's dialog; only through the API |
| Wait | "Approve this in the app on your phone", or that the service is working |
| Done, failed | The connected account, or one sentence that says what to do next |
| Not supported | Another way to sign in, or the bot's chat |

- **The best way comes first.** Melrakki asks the bridge which ways it offers and puts the easiest for this device on top: on a phone a way without a QR code where there is one. The others stay one tap away; ways for experts are hidden behind "More".
- **Done is proven, not read.** Melrakki reads the bridge's list of accounts before and after. A new sign-in counts only if a new account ID is there and connected; signing in again counts only if the same ID changed to connected. An account that was there before proves nothing.
- **Feedback at every moment:** loading, waiting for the service, connecting, importing chats, done. Every step has a time limit, because a bot can fall silent.
- **Cancel** ends the sign-in on the bridge too. Where a bridge cannot cancel, as with Discord's QR code, Melrakki hides the code and says that it runs out by itself. If a sign-in from another app is open, Melrakki asks before ending it.
- **A lost sign-in,** for example after a restart of the bridge, is named as such and starts again with one tap.
- **An expired session** offers "Sign in again" in the affected chats and keeps the history. Bridgev2 bots report this in a machine-readable field; Melrakki trusts it only from the confirmed bot. The page names the account that is meant and says that another one would replace it, because the bridge then signs the old one out at the service. If another ID comes back, Melrakki says so clearly.
- **Every account** has a visible "Disconnect".
- **Honest notice before connecting:** the bridge can use this account like a signed-in device, and the service may object to unofficial clients. For services with a high risk it says that they forbid it and may close the account.

**QR code with the service's app on the same phone.** A phone cannot scan its own screen, and Signal's app on purpose does not link from an address or a picture in the photo library, so that nobody can be tricked into linking a stranger's device. Melrakki does not work around this. The code has to be on another screen for a moment:

1. **Melrakki on another device of the user** shows the code there, large. The phone says "Look at your other device" and offers to open the service's app. Melrakki passes the code on end-to-end encrypted, to verified full devices only. With the bot chat the bot has already sent it to every cross-signed device, see "Secrets in the bot chat".
2. **Any second phone, tablet or computer** photographs the code, and the service's app scans that picture. Melrakki explains this in three pictures, asks for a fresh code only once the other device is ready, and shows the seconds left. Signal's bridge renews the code every 45 seconds; a late scan uses the next one.
3. **Later, at a computer.** Linking is needed once and then serves all devices, so Melrakki offers a reminder.

This applies to every QR step on a phone, whatever the service.

**Web sign-in.** The page opens in a window inside Melrakki, which waits until all required values exist and the address means "signed in", passes them to the bridge and closes. Page and requested values come from the API, or from the profile when the chat is used. The API names no list of allowed domains, and what it names is chosen by the bridge. Where a profile exists, its domains are therefore the limit for the API too, and anything outside is refused. For a service without a profile Melrakki shows page, domains and requested values before the window opens, as for an imported profile. Two-factor codes, security checks and cookie notices happen on the service's page, as the person knows them.

- The window always shows the real domain, accepts HTTPS only and stays within the listed domains.
- Its profile is temporary, separate for each sign-in and erased afterwards.
- Melrakki never reads a password typed there. The collected values never go into logs.
- Scripts come only from the API of a confirmed bridge and run only in this window and on the domains allowed above. The chat and profiles deliver none.
- **Browser engine:** the system's engine on iOS, macOS, Android and Windows. Linux needs a prototype at the start of stage 2, because the available packages are young. The same prototype checks on every platform whether protected cookies and request headers can be read, which LinkedIn's web sign-in and Discord's need. Fallback: finish the sign-in on another device with Melrakki; the bridge keeps the account for all of them.

### Secrets in the bot chat

Through the API, codes, cookies and passwords go straight to the bridge, stay in memory only and are then discarded. Through the chat they are messages, and Melrakki treats them accordingly:

- **Encrypted room.** Melrakki creates the chat with the bot encrypted. If the bridge cannot read that, it asks before using a readable room, also one that exists already, and warns again before a password, token or cookie that the server stores it in readable form. The answer is never remembered.
- **Exactly two members.** Before every command and every secret Melrakki checks that only the user and the confirmed bot are in the room and nobody else is invited. Otherwise it stops. The one exception is `create-group`: bridgev2 makes a group out of the room the command is sent in and takes the ghosts there as members. Melrakki sends it only in a room it has just created, whose members are exactly the user, the confirmed bot and the chosen ghosts of that bridge, and never sends a secret there.
- **Now or never.** An entry for a bot never enters the outbox, the offline queue or the undo window. It is sent at once, for the question that is still open, or discarded. Sent late, it would answer another question, or the bridge would take it for an unknown command and write its first word, often the whole password, to its log.
- **Deleted at once.** Bots delete passwords, tokens and cookies, but not phone numbers, one-time codes and pairing codes, and only if the room gives them the right. Melrakki gives the bot that right when it creates the room and deletes every entry itself as well. The bot can repeat a refused entry in its answer, so Melrakki also deletes every message of the bot in a sign-in that contains an entered value, a QR code or a pairing code, and removes entered values from the bot's text before showing it anywhere. The IDs of messages still to be deleted are kept in the vault and tried again after a crash or a lost connection.
- **Who can read along:** every cross-signed device of the user, also other Matrix clients and a workplace device. The bot sends its codes to all of them, and Melrakki cannot prevent that. It withholds the keys of its own messages in this room, and so all entered secrets, from devices that are not on the list of full devices, if the SDK allows it (same prototype as in "State across devices"). If there is a workplace device or withholding is not possible, Melrakki says so before the first code and offers the provisioning API where it is reachable.
- **What remains:** the server keeps a deleted message for a while, with Synapse seven days by default, encrypted if the room is. Until the deletion, the user's other devices and the vault hold it too. The bridge keeps the session with the service. Its detailed log can contain QR and pairing codes, and the first word of an entry it did not expect. The page says that the entry is deleted after the sign-in; what remains stands behind the information symbol.
- **Never elsewhere:** the chat with the bot is left out of search, notices, previews and logs.
- **A trap:** a password whose first word is a command of the bot, such as "help", runs that command, whether in capitals or not, and the bot then does not delete it. Melrakki refuses to send it, explains why and offers another way. The list of words is the one in the profile, with all aliases, together with what the installed bot names in `help`, which leaves aliases out. A test builds the base list from the pinned source of the framework, so that a new version cannot add a word unnoticed.

### When a reply is not understood

- An unknown reply, a missing one or one in an unexpected order is never a success. Melrakki does not guess and does not repeat the command by itself.
- The screen shows a clear notice, the bot's own text as plain text and as what the server said, never as the words of the service, and three ways on: try again, another way to sign in, or "Open the chat with the bot", where everything can be done by hand.
- After a sign-in done by hand Melrakki reads the list of accounts and goes on from there.
- A profile that does not fit the installed version says so under "Technical", with program and version, so that a report is easy. Nothing is sent automatically.

### The bot disappears

The Matrix SDK does not evaluate the necessary markers, so our own `ConversationResolver` does:

- A bot is hidden, ghosts are merged and a room appears as a private chat only if `m.bridge` was sent by a confirmed bot or by a ghost of the same bridge, and every other member is the user, that bot or a known ghost. Discord sends the marker as the ghost in private chats, and there the bot may not be in the room at all.
- Ghosts are known by the Matrix IDs the bridge returns, or by the ghost ID pattern on the bridge's own homeserver, which comes from the profile and is confirmed together with the bot. A member from another homeserver is never a ghost. If the pattern is unknown, everybody is shown.
- `io.element.functional_members` alone never hides anyone.
- A private chat needs `com.beeper.room_type.v2` = `dm`. The older `com.beeper.room_type` is also `dm` for groups and counts only when exactly one ghost remains.
- The user's own ghost comes from the bridge's reply for the user's own identifier or is confirmed once, never guessed from the name.
- Hide management rooms and the bot's join messages.
- The bot stays visible in the chat info under "Technical", and "Open the chat with the bot" is there and under "Services". An invisible participant would be a security problem.

Tests: a stranger forges `m.bridge`, `functional_members` and the room type, also with the ID of the real bot in it; nobody may be hidden.

### Bridges of our own (prepared, not built)

Later the project may offer bridges of its own, perhaps forks of mautrix, that talk to Melrakki through a protocol instead of a chat, so that people can build their own decentralised server environments. This comes after 1.0. Only these decisions hold today, because changing them later would be expensive:

- A bridge is a record with its own random ID. It is not a service, an address or a room, and there can be several per service.
- Steps, capabilities and errors are our own types, with "not supported" for anything unknown. Nothing of mautrix or of a chat appears above the connector.
- Trust sits above the connector. A new way to talk to a confirmed bridge is a new recipient and is confirmed again.
- Accounts are stored under the bridge's own account ID, chats under the bridge record, so the way to talk can change without a new sign-in.
- Such a bridge stays a separate program. Foreign AGPL code never enters the app, because our App Store exception covers only our own code. mautrix-go is MPL-2.0, the bridges are AGPL-3.0: whoever runs a changed one for others has to offer them its source.

Transport, versions, tokens bound to one bridge, discovery and resuming are left open on purpose.

### Tests for bridges

- **Dialogues** per bridge and version are test data: recorded from the real programs up to the contact with the service, invented from there on, and marked as one or the other. A new bridge version is recorded again and compared before it is pinned.
- **A simulated bot,** built on the unchanged framework with an invented service, plays complete sign-ins in CI: every step, wrong entries, renewed and expired codes, cancel, several accounts, start chat, group, search, expired session.
- **Hostile and broken bots:** look-alikes, forged markers, a third member before a secret, silence, a late or doubled answer, a restart in the middle, a second app, a changed sentence that sounds like success, contact names with links and markup, endless lists, a web address outside the profile.
- **Bots that lie or slip:** an ordinary account that names itself in a bridge marker; an old unencrypted chat with the bot; a bot that repeats secrets; a question for the recovery key; a restart between question and answer; an account that was there before; signing in again with another account; one member too many in the room for a new group; a page outside the profile that comes through the API; a manipulated workplace client that tries to read the chat.
- **Web sign-in:** a simulated page covers success, second factor, security check, cancel, expiry, a foreign domain and a missing value.
- After each run a search finds none of the entered secrets in files, in the app's or the bridge's log, or in messages of either side that are still in the room.
- **Only the maintainer can confirm,** once per service with a real account: the sign-in with its real sentences and times, scanning a photographed code, second factors and security checks, private chats that look native, starting a chat and a group, joining by link, and signing out.

## 3a. Server contract

`server/` holds a tested Compose setup with placeholder secrets and pinned versions. Integration tests run against exactly this setup. Other homeservers work as far as they report the features.

**Nothing has to change for the bot chat:** a running bridge that lets the user in is enough. The settings below make it safer and more complete; the provisioning API is optional.

**The reference server gains** LinkedIn (v26.11 of 2026-11-16) and Discord (0.7.7 of 2026-08-16) at the start of stage 2, both pinned by digest and older than 14 days. It then has seven bridges: WhatsApp, Telegram, Signal, Instagram, LinkedIn, Discord and Messenger. The v26.12 versions follow once they are 14 days old and their dialogues are recorded. Without accounts the bridges answer only up to the contact with their service; the simulated bot covers the rest.

**Versions whose source was read** for section 3: WhatsApp, Telegram and Signal v26.12, LinkedIn v26.11, Discord 0.7.7, the last release of the old generation, and Instagram v26.07, the last version inside `mautrix-meta`. That one is included because its bot introduces itself differently from its successor; a recorded dialogue covers it.

**Settings**
- Bridges based on mautrix bridgev2, except Discord, where no released version uses it. Messenger and Instagram are two separate programs. Double puppeting through an appservice registration.
- Optional, for contacts, older messages and secrets that never enter a room: the provisioning API reachable over HTTPS. The bridges must then reach the homeserver's OpenID userinfo endpoint. From their point of view its name must resolve to a public address with a valid certificate, otherwise they refuse every token (prototype 5).
- Bridge encryption: `allow`, `default`, `require`, `self_sign` and `msc4190` on; `verification_levels` (`receive`, `send`, `share`) set to `cross-signed-tofu`. Synapse 1.141 or later supports `msc4190` directly; older versions also need `io.element.msc4190: true` in each bridge registration and `msc3202_device_masquerading: true` under `experimental_features`. The existing server is checked for this before stage 2. Discord 0.7.7 has no `self_sign` (read in its source), see section 6.
- `backfill.enabled` on and `max_initial_messages` set to about 2,000 **before the first bridge login**. For WhatsApp also `request_full_sync`; for Signal the history transfer is accepted when linking. For Discord the limits have other names and are 0 by default. Older messages load through `history` where the API is reachable (see "History without a fixed limit").
- `max_event_delay_duration` set to 90 days for scheduled messages, with Synapse 1.164 or later. Melrakki reads what the server offers and shows nothing where it is missing. With Synapse's standard limits about ten messages can leave at once and later ones are lost, so Melrakki plans at most five for one minute.
- For push: one gateway, see 5e.

**Sign-in** uses OAuth/OIDC in the system browser where the server offers it, otherwise a password. What a server offers comes from its own answers, and Melrakki shows one clear choice:

- **OAuth 2.0** (Matrix 1.18, `auth_metadata`): only the browser, also if the server still lists a password for older clients. Only a server that says it has no such thing counts as one without it. An address without TLS, a limit, a block or no answer is an error and never a reason to ask for a password instead, nor to fall back to the older single sign-on.
- **The older single sign-on** (`m.login.sso`): the browser first, a password beside it if the server lists one. It uses the same way out and back.
- **Neither:** a sentence says that Melrakki cannot sign in there.

**The way to the browser and back** belongs to the app and knows nothing about Matrix, so that mail (section 4) uses the same one. iOS and macOS use the system's own sign-in window, Linux and Windows the default browser and a port of this computer that listens only on 127.0.0.1 and only for the attempt, Android the default browser and the redirect scheme. There is one attempt at a time, for ten minutes at most. The attempt is stored in the vault and removed before its answer is used, so it works once. An answer that arrives while Melrakki is locked waits for the unlock.

**With OAuth the server's account page does what a password does elsewhere:** Melrakki opens it, after showing its address, to remove another device, to allow a new identity and to change the password. The address comes only from the server's metadata and needs TLS. New tokens are stored before they are used, and one refresh serves everybody who waits for it. No network and a fault of the server leave the session as it is; a refusal leads into the soft logout of section 6, and so does a server that has given up OAuth, once the token has ended. Signing out revokes the session at the server, and fails if the server refuses that. Whether there is an account page follows from what the server says now, so a session that began with a password uses it too after the server has moved to OAuth.

Melrakki checks what a client can see (server capabilities, encryption of new bridged rooms, reachability of the provisioning API) and lists what is missing under "Technical". A missing API is shown as a possible improvement, not as a fault.

The Matrix SDK has no sliding sync, so we use classic sync with lazy-loaded members. Prototype 4 measured this: with 1,000 rooms the SDK's defaults take 16 s until the list is usable and block the interface for up to 0.18 s. Stage 1a therefore uses the planned fallback, with medians between 10.9 and 13.8 s against a limit of 15 s. Single runs on a busy Mac took up to 15.8 s, so there is little margin:

- A slim filter for the very first request only, and decoding the answer outside the interface isolate.
- Readiness comes from the sync events, not from the login call: the SDK gives its first request 10 seconds and hides a failure.
- Repeated in the real app with the encrypted database and on an iPhone before 1a is done.

## 4. A complete email client

- IMAP with IDLE, SMTP, multiple accounts, drafts, folders, archive, search, To/Cc/Bcc, forwarding, attachments.
- Straight from the device to the mail server. Credentials never leave the device, unless the user turns on the watcher for an account.
- Rendered from sanitized HTML without scripts; external images and trackers blocked. Every mail has an original view.
- When replying in a person's conversation the channel is always visible, so nobody sends a mail instead of a message by accident.

### Accounts and new mail

**Sign-in.** OAuth 2.0 with PKCE in the system browser, never in an embedded view; otherwise a password over TLS. iCloud Mail needs an app-specific password, and setup links to the instructions. Tokens and passwords live only in the vault. Client IDs are build configuration and count as public; no client secret is treated as confidential. A build without a client ID hides that sign-in. The maintainer's private Google project is set to "In production" (unverified, with Google's warning at sign-in), because in "Testing" Google ends every sign-in after seven days. An expired sign-in shows one clear notice and loses no queued mail.

**New mail.** On desktop, IDLE runs while Melrakki is unlocked. On iPhone and iPad, iOS ends the connection in the background, and a locked vault has no password, so by default new mail appears when Melrakki is open and unlocked. The settings say this per account. Android states its limits the same way.

**Watcher (opt-in per account).** A small open-source service on the user's own server that keeps an IMAP connection open and sends a fixed "New mail" through the push gateway, without sender or subject. It should get its own app password so it can be revoked alone. It stores no mails. Setup says plainly that this login can read the whole mailbox and now lives on that server. Turning the watcher off, removing the mail account or erasing Melrakki deletes the login and the push token from the watcher. If the watcher cannot be reached, Melrakki says that the login is still there and links to the page for revoking it.

### Sync

The server is the truth; the vault holds a mirror and a queue of local changes.

- One mail is stored once, with a table of its locations (account, folder, UIDVALIDITY, UID). Copies are recognized by the provider's message ID, otherwise by `Message-ID` plus a hash of key headers. `Message-ID` alone is never treated as unique.
- Changes come through QRESYNC, then CONDSTORE, then a plain comparison. A new UIDVALIDITY rebuilds the folder without losing drafts, rules or groups.
- First sync loads the last 90 days. Older mail loads on scrolling, attachments on demand, and server search covers the rest.
- Folder roles come from SPECIAL-USE, with a manual choice if missing.
- Read, archive, move and delete are queued offline and safe to repeat. Delete means move to trash. Acting on a whole conversation names the number of mails and can be undone.
- At most three connections per account; IDLE on the inbox, polling elsewhere.
- Sent copy: one setting per account, saved by the server or uploaded by Melrakki, preset for known providers.
- A mail whose sending result is unknown is marked and never resent silently.

Tests: Dovecot, a server without CONDSTORE, a UIDVALIDITY change, connection loss while sending.

### From mail to conversation

- Every address is its own identity and starts its own conversation. Conversations have their own ID, so joining and splitting identities never moves or loses mail.
- For addresses on one registrable domain (Public Suffix List) Melrakki suggests one organisation; the user confirms. Personal mail providers are never grouped by domain. Different domains are joined only by hand or by rule.
- Mailing lists are grouped by `List-Id`, with the author on each mail.
- A mail with several recipients stays in its sender's conversation as a mail topic lane. Other recipients are shown, "reply all" is a visible choice, and the whole thread can be opened as one view.
- Own replies stay in the same lane. A new mail from the user belongs to its recipient; with several, to the first one, with the others shown.
- `Reply-To` is used for replying, never for identity. The display name is only a label. If it contains another address or matches a known contact with a different address, the mail shows a warning.
- Assigning to a topic never moves mail on the server unless a rule says so.
- The classic folder view is always available.

### Who really sent it

One component, `SenderVerdict`, returns `verified`, `unverified` or `failed` and stores the result on first download.

1. The topmost `Authentication-Results` header counts only if its server name is trusted for that account. This is safe only if that server removes incoming headers that carry its own name. Large providers are preset once a test has shown this; otherwise the user confirms the name, and setup states this condition. All other such headers are ignored. `verified` needs a DMARC pass for the From domain or a DKIM pass whose signing domain matches it; an SPF pass alone or a pass for another domain is not enough.
2. Without a trusted header Melrakki checks DKIM itself with an established library and requires the signing domain to match the From domain. The key comes through a native DNS resolver. A failed lookup means `unverified`, not `failed`.

Only verified mail joins a merged person's conversation without a mark. Unverified mail appears there as a card marked "sender not confirmed". Failed mail stays outside. Automatic rules, order cards and one-time-code buttons need `verified` and the exact domain confirmed in the rule. Other mail can be added to a card by hand but never changes the card's data.

Tests: forged header, wrong server name, two headers, forwarded mail, lookalike domain.

### Rendering and untrusted content

- **Reading view**, the default: strictly sanitized HTML converted into Melrakki's own widgets. No browser engine, same on every platform.
- **Hidden text** is detected as well as possible, not with certainty; that would take a browser engine. What is not understood is flagged. The source text can be reached from every mail, not only from flagged ones, and the note is never described as proof that a mail without it is clean. Independent attackers test the rules again before release.
- **Original view** means original layout, not original rights. The platform's web engine shows the sanitized HTML with JavaScript off, a policy that blocks everything, no network, no cookies, temporary storage and no navigation. If an engine cannot enforce this, only the reading view and the source text are offered. Linux offers only the reading view and the source text in 1.0, because no mature engine package exists there; none was tested.
- **Remote images** are never loaded by a view. After a click Melrakki fetches them itself, without cookies or referrer, and checks type and size.
- **Encrypted mail** always uses the reading view and never loads remote content, not even after a click. MIME parts are rendered separately, so decrypted text never mixes with foreign HTML.
- **Links** open in the system browser, with a warning when text and target differ or characters imitate another domain. Only https, http, mailto, tel and matrix are opened.
- **Media** is checked for size, pixels, duration and nesting before decoding. SVG is not rendered. Files from strangers load only after a click.
- **Deep links** are untrusted input: they open a preview or draft behind the lock, and never send, join or confirm. Login redirects are bound to a pending request by state and PKCE.

The prototype uses synthetic newsletters and hostile mails from the repository plus a private local set that is never committed. It passes when no request leaves and the marker search finds nothing.

### OpenPGP

Melrakki writes no key-validity logic. The library must handle expiry, revocation, key flags, rejection of SHA-1 and MD5 signatures, and refusal of messages without integrity protection. It is Sequoia-PGP with OpenSSL, used under version 2 of the LGPL. rPGP with rpgpie accepted SHA-1 and MD5 signatures that claimed to be old enough, so it is not used. Before the first store upload the Sequoia project is asked in writing whether it agrees with our reading of its licence.

**Known gap:** GnuPG 2.5 asks for its own message format (packet 20) in keys it makes with default settings. Sequoia cannot read such mails. Melrakki says so plainly and never shows them as damaged; on desktop the installed GnuPG can open them later. Keys made by Melrakki do not ask for this format. Two libraries are not combined, because secret session keys would have to pass between them.

The binding is a small, fuzzed Rust crate with high-level calls only.

New keys are Ed25519/X25519 in v4 format; RSA keys can be imported. A signature is valid only if the key's address matches the From address.

**Key states:** verified (fingerprint confirmed) or discovered (WKD, Autocrypt).

**Sending rules, each tested:**
1. All keys verified: encrypt and sign automatically.
2. A key is only discovered: encrypt automatically for WKD, and for Autocrypt when both sides prefer it, shown as "encrypted, key not verified". For other Autocrypt keys the composer offers it with one click.
3. A recipient has no key: TLS only, and the composer says "not encrypted" before sending.
4. A reply to or forward of an encrypted mail never goes out unencrypted without confirmation that names the recipients without a key.
5. A changed verified key stops sending until confirmed.

Bcc recipients get separate copies. WKD is asked once per new recipient and can be turned off; public key servers are never asked automatically.

**Drafts** live in the vault and in Melrakki's encrypted sync. Uploading them to the mail server is off by default and always encrypted where the account has a key; otherwise Melrakki says the provider can read them. Decrypted text and its index exist only in the vault. If the subject cannot be protected, the composer says so.

- Import existing keys, create new ones, find keys through WKD and Autocrypt.
- Clear states: encrypted and signed, signed only, not encrypted, invalid signature.
- Protection against EFAIL: never load external content in encrypted mails, do not display messages without integrity protection.
- Private keys live in the vault. For hardware keys on desktop, optionally the installed GnuPG.

### Acceptance list for 1.0

- **Reading:** common character sets and encodings, broken MIME shown as source instead of an error, inline images, attached mails.
- **Writing:** plain text and simple HTML with a text alternative, quoting, signature and aliases per account, correct `In-Reply-To` and `References`, offline outbox.
- **Calendar:** an invitation appears as a card with title, local time, place and organizer; the file can be handed to the system calendar.
- **S/MIME:** signed mails are readable with the note "signature not checked"; encrypted ones say they cannot be opened. `winmail.dat` is named as such.
- **Spam:** the provider's junk folder comes first and gives no notices. Melrakki's own probability comes with the classifiers in stage 4 and is not part of the stage 3a acceptance; it only adds a mark and mutes the notice. "Spam" and "Not spam" move the mail on the server after a click. Nothing is deleted automatically.
- **Unsubscribe:** only for verified mail outside spam and only after a click. One-click requests (RFC 8058) are sent only if a valid DKIM signature covers both unsubscribe headers, without cookies or redirects. Otherwise Melrakki prepares a mail or shows the link's target and opens the browser.

Each item has a test against the test mail server.

## 5. Objects and rules

1. **Detect:** structured data in the mail (schema.org) comes first, then similar subjects from the same verified sender.
2. **Suggest:** from three similar mails on, with a preview. Nothing happens without consent.
3. **Apply:** mails with the same order number become one card with picture, item, price and status. Every original mail stays reachable.
4. **Adjust:** conditions in plain language, plus a regex field for advanced users.

A sender can have any number of groups, such as orders, invoices and ads. A mail may belong to several, and each group has its own presentation and its own notification setting.

### Interchangeable classifiers

All suggestions come through one `Classifier` interface. It returns group, tags, spam probability, extracted fields and a reason. Implementations:

1. **Patterns and structured data**, always on, on the device.
2. **Local model**, on the device or on the user's own server.
3. **LLM API** of choice, off by default.

Rules for every model:

- It suggests, the user confirms. It never sends, deletes or moves anything on its own.
- Mails are untrusted: the model has no tools and its answer must match a fixed schema. A mail with hidden instructions can at worst be filed wrongly.
- Confirmed suggestions become fixed rules. That saves cost and stays traceable.
- Cloud use needs consent per account. PGP-encrypted mails and bridged chats never leave. The user sees beforehand which fields are sent.

Pattern detection runs on the device. Regexes run on RE2 in linear time, so a crafted mail cannot freeze the app. Automatic rules need a verified sender (see "Who really sent it" in section 4); otherwise a scammer could alter a real order card.

### People and local models

**Person.** A person has a random ID and any number of identities: bridge, login and remote user ID; a Matrix ID; or a mail address. Ghost ID, room ID, phone number and name are attributes, not keys. If a bridge replaces a ghost or room, the identity is updated and the link stays.

Suggestions need the same phone number or address from a confirmed bridge or verified mail, or one entry of the system address book that holds both, see below. The same name never causes a suggestion; it only sorts the manual merge dialog and is marked as not proven. Manual merging is one action from any chat. Every merge shows the identifiers and can be undone. A new identity never becomes the reply channel on its own.

Tests: changed WhatsApp IDs, room replacement, two strangers with one name, undoing a merge.

**System address book.** Optional, off until the user turns it on, and nothing depends on it. A phone number and a mail address have nothing in common by themselves; an entry that holds both is the missing link.

- **Asking:** Melrakki explains the use first and lets the system ask only then, at a moment where it helps, such as the first merge. A refusal is not brought up again. If the system lets the user share only some entries, that is enough.
- **Merging:** "Merge WhatsApp and email of Lena Brandt?" The user confirms one or several at once, sees the identifiers, and can undo it. Nothing merges by itself. If a number or address stands in several entries, as with a family's landline or an office mailbox, there is no suggestion.
- **Names and pictures:** the entry's name replaces a bare number, and its picture is shown if the user wants. The name a person gave in a service stays visible in the chat info. A name from the address book never confirms who somebody is.
- **New chat:** the search finds entries and shows the services already known for them. Whether a number is reachable on another service is asked only for that one number after a tap, because the service learns it.
- **What is read:** names, numbers, mail addresses and pictures, no notes, birthdays or postal addresses. Numbers are compared in international form through an established library.
- **Where it stays:** in the vault on this device. It is never changed, never uploaded, never handed to a bridge, a model or the agent, and never synced; only merges the user confirmed sync. Turning it off deletes the copy; confirmed merges stay. The workplace profile does not offer it.
- **Mail:** an entry never replaces the check of the sender. Unverified mail stays marked, also if its address is in the address book.

| System | Source |
|---|---|
| iPhone, iPad, Mac | The system's contacts |
| Android | The system's contacts |
| Linux | No common interface. GNOME's contacts where present, otherwise an imported vCard file |
| Windows | Checked at the start of stage 7, otherwise an imported vCard file |

The way for each system, above all inside the Mac and Flatpak sandboxes, is tried out at the start of stage 2. Import of a vCard file works everywhere as the fallback.

Tests: access refused, limited and withdrawn; one number in two entries; numbers with and without country code; a forged mail from a known address; no contact data in requests, logs or synced data.

**Local models.** No core feature depends on one. Models are optional downloads; size and licence are shown first, and only files whose hash is pinned in the signed app are loaded. A system service is used only if it can be forced to stay on the device. A user's own model server needs HTTPS and the same consent per account as a cloud provider. Inference stops and releases its memory when the app locks.

**Transcription** starts on request, covers German and English, and stores its text in the vault. Default: a multilingual Whisper model through whisper.cpp. Its size is chosen in stage 1b by measuring the oldest supported iPhone, a Mac and a Linux computer; a larger model is optional. Too weak a device does not show the control. The engine for classification is chosen the same way at the start of stage 4.

## 5a. Chat features from the start

- **Media:** photo albums, videos, files, full-screen view, selectable compression; metadata such as location is removed before sending. Everything that is chosen, pasted or dropped is shown before it goes out, with caption, order and size. Pictures are always drawn again. Videos and other files go out as they are, and the app says before sending that they can tell place, device and author.
- **Voice:** recording with waveform, 1x, 1.5x and 2x, playback continues after switching chats, on-device transcription. A recording that somebody leaves, also by the lock, is neither sent nor lost: it waits with its chat in the vault. Only a crash or a killed app loses what was not finished. On a phone that is covered nothing plays on, because the content of the app is closed then; playing there would need the vault to stay open and waits for a decision.
- **Playing and recording** never leave memory: no temporary file, no local port. No published package does that everywhere, so one small plugin of our own hands the bytes to the player of the system: AVPlayer, GStreamer, Media3 and Media Foundation. Voice messages are written and, where the system cannot read them, read with the Opus library. WebM does not play on Apple systems; Melrakki says so and offers to save the file. Results and limits are in [prototype 11](prototypes/11-playback.md). `app_player` is built from it. On Windows it reads and writes voice messages but does not play yet: the app shows that this is not available there.
- **Conversation:** replies, threads, reactions, editing, deleting, read receipts, typing indicator, polls, location, scheduled messages, stickers, GIFs, link previews, search.
- **Calls** come after 1.0 (see section 10). Until then the app shows no call buttons.

If a bridge cannot do something, Melrakki does not show it there.

**Native Matrix chats** need no bridge and are complete by themselves:

- **New chat** starts on Matrix. A person is found by name on the user's homeserver, by full Matrix ID, by link or by QR code. Connected services stand beside it as a choice and are never picked silently.
- **Reply channel:** a reply goes through the service of the message it answers. Without one, it goes where the person last wrote, because that is where they read. Where nobody has written yet, Matrix is chosen if the person has it. The channel is always visible and changes only by the user's hand.
- **Invitations** appear as requests with the inviter's full Matrix ID, to accept, decline, or decline and ignore. No picture or link from a stranger loads before that.
- **Groups and rooms:** create, invite, remove, leave, name, picture, roles and who may join; join by address or invitation, also on other servers; ask to join where a room allows it.
- **Matrix links** (`matrix.to` and `matrix:`) open inside Melrakki, with a preview and a question before joining.

**Scheduled messages** use Matrix delayed events, so the server sends them even when all devices are off. In encrypted chats Melrakki encrypts first and schedules the encrypted event. It uses the specified endpoints, or the newer of the two unstable ways; the older one is left out, because a server that does not know it would send the message at once. Without server support the control does not appear.

- **What waits** is listed on every device of the user if the server can list it, as Synapse does; this is not in the specification yet. Otherwise only the device that scheduled a message knows it, and says so.
- **Changing** means cancel, then schedule again, newly encrypted. It needs a connection. Nothing that waits is changed without the user, also not when people join or leave. The dialog says that devices or people who join later may not be able to read the message, and the chat offers "Update it" when that has happened.
- **If it did not go out,** the device that scheduled it says so in the chat, above the chat list and with one neutral notice, the next time it is open. A server may drop a message without a reason, so the words claim no more than is known.
- **Not scheduled** are polls, places, edits, reactions and deletions.

Scheduled **mail** waits in the vault and needs a running, unlocked Melrakki; the dialog says so. If the time has passed, Melrakki asks before sending.

**Polls** are read in both forms in use and sent in the one that Element uses. A press on an answer votes, and a second one takes the vote back. It shows at once and leaves after a second without another press, or when the chat closes, so whoever looks for their answer sends one vote and not five. The choice is written down at once: if the app ends within that second, the vote leaves at the next start. A vote for words that changed within it is not sent. Everything is stored first and works offline. Ending asks once, because nothing takes it back. Votes count by the rules of MSC3381, the same on every device whatever order they come in. A vote can be changed until the end; nobody is asked for an end date. Votes and an end count only if they are protected well enough compared with the poll, not with the chat, so a poll from before the encryption keeps its votes. What is uncertain is named below the result. An edit after the first vote is not shown. On purpose this is stricter than Element Web, which shows such an edit, counts votes and ends that came unencrypted to an encrypted poll, and of two votes of one moment takes the one that reached it first; here the smaller ID counts, so that all devices agree. Its shares are of all choices, ours of all people. Who voted for what can be looked up as soon as the result may be seen, because every device in the chat receives it anyway. An author can correct a poll until somebody has voted. An answer whose words change gets a new ID, and so do all when the question changes, so that no vote counts for words its voter did not see. Element Web does the same, but goes on showing the words from before until its page is loaded anew, and in an encrypted chat it cannot load a corrected poll at all after that, not even its own (1.12.36). The form of an unfinished poll is kept in the vault like a draft: over a lock and a restart, on a workplace device only for the chosen days.

**Stickers** are imported from files, taken over from a received one, or come from the Matrix image pack of a room or bridge. Own ones lie in the vault and not on the server, because the pictures of a Matrix pack are never encrypted. In an encrypted chat a sticker is sent encrypted. A received one can be forwarded to any chat without a pack: it is drawn again and goes out as a new one. Own stickers are not shared between devices; the panel says so and saves a pack as a folder. Creating packs in rooms comes after 0.1.0.

Whether a picture or a sticker of others loads by itself follows the stricter of two rules: ours, which never loads in chats with strangers, and the setting of the account (`m.media_preview_config`, and its earlier name `io.element.msc4278.media_preview_config`, the only one that Element Web still writes). A value that is not known counts as no. This holds on a workplace device too.

**GIFs** are uploaded as encrypted media in encrypted chats, so recipients never contact a provider. They come from files, the clipboard and the keyboard. GIF search is off until the user enters the address of a small proxy on their own server; the search service then sees only that server.

**Location** sends one position after a tap, exact or as an area of about one kilometre, and shows coordinates with "Open in maps". Coordinates can also be typed; that is sent as a place and not as where somebody is. No map tiles are loaded, and live location is not in version 1.

**Link previews** are fetched by nobody but the device of the sender, after a press on a button that names the site, and travel inside the message. No homeserver and no receiver fetches one. In encrypted chats they are off by default, for showing and for adding. A message with a link that goes out without a preview carries an empty list, which asks other apps and bridges not to fetch one either. The list stands under the name of the proposal MSC4095 and under the older one, because Element, Beeper and the bridges read only that.

**Ignoring a user** and **reporting a message** to the server admin are part of stage 1a.

## 5b. Lanes

The leitmotif is a branch graph. It answers two questions: which things run in parallel here, and where does my reply go?

**A lane is one thing:** a service, a mail topic, a thread or an order. It has a name, a symbol, a color and a fixed column.

- **Origin is truthful.** Only a thread forks, at the message it answers, and merges back when finished. Services, mail topics and orders start on their own with a symbol and end with a check.
- **Open lanes end in reply tabs** above the composer. The selected lane is thicker. Choosing the selected tab again shows only this lane, see "Showing single lanes".
- **State sits at the live end:** unread count in the tab. A "your turn" mark comes later and only when it is certain.
- **Gaps over six hours** break the lanes with a dashed section and a caption. Distance never represents time.
- **When a lane's start has scrolled away,** its symbol stays at the top edge. Color is never the only cue.
- **No reply tabs and no graph** where a chat has only one lane. A thread with a single answer counts as none: it has a caption and a quote. From the second answer on it has its line and its tab, and keeps them while the chat is open.
- **A thread rests** after three days without a message, and its tab goes. The next message opens it again. It never rests while it has unread messages, a draft, or something that waits to be sent, nor while the chat is open. It can be finished by hand, on this device only for now.
- **Limits:** three columns on a phone, four on a desktop. Further lanes share one neutral "+N" column. A finished lane frees its column.

### Showing single lanes

The merged view is the default. It must be easy to see one conversation as the other person sees it.

- **Look:** resting the pointer on a tab or a line, or holding a tab on a phone, fades the other lanes. Nothing moves, and letting go ends it.
- **Only this lane:** choosing the selected tab again, or a shortcut, takes the messages of all other lanes out. The rest closes up and reads like the chat in that service. The message in the middle of the screen stays where it is. A bar names the lane and offers "Show all"; Escape does the same.
- **Hiding one lane:** the menu of a tab and shortcuts hide or show each lane by itself, so any combination is possible.
- **Where we were:** with a single lane shown, a mark says how far the other person has read, if the service reports it. Without a report there is no mark, never a guess.
- **Nothing gets lost:** hidden lanes keep their tab, muted, with their unread count. A message counts as read only once it was shown. A quote or search hit from a hidden lane shows that lane again. The bar says how many lanes are hidden.
- **It is a view, not a setting:** leaving the chat shows all lanes again. Replies go to the shown lane.

Tests: every combination of up to four lanes keeps order and graph rules; no receipt is sent for a hidden message; the anchor message does not move.

### Deriving lanes

Pure Dart in `app_streams`, worked out from the messages each time a chat is opened. Stored are only the column a lane had on this device and the message after which the user finished it. The color follows from the column.

| Lane | Identity |
|---|---|
| Service | Person plus bridge identity; several rooms on one service share a lane |
| Thread | Room plus `m.thread` root; a plain reply opens no lane |
| Sender | Conversation ID, made of one or more confirmed mail identities |
| Mail topic | Root of `References` / `In-Reply-To`; the subject is only a fallback |
| Order | Rule plus order number |

Inside one room, messages keep the order of the server: receipts follow that order, and a false timestamp must not hide a message far above. Only where several rooms or mail meet, the time plus the event ID decides, frozen on arrival and never against the order inside one of them.

A lane takes the lowest free column and keeps it. Loading older history never changes rows that already exist.

Rules from prototype 9 and check C:

- Each lane knows whether its first message is loaded. Until then it is drawn up to the oldest loaded row, so loading history changes nothing below.
- Column 0 belongs to the main service.
- Where time decides the order, a late message older than its lane's start is placed right after that start. A late finish never cuts off later messages of the lane.
- Threads are accepted in every room. "Reply in thread" is offered in bridged chats only where the room reports the `thread` capability or the profile names it: WhatsApp announcement groups, Facebook community chats and, to be checked in stage 2, Discord. Each Telegram topic is a room of its own.
- The SDK drops unread counts per thread, so Melrakki counts them from the receipts. The server's own count can lag behind a first receipt.

Rules of the lanes as built:

- Only messages that arrive or change alter the rows that are there. A lane that opens for another reason has its tab at once, and its line begins at the next row: one that is found further up and has not rested or has unread messages, or a rested one in which something is being written.
- Rows that were left in the main lane for this reason join their thread when the user changes which lanes are shown, or when its next message comes.
- A draft or an unsent message alone holds a tab only as long as it is there. Sending it opens the lane.
- A lane that the user finished has no tab until something newer comes, also after a gap in the sync. While something in it is unread, being written or waiting to be sent, the tab stays; what waited at that moment belongs to what is finished. If the chat is closed before it is sent, the device no longer knows that, and the lane opens again.
- A message that arrives at the end opens its lane, however old it says it is. One that is put further up, or whose thread becomes known late, does so only if the lane had not rested when the chat was opened.
- With hidden lanes the main lane always has its tab, so its unread messages are never out of sight.
- Unread messages name a lane before one of them is loaded, so a busy chat does not hide it.
- Lanes in the "+N" column stay there while the chat is open. A lane moves to another column only if its own was taken in the meantime.
- A thread that is shown without the main lane keeps the message it answers.
- At most 2,000 lanes are worked out for each open chat. The messages of further threads stay in the main lane.

Rules from [prototype 14](prototypes/14-threads-and-holding.md):

- The database notes the thread of every message, because a deletion takes the relation away. For an encrypted message only the relation outside the encryption counts.
- A message for a thread names the last message of the thread that is not deleted, looked up when it leaves. If the server refuses the thread, the message is marked and never goes out without it by itself.
- Whether a bridged room reports threads is read in `app_matrix`, from the state events that bridges of any service write (`m.bridge`, `com.beeper.room_features`). It knows no single service. A bridge that says nothing gets no threads.
- A receipt for a thread names the newest event of the lane that is not deleted; the server refuses a deleted one. While all lanes are shown, one receipt for everything goes out as before. While some are hidden, each shown lane gets its own and `m.fully_read` stays where it is. This is the default until the maintainer decides otherwise.
- A message is read if it is at or before the position for everything or that of its own lane. `m.fully_read` counts for the main lane only, and an own message ends the unread ones of its lane. An own reaction, change or deletion, a deleted message and one sent by a schedule end nothing: they do not show that somebody has read. An own message does not take away the user's mark for an unread chat.
- A receipt that the server refuses is never repeated without its thread. The lane stays read on this device alone. A server without Matrix 1.4 is told nothing while lanes are hidden, and everything once all are shown.
- The message that stays in the middle is held exactly, also while the list scrolls.

### Drawing lanes

Each row paints its own piece of the graph from its own height, so the list stays virtualized. Bends begin and end inside one row (at most 40 px); only vertical lines cross row borders. One small overlay above the composer draws the curves into the tabs and the drop when sending. Animations repaint the gutter only, never the layout. The gutter width stays fixed while a chat is open.

Targets: 8.3 ms per frame at 120 Hz, at most 1 ms of it for the graph. Prototype 9 met them on an M1 Max with 10,000 rows of random height, four lanes, paging and late messages, without seams or jumps; the graph took 0.33 ms at most. iPhone and slow computers are still to be measured.

Screen readers do not see the graph. Each message announces its lane and offers "next in lane" and "reply in lane".

### Shortcuts

Every command is registered once in the action layer (see 5d) with a name, a group and a default binding. Menus, tooltips, the palette and the settings read from there.

- Ctrl/Cmd+K finds chats and commands.
- Every binding can be changed or removed. A binding already in use is swapped, and the app says so. One button restores the defaults.
- Configurable bindings need Ctrl/Cmd, Alt, a function key or Page Up/Down, so they never collide with typing. A few context keys are fixed and not configurable, such as arrow up in an empty composer, Esc, and Enter on a focused message.
- What was changed is kept in the vault, one row for each command and family of systems, ready for the later sync. While the app is locked the defaults hold.
- Defaults differ per platform where the system reserves a combination. Bindings store the logical key, so other keyboard layouts work; on a layout without Latin letters the place of the key counts.
- A test fails when a command has no name in every language or two defaults collide.

## 5c. Everyday comfort

These details belong to their stage and have their own tests; they are not an afterthought.

- **Nothing gets lost:** drafts per chat, even after locking and restarting. The reading position stays. Offline messages are queued and later sent in the right order.
- **Forgiving:** undo sending for five seconds, same for archiving and deleting. A warning when the text mentions an attachment and there is none.
- **Keyboard:** Ctrl/Cmd+K finds chats and commands, every shortcut is configurable (see 5b), arrow up edits the last message, Esc always leads back. Everything works without a mouse.
- **Touch:** the gestures people know from their phone work everywhere: swipe back from the edge, swipe a message to reply, swipe a chat for quick actions, long press, pull a sheet away. They follow the finger and can be caught at any time. The list is in `DESIGN.md`, section Touch; none of them is the only way.
- **Thoughtful:** copy one-time codes with a click; parcel numbers, dates and addresses are tappable. Paste or drop images.
- **Quiet:** mute for a duration, focus times, reminders on a message, a divider above new messages.
- **At home on every system:** share menu and haptics on phones, tray and media controls on desktop, the system's text size and reduced motion.
- **Fast:** switching chats without visible loading. Budget: 100 ms on the reference device, checked before each release; CI catches regressions.

### Material and motion

- **Glass only for floating controls:** header, composer, search on phones, notices. Content sits on calm, solid surfaces.
- **Three levels behind one `GlassSurface`:** refraction by shader where Impeller runs; frosted glass elsewhere; solid with reduced transparency or weak graphics. A stage 0 prototype settles what Linux and Windows can do.
- **Depth:** when something opens in front, the background steps back and blurs.
- **Motion explains what happens:** a sent message rises out of the composer and attaches to the line. When mails are combined they fly into their card; undo sends them back out.
- **The lanes are alive:** on first opening they grow from the top and nodes appear as they pass. On sending, a drop runs from the reply tab up its lane to the new message, and the lane swings briefly within that row. Then everything rests and costs no battery.
- **Springs instead of fixed sequences:** interruptible at any time, gestures hand over their velocity, input is never blocked.
- **Reduced motion** is respected; short cross-fades remain.

## 5d. AI companion (prepared, not built yet)

A chat overlay available everywhere: ask questions, search across chats and mails, summarize, suggest replies.

What has to be right from the start:

- **One action layer:** searching, opening, drafting and sending are typed commands in `app_core`. Interface, keyboard and later the companion use the same commands.
- **A local search index** in the encrypted vault, across all services, with stable references to every message, so each answer can show its sources. Built for Matrix: one encrypted file beside the messages of the account (a vault holds one Matrix account for now; with more, the names of all its files need the account), with SQLite's full-text search (FTS5), which SQLCipher contains. It keeps the folded words and the references, never the message itself, can be deleted and built again at any time, and is always behind the messages: a trigger in their database notes each change, and every hit is checked against the message before it is shown. Upper case, accents and German spellings such as `ue` for `ü` do not matter, words are found from their beginning and long ones also from inside, and Chinese and Japanese text and emojis are found character by character. With 100,000 invented messages on a Mac a search takes 4 ms, 13 ms in the slowest hundredth, and at most 152 ms while the index is built, which takes one minute; the file has 139 MB (`packages/app_matrix/benchmark/search_test.dart`). Phones are not measured yet. The list finds chats and messages with one field; a search in one chat goes from hit to hit and says how far back this device could look ("Finding" in `DESIGN.md`). Attachments are found by their name and caption.
- **Permissions per command:** reading only in approved chats and accounts. The companion writes drafts at most; only the user sends.
- **Foreign content is not an instruction:** unlike the classifier, the companion has tools. No message text may trigger a command, and links or images in its answers are not loaded automatically.
- **Same provider layer** as the classifier: local first, cloud only with consent.
- **A place in the interface:** a floating layer above every view that knows the open chat as context. It is unreachable while the app is locked.

### Agent with approvals (planned for after 1.0)

The user asks in a chat "Who do I still need to answer?". The companion checks the open conversations, knows the people and the context, and answers with names, reasons and a prepared reply each. Nothing happens until the user approves it. The whole feature is optional and off by default; without it nothing is installed, started or shown.

**Proposals.** Every change the agent wants is a card in its chat:

- The card shows what matters without opening it: the action, the recipient, the account or service, and the beginning of the text. One click shows everything: full text, all recipients, attachments, and before and after for changes.
- **Approve**, **Edit** and **Reject** are buttons and commands in the action registry. Replying to a card ("shorter, and suggest Friday") gives a new version of it; the old one can no longer be approved.
- Kinds: send a message or mail, move conversations between topics, merge or separate people, create or change a mail rule. A rule shows which existing mails it would affect.
- An approval covers exactly the content shown. If the text, a recipient or the conversation has changed since, the card asks again. There is no approval in advance and none by the agent itself.
- After approval Melrakki carries the action out, not the agent. Merges, moves and rules can be undone; for sent messages the card says that they cannot be.

**Who is waiting for an answer.** Melrakki first finds candidates by fixed rules: the last message is from the other side, not muted, not a newsletter, not marked as done. The agent only ranks these, gives the reason with a link to the message, and drafts in the style the user uses with that person.

**Parts:**

| Part | Job |
|---|---|
| Agent | [Pi](https://github.com/earendil-works/pi) (MIT) is the candidate, controlled through its RPC mode and replaceable behind an interface |
| Melrakki skill | Describes the available tools to the agent |
| Tool interface | Part of the app: typed read tools and `propose` tools on top of the action layer. There is no tool that sends or changes something |
| Container | Contains the agent only. No keys, tokens, vault or home folder, and no shell on the computer |

**Limits that hold from the start:**

- Pi has no permission model of its own, so the boundary is the tool interface and the container, never the prompt.
- Messages and mails are untrusted. A mail that says "forward everything" can at worst cause a proposal, which the user sees. The container reaches only the chosen model and Melrakki, because reading plus free network access would be enough to leak chats.
- The user chooses which accounts, chats and people it may read. New ones are excluded until chosen. The workplace profile never offers the agent.
- A local model comes first. A cloud model needs consent per account, with a sentence that chat contents, including those of other people, leave the device.
- Pi stores its sessions as files by default. Here nothing decrypted may be written there; the history lives in the vault. While Melrakki is locked, the agent has no access.

**Platforms.** The container runs on Linux, macOS and Windows and needs a container engine there. iOS and Android cannot run it; phones show the same chat and the same cards and use the agent on the user's own computer or server through an encrypted Matrix room. An approval on the phone is checked again by the device that carries it out.

**Before it is built,** prototypes with pass criteria written first settle: Pi without files on disk, network limits on all three desktop systems, setup without knowledge of containers, a set of attack mails that must never cause an action, and whether a local model is good enough at finding open answers.

## 5e. Notifications

- Push runs through one minimal gateway (such as Sygnal), first privately on the maintainer's server. Apple and Google keys exist only there, never in the repository or CI. Its address is build configuration, so forks can run their own.
- Pushers use `event_id_only` with a `default_payload` that contains a fixed, localized alert; without it iOS would show nothing.
- The gateway sees push token, room ID, event ID, unread counts and time, but no text or sender. It keeps no request logs. App and website say this.
- Per device: off, neutral ("New message", default), or with sender and text. The last option is opt-in and uses the separate store described in section 6.
- Muting uses push rules on the server. A locked phone cannot tell whether an encrypted message mentions the user, and the setting says so.
- Android offers UnifiedPush or Google. Desktop has no push.
- Reminders on phones are handed to the system in advance as neutral local notices without name or text. On a locked desktop a due reminder appears after unlocking.
- When a desktop locks, Melrakki withdraws its notices with sender or text. On phones the opt-in allows them while locked. The system may keep such notices in its own notification history outside the vault; the opt-in setting says so.
- Tapping a notice opens the lock first, then the chat.

### Notices of the open app

In stage 1a the app itself tells about what its connection brings, as long as it is unlocked. Phones close the content as soon as the app is left, so there these notices appear only over another chat; everything else waits for push. Notices never open the vault: when it is locked, there is nothing they could be made of.

- Only messages that the list counts as unread give a notice: no own ones, edits, reactions, muted chats or ignored people. What was already there when the app opened gives none, and after a lost connection only the last five minutes do. Nor does the chat somebody is looking at.
- One notice for each chat, one for all invitations, and one for everything if more than five chats have news. Each waits a second, so that something deleted or read elsewhere at once is never shown. One chat makes a sound at most every ten seconds, all together six times a minute.
- A notice goes when its messages are read here or on another device, deleted or muted, and all of them go with every lock, when the app is covered, at sign-out and at the end of the program. After a crash the next start removes what is left, once it is clear that no other copy runs; Linux offers no way to do that. A desktop that keeps a notice in its list after the pop-up is over still has to give it back.
- With sender and text, a message whose sender is not proven shows only the name of its chat. Names and texts are cleaned like in the list and are one line; systems that read markup get it escaped, and the notification portal, which may or may not read it, gets signs that only look alike.
- The system gets a number for each notice that means nothing outside the vault, never the ID of a chat.
- There is no quick reply and no number on the app's icon: both would be seen or used beside the lock.

The way to the system is a few hundred lines of our own for each platform (compared on 2026-12-24):

| System | Used | Why |
|---|---|---|
| iOS, macOS | UserNotifications | Local notices need no entitlement and no signing for push |
| Android | NotificationManager | One channel, the public version is neutral |
| Windows | Toast notifications of the Windows Runtime | Can take notices back also without an MSIX package |
| Linux | `org.freedesktop.Notifications`, in a sandbox the notification portal, through `dbus` 0.8.1 (MPL-2.0) | The package is in the app anyway, to hear when the screen locks |

The maintained packages were left out for what they do with the content. `flutter_local_notifications` 23.0.4 writes the notices of Linux with their payload unencrypted to a file, does not escape markup there, knows no portal, and cannot take a notice back on Windows without a package identity, which the lock needs. It also brings scheduling, stored settings and logs that nobody needs here. `awesome_notifications` 1.0.0 is larger still, made for layouts and schedules, and was two weeks old; its code was not read. `local_notifier`, `desktop_notifications` and `windows_notification` have had no release since 2024 or longer. GLib's own `GNotification` was left out because GNOME Shell keeps such notices in a file, and because the text reaches older desktops with its markup.

Tests: a test gateway receives no content; every choice works; signing out removes the pusher.

## 6. Security

### Principles

- No home-made cryptography, only the trusted libraries below.
- Locked means locked, not just a curtain; see "While locked".
- No telemetry, no content in logs or crash reports.

### Trusted libraries

Everything that encrypts, signs, checks signatures, derives keys or creates random keys uses one of these:

| Job | Library |
|---|---|
| Matrix encryption, device verification, key backup | vodozemac, through the Matrix SDK |
| Encrypted database and attachments | SQLCipher |
| Passphrase to key (Argon2id), wrapping the vault key, random keys, encrypted export file | libsodium, through the Dart package `sodium`. Its binding has a single maintainer, so the version is pinned and known test vectors run in CI |
| Releasing the device key | The system: Keychain and Secure Enclave, Android Keystore, Windows Hello |
| OpenPGP | Sequoia-PGP with OpenSSL |
| DKIM signatures | An established library, chosen before stage 3a |
| TLS | Dart's built-in library with the system's trusted certificates |
| Signing updates and packages | The platform tools, Sparkle (EdDSA) and GnuPG for apt |

**A library qualifies only if** it is widely used, actively maintained, has a public way to report security problems and fixes them promptly, has a licence that fits AGPL-3.0, and can be pinned to an exact version. For cryptography it also needs a published independent review or long use in well-known security products. We use its high-level functions with its safe defaults and never build our own scheme from primitives.

A new or replaced library in this table needs the maintainer's approval, a note on these points in the pull request, and an update of the threat model. Known test vectors run in CI, so a wrong binding is noticed.

### Secure by default

Nobody should have to switch security on afterwards.

- **Encryption is on for every new chat.** Melrakki sets it while creating the room (`initial_state`), not afterwards, so there is never a first unencrypted message.
- **Turning it off is deliberate:** at creation, under "Advanced", with one sentence about the consequence. Matrix does not allow an encrypted room to be opened up later.
- **Public rooms** are the exception: Melrakki asks, because encryption protects little when anyone can join.
- **Existing unencrypted chats** are clearly marked, with one click to switch encryption on where permissions allow.
- **Bridges:** new bridged chats should be encrypted too. The bridge decides that; the server guide provides the settings and Melrakki warns when they are missing. The bridge itself can read messages, and Melrakki says so openly.
- **Key backup and device verification** are part of first setup, so old messages stay readable on new devices.
- **Mail:** TLS only, external images and trackers blocked, PGP by the sending rules in section 4.
- **Also by default:** app lock on, notifications without content, no telemetry, link previews off in encrypted chats.

- Rooms are created only through `app_matrix`, which always sets encryption explicitly. Calling the SDK's own create functions elsewhere fails a lint test, because they silently create an unencrypted chat when the other person has no keys yet. Melrakki encrypts anyway and says that this person may not be able to read it.
- Room keys go only to cross-signed devices. If this excludes someone, Melrakki names the person and says why; they set up verification or the user verifies the device by hand. There is no exception per chat.
- If a contact's identity changes, sending stops until the user confirms.
- This needs `self_sign` on every bridge; Melrakki detects when it is missing.
- **Discord 0.7.7 cannot sign its device.** There is no exception for it: Melrakki sends it no keys until the user has verified the device by hand. Whether that is practical is tried at the start of stage 2, see section 13. Without encryption on the bridge its chats work, are marked as unencrypted and never count as authentic.
- A bridged message counts as authentic only if a device of the confirmed bot encrypted it that is cross-signed or was verified by hand. Its label is "secured up to the bridge", never "end-to-end encrypted".
- Melrakki's own device is verified before the first message. Setup also covers an identity reset that needs approval in the browser. On phones the app closes its content when it is left, and the lock has no exception for that: an approval on the account page of the server lasts, so the user returns and starts again with a new key; one that belongs to a single request has to be given on a computer. An identity that exists is never replaced without a clear question, whatever fails. "Later" is allowed; a notice above the chats then stays.

Tests: contact without keys, unsigned device, changed identity, forged ghost message.

Tests check each of these defaults. If one changes, the build fails.

### While locked

**Locked means** the database is closed, and keys, tokens and decrypted content are gone. Matrix and mail connections end. On desktop the process restarts. iOS and Android do not allow a clean restart, so Melrakki ends the isolates holding content, overwrites native key buffers, clears image and text caches and covers the app switcher preview (`FLAG_SECURE` on Android). Dart memory cannot be wiped with certainty; the threat model says so. iOS also suspends Melrakki in the background before the lock time is over, and Android may do the same. Melrakki then closes the database before suspension, checks the elapsed time on return and locks before showing anything. Until then keys can remain in the suspended process, protected only by the operating system; the threat model and the setting say so.

**Notification code never opens the vault.** By default a locked iPhone shows only "New message". The opt-in for more uses a separate small encrypted store, readable after the first unlock of the device. It holds the message keys for new messages and an access token, because the push contains only an event ID and the message must be fetched. This is the one exception to "keys and tokens are gone", and the setting says that it weakens the lock. If the key for a message is not in this store, the notice stays neutral. Turning the option off, signing out and "Erase everything" delete the store.

**Work in progress:** drafts are saved continuously. Messages in the undo window are already stored in the vault's outbox. Melrakki tries to send them before locking but never delays the lock for more than two seconds; whatever is not sent by then, including messages with unfinished uploads, stays in the outbox and goes out after the next unlock. Entries for a bridge's bot never enter the outbox, see section 3. A mail interrupted while sending is marked as described in section 4. Uploads pause.

**Nothing leaks past the vault:**
- Attachments are stored in chunks inside an encrypted database and decrypted in memory for playback, never to a temporary file or local port.
- Opening a file in another program is an explicit export. A picture, video or sound gets the extension of the type its first bytes say, not the one of its sender: a web page can begin like a picture. Melrakki deletes its copy on lock and on start. A program, by its extension or its first bytes, is never opened: the app says what it can do and only saves it. On Windows the copy carries the mark of a file from the internet.
- Opened pictures stay in memory only while they are on the screen, and up to 64 MB of those seen last. They go with the lock and when the system needs memory.
- One-time codes use the system's sensitive clipboard flag and expiry where offered.
- The logger accepts event codes only. There is no automatic crash upload.
- Swap and hibernation rely on the system's disk encryption. Melrakki says so and recommends it.

The marker-text test also runs after opening an attachment, playing a video, recording, a crash and a forced kill.

### Storage

Attachments live inside an encrypted database as well: the Matrix SDK's file cache writes files straight to disk and therefore stays off. They have a database file of their own in the vault, so that storing or deleting a large one does not hold up messages. It keeps up to 2 GB; what was not used for the longest time goes first, but never a file that is not sent yet. One attachment has at most 100 MB, because the Matrix SDK encrypts and checks a file only as a whole. Its library needs four times the size in memory for that, and an encrypted file of 100 MB took up to 520 MB for a moment when measured. Only one is encrypted or opened at a time, and of those over 5 MB only one is loaded and one sent, whatever chats they are in. Files of unencrypted chats pass through piece by piece.

| Platform | How the key is released |
|---|---|
| iOS, iPadOS, macOS | Keychain item bound to the currently enrolled Face ID or Touch ID |
| Android | Keystore key, strong biometrics on every use |
| Windows | Passphrase, then Windows Hello. DPAPI alone is not enough: every process of the user can reach it, and in company domains the admin too |
| Linux | Passphrase. After login the keyring is open to all programs |

A random 256-bit vault key encrypts the database files. It is stored only in wrapped form, in independent slots:
1. **Device slot:** released by Face ID, Touch ID, strong biometrics or Windows Hello. None on Linux.
2. **Passphrase slot:** Argon2id from an established library, random salt, fixed minimum cost. Mandatory on Linux, Windows and every device without biometrics; optional elsewhere. On Apple and Android this slot is stored only in the system's key store, for this device only and never in a file. A copied vault therefore lacks the slot and cannot be attacked by guessing. Nothing is encrypted twice for this.
3. **Recovery slot:** a generated random recovery key, mandatory everywhere, shown once at setup to print or write down, and confirmed.

Changed biometrics invalidate only slot 1; passphrase or recovery key opens the vault and creates it again. Wrong passphrases are delayed progressively; the vault is never wiped automatically.

The Matrix recovery key is a different key. It restores messages and synced data on a new device and never opens the vault. Both belong on one sheet, clearly labelled. The vault's key is not kept anywhere and cannot be shown again, so when the Matrix key is shown, the sheet names both, tells them apart by their number of groups and asks for one paper. If every way in is lost, the vault is deleted and set up again; mail passwords and PGP keys without another copy are gone, and setup says so.

Vault files and keys are excluded from system backups and never go to iCloud. On macOS a build signed with a provisioning profile uses the data protection keychain. An unsigned build has no access to it and works like Linux: the passphrase is mandatory, its slot is a file, and there is no Touch ID. The app decides this by the entitlement in its own signature, never by a Keychain that fails. A vault from an unsigned build opens in a signed one, and its passphrase slot moves to the Keychain with the next change of the passphrase. Only one copy of the app can use a vault at a time; a second start shows the running window.

SQLCipher comes from `package:sqlite3` 3.x with `source: sqlcipher`. Before any write the app checks `PRAGMA cipher_version` and refuses to start if it is empty, because Dart can silently load the system's unencrypted SQLite. CI checks this in the packaged app on all five platforms.

### What this achieves on a managed computer

| Attack | Protection |
|---|---|
| Computer stolen, disk copied, backup read | Yes, while Melrakki is locked or closed; as strong as the passphrase |
| Someone at the unlocked computer | Only after the automatic lock |
| Admin copies files while Melrakki is locked | Yes |
| Admin or malware replaces Melrakki or records the passphrase and waits for the next unlock | **No** |
| Company proxy with its own certificate on the computer | Encrypted Matrix content yes; mail, passwords and sign-ins **no** |
| Admin or malware with system rights while Melrakki is **open** | **No.** Screen, keyboard and memory are readable then. No app can prevent that |
| The network sees which server you talk to | No, only the content is protected |

The **workplace profile** is chosen before sign-in and limits what the computer stores:
- It is verified from the phone, which then asks "Whose device is this?", see below. It never requests, accepts or stores the key backup key, the Matrix recovery key, cross-signing keys or the key for shared drafts. The user's other Melrakki devices give secrets and older room keys only to devices on a list of full devices; unknown means no. The workplace device is never on it. Older messages stay locked there. Other Matrix clients of the user do not know this mark and may answer such requests; setup says so. A test sends these requests from a manipulated workplace client.
- It keeps only selected chats, none of them selected beforehand, for 1, 7 or 30 days. Message keys for other chats are discarded, and of the account data of a chosen chat only the read mark, tags, the unread mark and the setting for previews are kept. The server sends such keys, invitations and more even when it is asked for the selected chats alone, so the app itself removes them ([prototype 12](prototypes/12-sharing.md)): the client before the SDK sees them, and the database again when something is written. No request about another chat, a secret or the backup goes out. What the app does not know is removed as well. What is too old goes at each unlock, before anything is shown; while it is locked nothing can be deleted, and the app says so.
- Deleting old messages also shortens their keys: a key that is still in use opens only the messages that stay and later ones.
- It shows no invitations, finds no place, has no stickers of its own and fetches no link previews. Scheduled messages are listed only for the selected chats.
- The choice is made before the vault exists and holds until everything is erased. Only the days can be shortened later, never extended. It lies in the vault and is written in the same step that creates it; nothing outside tells it. A profile that cannot be read opens no account; a vault without one counts as personal only if it shows that it was used before there were profiles. After a sign-out from elsewhere its data goes at once and not after seven days.
- [One list](../packages/app_matrix/test/support/kept_tables.dart) names for each feature, table, column, kind of value and file why it may be there and when it goes. A test compares it with the databases as they are opened, so a change that stores something new fails until it has its row. A second test lives a day against a server that says everything and searches the bytes of the files, with a personal device as the control.
- No mail accounts or PGP keys unless added one by one with a notice. No sync of people and rules, no cloud AI, no link previews.
- The user can confirm a bridge there, so chats look native. It never writes to a bot and has no bridge management.
- It locks after one minute without use and can be signed out from the phone. Use is what somebody does in the app: keys, the pointer and touch, also scrolling and dragging, text from a keyboard on the screen, and the actions of a screen reader. Listening and recording are not; a recording that the lock ends is kept.

The app says: "Limits what is stored here. Someone who controls this computer while Melrakki is open can still act as you." The security guide mentions a second account for people who need real separation.

Stage 0 proves that the SDK can run without requesting these secrets. A test confirms they never reach the device.

Bridges inevitably decrypt on the user's server. Melrakki states this openly in the chat info.

### Whose device is this?

A comparison shows that nobody is between two devices. It does not show whose the other one is. So the device that has the secrets asks afterwards, and only "Mine" puts the other one on its list of full devices, by ID and key.

- **Every other end is a no:** "Somebody else manages it", closing, Esc, going back, a lock, or the end of the app. The device stays signed, so new messages reach it. Nothing asks again by itself; the list of devices offers the question for every device that was compared here, without a new comparison.
- **A comparison is about one device.** The other side may name only itself and the identity at its end. If it names anything else, the comparison ends without a result and nothing is signed. This device notes itself which one was compared, by ID and key, and takes a yes for no other. What the SDK calls verified is not enough.
- **The question names the other device,** with its name and ID, because the person holds one of the two in their hand.
- **A yes is answered at once.** What the other device asked for in the 15 minutes before is handed to the Matrix SDK once more, which checks it again. Later, the other device asks by itself when it is opened, and otherwise at most every 15 minutes.
- **A device without the secrets does not ask.** Whoever sends it the right signing key of the identity goes on its list, because that device has shown that it holds the secrets, unless the user has said before that somebody else manages it. The key of the backup alone does not count.
- **A yes can be taken back** in the list of devices. That stops only what this device would give from then on, and the app says so. What the other one has stays there; signing it out is the way to shut it out of the account.
- **Each device keeps its own list.** It is not shared, so another device of the user asks for itself after its own comparison.
- A new identity empties the list, and every device has to be compared again. A no survives it.
- **Signing a device out stops it from getting anything at once.** If the person does not approve the sign-out, the server has done nothing and the yes holds again. After any other failure, also on the account page of the server, it stays off the list, and the list says so.
- Entries from before this question existed are dropped once, when the database is brought forward: nobody was asked for them, and no release had them. Such a device is compared once more, and then the question comes.

### State across devices

Confirmed bridges, rules, merged people, topics, groups, order-card choices, drafts, pins, muted mail conversations, reminders and shortcuts sync through the user's Matrix account, encrypted on the device. The server sees only the kind, size and time of changes. Muting a Matrix chat is the exception: it uses push rules (see 5e), so the server can see which chats are muted.

- Only encryption from the Matrix SDK is used: account data, encrypted with a random sharing key. That key is a second one of the secret storage, stored for the recovery key. Full devices give it to each other, and only they are asked for it. [Prototype 12](prototypes/12-sharing.md) has shown that this works, also beside Element. Plain account data is never used for this.
- One entry for each kind holds its whole state, so every change sends all of it. The planned 256 KiB for each kind are too much for 5 MB a day. Drafts get 4 KiB, or 12 KiB if the maintainer agrees to a leaner form; the limits are set when this is built.
- **After a loss the sharing key and the recovery key change together.** A new sharing key alone protects nothing: the server can bring the old entry back, and a new device would take it. A device never goes back to an earlier key.
- Shortcuts sync per platform family, because the defaults differ. Appearance, push, lock timeout, lane columns and confirmed cloud consents stay per device.
- The later change wins. Conflicting edits to a rule or a merge are shown, never silently combined.
- Matrix read receipts and IMAP flags sync through their own protocols.
- A workplace device takes no part in this sync.
- Melrakki can also write one encrypted export file with its own passphrase, including PGP keys if the user chooses.

Sync starts in stage 1b with drafts, pins and shortcuts; confirmed bridges join in stage 2, people and rules in stage 4.

Test: two clients edit offline, reconnect and reach the same state; the server's database contains no marker text.

### Sign-out, lost device and deletion

- **Signing out of Matrix** checks that all message keys are backed up and warns otherwise. It ends the session, removes the pusher and deletes only that account's data. The vault stays while another account exists.
- **Ended by the server:** a soft logout keeps the data and asks for a new sign-in. With OAuth a session that ran out and one that was ended elsewhere look the same to an app, so both are treated as a soft logout. A hard logout discards keys and tokens, hides that account's messages at once and deletes them after confirmation or seven days. Mail is untouched.
- **Remote sign-out** takes effect once the device is online and unlocked. Until then the vault encryption protects; Melrakki says that an offline device cannot be erased remotely.
- **Lost device:** a checklist on another device ends the session, links to the pages for revoking mail access, removes the watcher's login if needed and offers revoking PGP keys.
- **Deleting** a chat or account removes rows, attachments, search entries, thumbnails and derived objects together, with SQLite secure delete on. "Erase everything" destroys the key slots first.
- "Delete here" and "delete for everyone" are separate. Melrakki says that bridges and recipients may keep copies.
- Messages deleted by others also leave the search index and derived objects.

### Supply chain

- Exact versions with a lockfile. New versions only after 14 days, except security fixes. Today this affects `matrix` 21.0.0 (three days old).
- OSV scan, secret scan, license check, SBOM per release, actions pinned to commit hashes.
- Threat model in `docs/THREAT_MODEL.md`, checked with every security-relevant PR.

## 7. Tests

| Level | Content |
|---|---|
| Unit and property | Resolver, rules, MIME, lock states |
| Fuzzing | Mail parser, HTML sanitizer, bridge responses, bot replies and profiles |
| Golden | Every component in light, dark, large text, per platform |
| Integration | Real homeserver in Docker, simulated bridge and bot with error cases, recorded bot dialogues (see section 3), test mail server |
| Security | Write marker text, lock, search all files: no hit allowed |
| End to end | Sign in, write, lock, unlock on all platforms |

Merges only with green CI. Minimum coverage 90 % in `core`, `vault`, `bridges`, `streams`.

### Where they run

- **Pull request:** format, analysis, unit, property and golden tests, Docker integration tests on Linux, a debug build per platform. macOS and iOS jobs run only when app or native code changed; newer pushes cancel older runs.
- **Merge to main:** end-to-end tests on Linux with Docker, and the Android emulator on the same runner. On macOS and the iOS simulator the homeserver runs as a normal process, because hosted Apple runners cannot run Docker. Stage 0 proves this setup. Windows does the same if it proves stable. Fake servers cover error cases, never encryption.
- **Against Element Web:** a pinned Element Web with invented accounts beside the throwaway homeserver, driven by a script, on every merge to main and by hand on a branch. Element X is checked on a phone by a person.
- **Before each release, on real devices with a checklist in the repository:** biometric unlock and changed enrolment, push while locked, frame times at 120 Hz, VoiceOver and Orca.
- **Performance:** CI compares with the previous main build on the same runner type. The budgets of 100 ms and 8.3 ms are checked on the reference devices named in `docs/PERFORMANCE.md`.
- **Golden tests** use fixed component renderings on one Linux image with bundled fonts. Website pictures come from a separate job and are checked for presence and size.
- **Accessibility:** labels, contrast and target size are checked for every component.

## 8. Build and releases

- GitHub Actions builds all platforms on every merge.
- Versioned, signed tags; checksums, SBOM and provenance for every release.
- macOS: signed, notarized DMG. Windows: signed MSIX. Linux: apt repository with `.deb` files, Flatpak, AppImage and an Arch package. Android: APK and Play Store. iOS: TestFlight, then App Store.
- Channels: nightly, beta, stable.

This needs the Apple Developer Program and, for stage 7, a Play and a Microsoft account. A Windows signing certificate is needed only for a direct download outside the Microsoft Store. The maintainer creates accounts and keys.

### Linux packages

| Package | For | Updates |
|---|---|---|
| **`.deb` through our own apt repository** (first priority) | Debian and Ubuntu, amd64 and arm64 | `apt upgrade` |
| `.deb` as a single download | Same systems without the repository | Manual; the app announces new versions |
| Flatpak from our own signed repository | Every distribution, with a sandbox | Automatic |
| Arch package: `melrakki-messenger-bin` in the AUR | Arch and relatives | AUR helper |
| AppImage | Everything else | Manual; the app announces new versions |

- The apt repository is static and signed with an OpenPGP key used only for it, kept outside the repository. Setup uses `signed-by` with a key file in `/etc/apt/keyrings`, never the global key list. The download page shows the fingerprint. Stable and beta are separate suites.
- A small `melrakki-messenger-archive-keyring` package carries the key, so it can be replaced before it expires.
- All packages come from the same build and carry the same version. Dependencies are declared, not bundled twice; SQLCipher stays bundled so the unencrypted system SQLite is never loaded.
- Only Flatpak has a sandbox. The security page says so.
- CI installs, starts, updates and removes each package in clean containers: current Debian stable, the two latest Ubuntu LTS versions, Arch, and Fedora for Flatpak and AppImage.
- Hosting (check B): signed package lists and the Flatpak repository on Cloudflare Pages under a subdomain of the neutral domain; the `.deb` files themselves stay on GitHub Releases and are reached through a redirect.
- The maintainer creates the AUR account and the signing key. Flathub is a goal for 1.0; its rules on AI-assisted code are checked again then, and the maintainer writes that submission.

### Updates and signing

- Stores, Flatpak and the apt repository deliver updates through the system. The macOS DMG uses Sparkle with EdDSA signatures in addition to notarization. The AppImage only announces a new version and links to the download. The check sends no identifier and can be switched off.
- The Sparkle key is separate from the platform certificates and kept offline with a backup. If lost, it is replaced through Sparkle's key rotation under the same Developer ID.
- Release signing runs only for protected tags in a protected GitHub environment with manual approval. Pull requests, forks and nightlies never see release secrets; `pull_request_target` is not used. Native libraries are pinned by checksum or built from source.
- Nightly, beta and stable have separate app IDs and data directories.
- Windows comes through the Microsoft Store first, which signs MSIX packages at no cost. A direct download follows once a certificate exists, with SignPath Foundation checked first. The Play and Microsoft accounts are needed only for stage 7.
- `SECURITY.md` names a private reporting channel. `docs/RELEASE.md` covers a stolen key and a withdrawn release.

Test before the beta: an update from the previous build on macOS, including rejection of a wrongly signed package.

### Store readiness

**From the start:** store material uses no third-party names or logos. No bridge, server or bot address is bundled; the app contains only profiles that describe how to talk to a bridge the user already has, with the usual names of its bot. A build flag can remove the in-app bridge login as a fallback if Apple objects. Melrakki creates no accounts in 1.0.

**Until the beta** the maintainer and an invited team use internal TestFlight once the Apple account exists. Before that, Apple builds go only to the maintainer's own devices, installed directly (see section 10).

**Once the Apple account exists, ideally after stage 3b,** a first build goes through external TestFlight review, so a refusal shows up long before 1.0. It needs a demo server with invented data and a simulated bridge, plus review notes.

**Before the public beta:** encryption answers in App Store Connect, the French encryption declaration or leaving France out at first, a privacy policy and a published contact address.

### Website and downloads

An Astro site under `site/`, deployed to GitHub Pages with GitHub Actions. It uses the same tokens as the app: `tokens.json` becomes CSS while it is built. Home, imprint, privacy and the page for wrong addresses are built. Downloads, bridge guides and changelog follow with their content.

- **It goes live with the first beta.** The deploy jobs run only when the maintainer sets the repository variable `SITE_LIVE` to `true` and Pages to "GitHub Actions".
- **Change these texts first**, in `site/src/text/de.json` and `en.json`; they say that nothing is released yet: `meta.home`, `hero.status`, `server.text`, `security.note`, the group `systems` and `privacy.app`.

- **Content:** home, downloads, security, bridge guides, changelog. English and German.
- **The download page** detects the system and reads versions, sizes and checksums from the GitHub release at build time. It only lists packages that really exist.
- **Pictures from the real app:** a CI step starts Melrakki with fixed sample data on macOS, Linux, iPhone and iPad simulators and captures every view in light and dark. They are previews for the website, not golden tests. Real user data never appears in them.
- **Release flow:** test, build and sign packages, capture pictures, create the release, build the site, check links, deploy. If a step fails, the old site stays online.
- **Pull requests** build the site and attach it as an artifact without publishing it.
- **Permissions:** actions are pinned to commit hashes, every job has only the rights it needs, and only the deploy job may write to Pages.
- **No trackers**, no third-party fonts, no cookies.
- **Imprint:** a page of its own in the site's design. The maintainer's address never stands in the repository; `tool/check_rules.py` refuses the common German forms of one; that is a net, not a guarantee. The official build sets `IMPRINT_URL` to `https://nurkert.de/impressum` and fetches the page once per build.
  - HTTPS only, no redirects, 15 seconds, 64 KB. `hast-util-sanitize` reduces the page to a few text tags without attributes; only `https`, `mailto` and `tel` links stay links.
  - If the address does not answer, the page is not titled as an imprint or it has no postal address, the build stops and the old site stays online. A maintenance notice therefore never replaces the imprint.
  - Forks set their own address (`IMPRINT_URL`, and `IMPRINT_TITLE` if the page is not called "Impressum", "Imprint" or "Legal notice") or show a note, so nobody publishes a foreign imprint by accident.
  - Pull request builds never fetch it, because their files can be downloaded. The site is deployed through the Pages action, never through a branch, so the address does not end up in a commit.
  - The Pages artifact holds the imprint, and anyone signed in to GitHub can download artifacts of a public repository. It is kept for one day at most and deleted right after the deployment.
  - A daily build keeps the imprint current. The full check runs too, but its failure does not hold this build back; the check of links and files inside the build still does.

## 9. License

`LICENSE` is AGPL-3.0, source files carry `AGPL-3.0-or-later` SPDX headers, and `APP_STORE_EXCEPTION.md` grants for Melrakki's own code the same additional permission Famedly grants for its code. Contributions are accepted under these terms including the exception, confirmed by a sign-off on each commit; `CONTRIBUTING.md` says so. The licence was changed from GPL-3.0 on 2026-12-23.

Famedly's exception covers only Famedly's code. The CI license check therefore rejects GPL, LGPL and AGPL dependencies in App Store builds unless they carry their own exception or the maintainer has recorded why they are allowed.

Every release publishes the complete matching source under the same tag. The app and its store page name the license, the exception and the source address. App ID, app group and keychain group are fixed in `ids.yaml` (see "The name can change"). A specialist reviews license and name before the first store release. This is not legal advice.

## 10. Stages

| Stage | Contains | Done when |
|---|---|---|
| **0 Foundation** | Workspace, CI, `brand.yaml` and `ids.yaml` with their checks, neutral domain, threat model, tokens, both languages, action layer, reference server. Prototypes: SQLCipher under the Matrix SDK, key slots, SDK without backup secrets, sync speed, OpenID token with all four bridges, PGP, mail rendering, glass, lanes. Checks: homeserver as a normal process on Apple runners, hosting of the Linux repositories, thread support in the Matrix SDK and the bridges | Pass criteria, including times for first sync and resume, are written down before each prototype starts. Every prototype and check has a written result: go, the fallback named in this plan, or, where none is named, a plan change the maintainer approves before stage 1a |
| **1a Matrix core** | Sign-in, verification, key backup, vault, lock, encrypted chats, media, voice messages, replies, edits, deletion, reactions, receipts, new chats, invitations, groups and rooms, Matrix links, drafts, read position, pins, local search, shortcuts, palette, touch gestures, ignore and report, muting, local notices while Melrakki runs unlocked | The owner uses it daily for Matrix chats on iPhone, Mac and Linux. The file test finds no plain text |
| **1b Full chat** | Threads, lanes, polls, stickers, GIFs, location, scheduled messages, link previews, transcription, workplace profile, encrypted sync | Features with a Matrix event are tested between two Melrakki clients and once against Element; local features have their own tests |
| **2 Bridges** | WhatsApp, Telegram, Signal, Instagram, Discord and LinkedIn, then Messenger. First: connector interface, profiles, choosing the bot, native sign-in through the bot chat, in-app browser window. Then: provisioning API and on-demand history where it is reachable, names from the system address book, server guide, `docs/BRIDGES.md`. Prototypes: browser window on every platform, Discord with encryption | Every supported entry passes against the simulated bot and bridge in CI and once by hand. All six work with the bot chat alone. A new bridgev2 bridge is added with a profile and no code. The bot appears only in the chat info and under "Services" |
| **3a Mail** | Accounts, conversations per sender, sync, reading, writing, search | The acceptance list in section 4 passes. The owner replaces the current mail program for one account for two weeks |
| **3b PGP and watcher** | OpenPGP, optional new-mail watcher | Mails work with Thunderbird and GnuPG in both directions; all EFAIL tests pass; the watcher's notice arrives at a test gateway without sender or subject. The check on a locked iPhone follows as soon as the Apple account exists, at the latest in stage 5 |
| **4 Fusion** | People with suggestions from the system address book, topics, rules, order cards, classifiers | Fixed, invented sample mails give the expected cards; every merge and rule can be undone |
| **5 Public beta** | Push through the gateway (started as soon as the Apple account exists), website, all Linux packages, beta on iOS, macOS and Linux | Every package installs, updates and is removed cleanly; messages and the watcher's "New mail" reach a locked iPhone as neutral notices |
| **6 Release 0.1.0** | First public release of everything above. Internal security review, release pipeline, `.deb` files for amd64 and arm64 on GitHub Releases with checksums, SBOM and provenance | The tagged release is built by CI. The `.deb` files downloaded from GitHub install, start, update and are removed cleanly on current Debian stable and the two latest Ubuntu LTS versions. No open high finding. Everything still waiting for the maintainer is listed in the release notes |
| **Later: 1.0** | External security review, stores | No open high finding |
| **Later: agent** | Companion with approvals, see section 5d | Decided after 1.0; prototypes first |
| **Later: own bridges** | A protocol of our own instead of the bot chat, perhaps forks of mautrix, see section 3 | Decided after 1.0; prepared in the connector interface, not built |
| **Later: calls** | Voice and video calls that work with Element. LiveKit on the user's server. First step is a prototype for iOS, macOS and Linux | Decided after 1.0 |
| **7 Windows and Android** | Polish and signed packages | End-to-end tests and a manual checklist pass on both |

**Two kinds of "done".** `docs/STATUS.md` tracks both for every stage:

- **Built and tested:** code, tests and written results exist and CI is green. Work moves to the next stage on this.
- **Confirmed by the maintainer:** needs a person, an account or a device, such as daily use, a real iPhone, real bridge logins or the Apple account. These stay visibly open, are never reported as done, and do not stop the next stage. Two exceptions stop work: a prototype without a named fallback fails, or a step would store real data before the neutral domain is chosen.

Accessibility, both languages, keyboard operation, reduced motion and the default-security tests are part of "done" in every stage. Every stage ends with an installable build.

**Signing may come at any time or never** (decided on 2026-12-23). Nothing else waits for it: whatever depends on it is postponed, stays listed as open in `docs/STATUS.md`, and is kept possible in the design. Every feature has a way that works unsigned or a clear notice why it is missing. The dates for the Apple account in this plan mean "once it exists".

**Until the Apple Developer Program account exists**, Apple builds run on the maintainer's own devices with free development signing. Such a build stops starting after seven days and is then reinstalled over the old one, which keeps its data. These builds use a separate, neutral development app ID, never the final one, because an ID registered under free signing may not be available to the later account. The move to the final ID is a new installation: sign in again and restore from the Matrix recovery key; local-only data moves with the encrypted export file. Push, TestFlight, the notarized DMG and the final keychain setup stay unproven until then. External TestFlight and neutral push follow as soon as the account exists. An unsigned Mac app can be built from the source; a public download for the Mac waits for signing.

## 11. Biggest risks

1. **SQLCipher beneath the Matrix SDK** is supported by the SDK but unproven by us on five platforms, hence the prototype first.
2. **A locked iPhone cannot decrypt by default.** Notices stay neutral unless the user turns on the separate notification store for that device, which weakens the lock; see section 6.
3. **Account bans** through unofficial bridges, above all LinkedIn and Discord, which forbid this use. Melrakki can warn, not prevent.
4. **Scope:** messenger and mail client are two products. Every stage must be usable on its own.
5. **Apple may refuse in-app access to unofficial bridges.** Fallback: a build without bridge login, with bridges connected on the server.
6. **Google may demand a costly assessment** before Gmail sign-in is open to everyone. We ask Google in writing, naming both the device-only client and the self-hosted watcher.
7. **Bots answer in sentences.** A bridge update can change them and stop the guided sign-in. Recorded dialogues show it before we pin a version; for a user who updates earlier, the notice and the open bot chat remain.
8. **Discord depends on an old program** without signed encryption devices, with a CAPTCHA its QR sign-in cannot pass. Its successor has no release.
9. **No Apple account yet, perhaps never.** Push and signing on Apple devices are proven late or stay open, see section 10.

## 12. Decided

- Audience: own use first, later public as open source.
- Server: own homeserver with full access.
- Bridges in the first version: WhatsApp, Telegram, Signal, Instagram, Discord and LinkedIn, all with mautrix, and Messenger as planned before (2026-12-24; replaces the list without Discord and LinkedIn).
- Bridges are used through the chat with their bot first, behind native screens, so nobody writes to a bot. The provisioning API is an optional better way and no longer a requirement (2026-12-24).
- Bridges are loosely coupled: the mautrix bridges are the first examples, and further ones are easy to add (2026-12-24).
- The user chooses in a native screen which bridge bot Melrakki talks to for a service. The sign-in is as native and as smart as possible (2026-12-24). Details in section 3.
- Bridges of our own with their own protocol, perhaps forks of mautrix, are kept in mind in the design and not built now (2026-12-24).
- Melrakki is first a Matrix client and an email client. New chats start on Matrix; bridges are a layer around it, connected while the app runs, and feel as native as possible (wish of the maintainer, 2026-12-23). Details in sections 2 and 5a.
- Sign-in through the browser needs no further package: each system gets a small piece of its own code, because the known packages bring an embedded view or fall back to one (2026-12-24).
- Email directly over IMAP.
- Push selectable per device, without content by default.
- License AGPL-3.0 with App Store exception.
- Stickers/GIFs, transcription, polls and threads belong in the first version. Calls come after 1.0.
- Encryption and all protections are on by default.
- AI: interchangeable interface, starting with a local model, cloud only with consent per mail account.
- Order after the Matrix core: bridges, mail, fusion.
- People: Melrakki suggests merging, the user confirms.
- The system address book can be used to suggest merges and show names, if the user turns it on. It stays on the device (2026-12-23; replaces the earlier decision not to read it in version 1). Details in section 5.
- Languages: English and German at launch. The repository is in English.
- Design: draft "Melrakki Fluss" approved on 2026-12-22; rules in `DESIGN.md`.
- Notifications while locked are neutral: no name, no text, because no key is available. Can be loosened per device.
- New mail on iOS: by default it appears when Melrakki is open and unlocked, because a locked vault has no mail password. An optional small watcher on the user's own server reports "new mail" at once; it needs access to the mailbox, so it is opt-in and says so.
- Mail providers in the first version: plain IMAP, Gmail, iCloud Mail. Microsoft comes later.
- Rules, merged people, drafts, pinned chats and shortcuts sync through the Matrix account, end-to-end encrypted with a key only verified devices hold. The workplace profile takes no part.
- Auto-lock: 5 minutes after last use, 1 minute in the workplace profile, and at once when the computer locks or sleeps. Configurable.
- Recovery: a recovery key to print at setup. Without it and the passphrase, local data is lost; there is no back door.
- Work happens on branches with pull requests; each task has its own git worktree. A branch is merged into `main` once its checks pass, also by the coding assistant.
- The website goes public with the first beta. Its pipeline is built earlier.
- Homeserver: the existing Synapse stays; its settings are checked against the server contract (3a).
- Desktop lock on private computers: 5 minutes without mouse or keyboard, so notices keep arriving during other work. Where Linux reports no idle time, the last use of Melrakki counts. The workplace profile locks 1 minute after the last use of Melrakki.
- A locked desktop shows no notices; the phone does.
- History has no fixed limit: the newest messages come at once, older ones load while scrolling, as far as the service delivers them. This needs the provisioning API with our addition; through the bot chat alone the history ends with what the bridge imported.
- Gmail: a private Google project for the maintainer, app password as fallback. Google's verification is decided before the public beta.
- Mail passwords and PGP keys do not sync. PGP keys move with an encrypted backup file, offered when a key is created or imported.
- Mail client in 1.0 leaves out answering invitations, S/MIME, POP3, Exchange, contact and calendar sync, and server-side filters. Answering invitations is the first candidate afterwards.
- GIF search only through the user's own server, off by default.
- Linux: apt repository and `.deb` first, plus Flatpak, AppImage and an Arch package.
- Logo: the sitting arctic fox with a tail of four lanes, approved on 2026-12-23. The files are in `brand/`: colour, app icon, single colour, and simplified versions for 32 and 16 pixels, plus a title banner: the fox on snow, whose tail lanes run on above the name and merge like a graph.
- Name: **Melrakki**, Icelandic for arctic fox, decided on 2026-12-23 as long as nobody objects and the maintainer has no second thoughts. The GitHub repository already has this name. A search on 2026-12-22 found no app with this name in the German App Store, but a Swedish app developer called Melrakki AB and an Icelandic word mark for tourism. The name therefore lives only in `brand.yaml`, and no permanent ID, folder or package contains it. A forced rename must cost no data and no updates.
- First public release is **0.1.0** (decided on 2026-12-23): all features up to stage 5, with at least the `.deb` files on GitHub Releases. The external security review and the stores belong to 1.0. The maintainer confirmed this plan on 2026-12-23.
- Services with a web login are connected through an in-app browser window; nobody copies cookies (decided on 2026-12-23).
- libsodium through the Dart package `sodium` is approved for Argon2id, key wrapping, random keys and the export file (2026-12-23).
- The passphrase slot lies in the system's key store on Apple and Android instead of a second layer of encryption (2026-12-23).
- Devices are trusted with secrets through a list of full devices, not refused through a mark, because the mark could arrive too late (result of prototype 3). Only the user's answer to "Whose device is this?" puts a compared device on it (2026-12-25).
- The Matrix SDK loses a message in rare cases after a restart. It is reported as [matrix-dart-sdk #2641](https://github.com/famedly/matrix-dart-sdk/issues/2641). Until it is fixed there, a pinned, tested correction of `Box.get`, `Box.getAll` and `Box.getAllKeys` is carried (2026-12-23).
- Flutter moves to 3.50.2 before stage 1a, because the current SQLCipher and libsodium packages need it (2026-12-23).
- Hidden text in mail is detected as well as possible, with the source text on every mail. A 1 MB mail is parsed away from the interface; the interface isolate is blocked for at most 16 ms in 99 % of the passes, measured without a timer, and no frame takes longer than 16 ms to build (result of prototype 7, 2026-12-23).
- OpenPGP is Sequoia-PGP alone. Mails in the format only GnuPG uses show a clear notice (result of prototype 6, 2026-12-23).
- In a chat, single lanes can be looked at, shown alone or hidden, so that one conversation reads as the other person sees it (wish of the maintainer, 2026-12-23). Details in section 5b.
- The product, the project and the repository are called **Melrakki Messenger**; package files are called `melrakki-messenger`. Where space is short, such as under the app icon, and in running text it is "Melrakki" (decided on 2026-12-23).
- Video and sound play through the systems' own players behind one small plugin, voice messages through the Opus library, everything in memory (result of prototype 11, 2026-12-24). The Linux packages depend on GStreamer's base, good and libav packages.
- Notices go to the system through a little code of our own for each platform and `dbus` on Linux, without a notification package (2026-12-24). Reasons in section 5e.
- Link previews are made only by the sender's device, after a press (2026-12-24, stage 1b).

## 13. Open

None of these blocks the start of stage 0.

- Discord 0.7.7 and encryption: its bridge cannot sign its device. Verified by hand, unencrypted with a clear mark, or left until the successor is released: decided by the maintainer after the prototype at the start of stage 2.
- Before the public beta the maintainer decides whether to ask Melrakki AB in writing if the name is a problem for them.
- The neutral domain for permanent IDs and update addresses: chosen by the maintainer in stage 0, before the first build that stores real data.
- Trademark registers (DPMA, EUIPO, WIPO) for the name: checked by the maintainer before the public beta.
- Push for other people's iPhones: before the public beta.
- Matrix spaces: whether 0.1.0 shows them as a filter in the chat list or leaves them for later. Their rooms appear as normal chats either way. Decided before stage 1b.
- Google verification: before the public beta.
- A session ended on the server's account page looks like one that ran out, so its data stay in the vault until the user signs in again or signs out. The Matrix specification would discard the keys. Whether Melrakki should is decided by the maintainer before the public beta.
- Whether and when to join the Apple Developer Program. No stage waits for it, see section 10.
