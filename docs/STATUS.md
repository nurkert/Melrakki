# <picture><source media="(prefers-color-scheme: dark)" srcset="../brand/headers/status-dark.svg"><img src="../brand/headers/status-light.svg" alt="Status" width="830"></picture><rp>Status</rp>

Built and tested means code, tests and written results exist and CI is green. Confirmed means the maintainer has checked what only a person, an account or a device can show. See section 10 of the [plan](PLAN.md).

| Stage | Built and tested | Confirmed by the maintainer |
|---|---|---|
| 0 Foundation | Done, with [results](prototypes/README.md). The detailed OpenPGP result is not published yet; its decision is in the plan | Neutral domain for permanent IDs: open |
| 1a Matrix core | In progress: vault with its lock, accounts, sync and sending text, and the first screens: set-up, lock, sign-in with a password, chat list and conversation, with answers, edits and their versions, deleting with undo, reactions, receipts, typing, read position, pins and reporting a message, and with finding people, invitations, groups and rooms with their roles, asking to join, Matrix links, ignoring and muting. The user's Matrix identity: set-up with a recovery key, confirming a device by key or by pictures, comparing with other people, key backup, reset, and the list of own devices. Unsent changes, deletions and a chosen picture outlast a closed dialog; the last two also a covered app. On the Mac the menu bar comes from the list of actions. `matrix:` links of other apps open on macOS, iOS and Android; Linux and Windows are open, and nothing notifies yet, so muting only changes the list and what the server is told. Stickers, polls and calls of other apps show only that they are there. Missing: sign-in through the browser | Daily use on iPhone, Mac and Linux: open. Comparing pictures with another app such as Element: open. Waits for signing: Touch ID, Face ID and Keychain. An unsigned Mac build is complete with the passphrase alone. The signed one needs a provisioning profile and the entitlement `keychain-access-groups` |
| 1b Full chat | Begun: `app_player` plays video, sound and voice messages with the systems' players and records voice messages, all in memory. No screen uses it yet. Tested with generated files on macOS and Linux; built but never run on iOS and Android. Missing: proof on iOS that Apple's player keeps no temporary file, playing on Windows, WebM on Apple systems, sound while the app is in the background of a phone | One check against Element: open. A real microphone, and playing on an iPhone and an Android phone: open |
| 2 Bridges | Not started | One run with real accounts for each service: open |
| 3a Mail | Not started | Two weeks with one real account: open |
| 3b PGP and watcher | Not started | Locked iPhone, waits for signing: open |
| 4 Fusion | Not started | None needed |
| 5 Public beta | Not started | Signing keys for the package repositories: open. Waits for signing: push on a locked iPhone, TestFlight, notarized Mac download |
| 6 Release 0.1.0 | Not started | Approval of the release notes: open |

The website is built and tested in `site/`: home, imprint, privacy and the page for wrong addresses, in German and English. It is not public. It goes live with the first beta, once the maintainer sets the repository variable `SITE_LIVE`. Section 8 of the plan lists the texts to change before that.
