# Design draft

Clickable draft of Melrakki with German sample content. `tokens.json` is the single source for all design values.

- Build: `python3 build.py <output folder>`
- Click tests: `sh tool/check_draft.sh` from the repository root. A single suite: copy `tests/` into the output folder, then `ST=tour node cdp.mjs`

## Connecting a service

`services.js`, `services.css` and `services-text.js` (German and English) are an addition of their own; the rest of the draft only loads them. The bridge is simulated. Nothing is sent, and the two codes to scan hold an invented address.

Open it with a hash; reload after changing it:

- `fluss.html#dienste` starts with nothing connected; `#dienste-qr`, `#dienste-expired` and so on show one state. The names are in `ST` in `services.js`.
- Add `+bar` for a bar that jumps between states and plays the answers of the service, `+en` for English, `+dark`, `+big` for 130 % text, `+calm` for reduced motion.
- To see refusals: the code `00000` and the password `falsch` are wrong, a password that begins with `help` or another command is not sent. The address `@steambot:heim.example` shows a service Melrakki does not know.

## Pictures in large

`pictures.js` opens a picture of the album in the chat "Harz im Januar". `fluss.html#gruppe` starts there. Zoom and the preview before sending are only in the app.

## Link previews

The chat with Jonas Weber holds a link with the preview of its sender. The question before a link opens, the small form beside a square picture and the two switches are only in the app.

## Voice messages

`voice.js` and `voice.css`: `fluss.html` starts in a chat with one. It plays silently, goes on with a bar below the list when another chat is opened, and the microphone in the field shows a simulated recording. One that was left waits above the field. Holding, sliding, the limit in time and films are only in the app.

## Around the field

`bars.js` and `bars.css`: of what stands above the field one bar is shown, and "+2" opens the others. `fluss.html#hinweise` starts with a new identity, an answer and somebody who cannot read along; a recording that was left joins them. The bars that become one line on a small phone are only in the app.

## Window frame

The app has no title bar; `DESIGN.md` describes the frame. Its sizes are `winband`, `winmid`, `winctl`, `winicon`, `wincapw` and `wincaph` in `tokens.json`, its symbols `minimize`, `maximize`, `restore` and `leaveFullScreen` in `icons.json`. The draft does not show it yet.

## Workplace device

Choosing chats and taking them out is only in the app, like the first start and the account page around it. `DESIGN.md` describes it.

## Website

`site/index.html` is the draft of the website, liked by the maintainer on 2026-12-23. Open it directly; it needs no build. All drawings are its own, not the title banner. The site built from it is in `site/` and is the version to change from now on; the draft stays as the reference for its look.

The site's own colours and text sizes are in the group `site` of `tokens.json`.
