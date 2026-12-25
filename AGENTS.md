# Rules for agents and contributors

Melrakki Messenger is a Matrix messenger that brings bridged chats and email together. Flutter; iOS, macOS and Linux first, then Windows and Android. Progress is in `docs/STATUS.md`.

These rules apply to every change. If a request conflicts with one of them, say so before you change anything. If a rule itself is wrong, change it in the same pull request and give the reason.

## Read first

| Before you … | Read |
|---|---|
| build or change anything | the matching section of `docs/PLAN.md`; section 12 lists settled decisions |
| touch anything visible | `DESIGN.md` in full, and `docs/design/tokens.json` |
| touch encryption, login, storage, notifications or mail rendering | `docs/PLAN.md` section 6, and section 4 for mail |
| wonder what the product is | `PRODUCT.md` |

Do not reopen decisions in section 12 of the plan. A feature that is not in the plan needs the maintainer's approval first. Build stages in the order of section 10.

## Design

1. **Tokens only.** Colours, type sizes, radii, shadows and durations come from `docs/design/tokens.json`. Never write such a value into a screen or component. If one is missing, add a token with a light and a dark value.
2. **Shared components only.** Screens assemble components from `app_ui`. Build a missing component there, not in the screen. No Material, Cupertino or shadcn look.
3. **Every state.** Normal, pressed, keyboard focus, disabled, light, dark, 130 % text, reduced motion.
4. **Calm surfaces.** Content sits on solid surfaces. Glass is only for floating controls. No decorative gradients; the only fade is at a scroll edge.
5. **Colour has a meaning** (service, warning, selection) and is never the only cue.
6. **Lanes** follow the "Lanes" section in `DESIGN.md`: parallel columns, round corners, no slanted lines, no crossings.
7. **Motion explains something** or it goes. Every motion has a reduced version.
8. **Keyboard:** every command is in the action registry, so it can be found and rebound. Components never bind keys themselves.
9. **Text** goes into the translation files, English and German together. Layouts survive text that is 40 % longer.
10. **The logo** is used only from `brand/`, not redrawn or recoloured. Section banners in the README and main documents come from `tool/generate_headers.py`, which also prints their headings; never write either by hand.

After a visible change, look at it: desktop and phone width, light and dark. If the look changes on purpose, update `DESIGN.md`, `tokens.json` and the draft in the same pull request.

## Code

- **The product name is a setting.** It appears in `brand.yaml`, documentation and legal texts only. Never use it in folders, packages, classes, database names or permanent IDs. Packages are named by their job: `app_core`, `app_ui`, `app_mail`.
- Dependencies point inward to `app_core`.
- New source files start with `SPDX-License-Identifier: AGPL-3.0-or-later`. Dependencies must have a licence that fits; see section 9 of the plan.
- Tests come with the change. Never weaken or skip a test to make it pass.
- Everything in the repository is in English. Exceptions are translation files, the German sample content in the draft and the invented imprint for tests.

## Security

- **Never write cryptography yourself.** This covers encrypting, decrypting, signing, checking signatures and certificates, deriving and wrapping keys, hashing passwords, random numbers, key exchange and secure deletion. Use the libraries in the table "Trusted libraries" in section 6 of the plan, through their high-level functions.
- Do not combine primitives into a scheme of your own, copy cryptographic code into the repository, or fix a problem by switching off a check.
- If no listed library fits, stop and propose one with the criteria from that section. Adding or replacing one needs the maintainer's approval.
- The same goes for other risky parsers, such as mail, HTML, calendar files and images: use an established library. If one exists for a job, prefer it to code of our own.
- Encryption is on for every new chat, set while the room is created.
- Nothing decrypted, and no key or token, goes into logs, crash reports, notifications or unencrypted files.
- Mail, messages, links and bridge data are untrusted input.
- This repository is public. No secrets, personal data, real messages or private server names, also not in tests and screenshots.
- The imprint is fetched only while the official website is built. Never save or print its text or put it into a screenshot; tests use the invented pages in `site/tests/`.

## Checks

```sh
python3 tool/check_rules.py    # design rules, name, links, private data; seconds
sh tool/check_app.sh changed   # generated files, format, analysis, tests, coverage
sh tool/check_draft.sh         # clicks through the draft in Chrome; about a minute
(cd site && npm ci && npm test) # website: imprint rules, links, HTML, three browsers; about a minute
python3 tool/check_npm_age.py  # after a change to the website's packages
```

`sh tool/with_homeserver.sh sh tool/check_app.sh` adds the tests against a real Matrix server; it needs Docker. `sh tool/with_homeserver.sh sh tool/with_sign_in_server.sh sh tool/check_app.sh` also adds a server on which people sign in in the browser. Use it after changes in `app_matrix`; CI always does.

`sh tool/with_homeserver.sh sh tool/with_element.sh sh tool/check_element.sh` runs our client against Element Web; it also needs Node and Chrome. Use it after a change to what is sent to a chat or read from it; CI does so only on `main` and by hand.

While you work, `sh tool/check_app.sh changed` runs only what the changes since `main` can break, and `sh tool/check_app.sh app_core` one package. CI runs all parts side by side before a merge.

Run the first two before every commit, the second with `changed`, the third after any change in `docs/design/`, and the fourth after any change in `site/`, `tokens.json`, `brand/` or `brand.yaml`. The website tests need `npx playwright install` once. CI runs them on every pull request they concern, and builds every platform.

Generated files are never edited by hand: `tool/generate_tokens.py` writes the design tokens, `tool/generate_icons.py` the icons, `tool/generate_brand.py` the name and permanent IDs, `tool/generate_headers.py` the section banners. Add new rules to the script where a script can check them.

## Git

- One task, one branch, one worktree beside the repository. Never commit straight to `main`.
- Small commits with a clear English subject in the imperative.
- Open a pull request that says what changed and how it was checked. Merge once the checks pass, then remove the branch and worktree.
- Never force-push `main`. Releases, store uploads and repository settings need the maintainer's approval.
