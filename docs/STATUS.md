# <picture><source media="(prefers-color-scheme: dark)" srcset="../brand/headers/status-dark.svg"><img src="../brand/headers/status-light.svg" alt="Status" width="830"></picture><rp>Status</rp>

Built and tested means code, tests and written results exist and CI is green. Confirmed means the maintainer has checked what only a person, an account or a device can show. See section 10 of the [plan](PLAN.md).

| Stage | Built and tested | Confirmed by the maintainer |
|---|---|---|
| 0 Foundation | Done, with [results](prototypes/README.md). The detailed OpenPGP result is not published yet; its decision is in the plan | Neutral domain for permanent IDs: open |
| 1a Matrix core | In progress: vault with its lock, accounts, sync and sending text, and the first screens: set-up, lock, sign-in with a password, chat list and conversation. The user's Matrix identity: set-up with a recovery key, confirming a device by key or by pictures, comparing with other people, key backup, reset, and the list of own devices. On the Mac the menu bar comes from the list of actions. Built, but without screens yet: answers, edits, deleting, reactions, receipts, typing, read position and pins; invitations, groups and rooms with their roles, asking to join, Matrix links, ignoring, reporting and muting; who ended a chat and why; attachments: pictures, videos, sound, voice messages and files, loaded on demand, stored in the vault, sent through the same queue as texts, with pictures cleaned before sending. The conversation shows only their names. Previews of videos are not made yet. The conversation shows the newest text of an edited message, but does not mark it yet. Stickers, polls and calls of other apps show only that they are there. Missing: sign-in through the browser | Daily use on iPhone, Mac and Linux: open. Comparing pictures with another app such as Element: open. Waits for signing: Touch ID, Face ID and Keychain. An unsigned Mac build is complete with the passphrase alone. The signed one needs a provisioning profile and the entitlement `keychain-access-groups` |
| 1b Full chat | Not started | One check against Element: open |
| 2 Bridges | Not started | One run with real accounts for each service: open |
| 3a Mail | Not started | Two weeks with one real account: open |
| 3b PGP and watcher | Not started | Locked iPhone, waits for signing: open |
| 4 Fusion | Not started | None needed |
| 5 Public beta | Not started | Signing keys for the package repositories: open. Waits for signing: push on a locked iPhone, TestFlight, notarized Mac download |
| 6 Release 0.1.0 | Not started | Approval of the release notes: open |

The website is built and tested in `site/`: home, imprint, privacy and the page for wrong addresses, in German and English. It is not public. It goes live with the first beta, once the maintainer sets the repository variable `SITE_LIVE`. Section 8 of the plan lists the texts to change before that.
