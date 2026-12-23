# Design draft

Clickable draft of Melrakki with German sample content. `tokens.json` is the single source for all design values.

- Build: `python3 build.py <output folder>`
- Click tests: `sh tool/check_draft.sh` from the repository root. A single suite: copy `tests/` into the output folder, then `ST=tour node cdp.mjs`

## Window frame

The app has no title bar; `DESIGN.md` describes the frame. Its sizes are `winband`, `winmid`, `winctl`, `winicon`, `wincapw` and `wincaph` in `tokens.json`, its symbols `minimize`, `maximize`, `restore` and `leaveFullScreen` in `icons.json`. The draft does not show it yet.

## Website

`site/index.html` is the draft of the website, liked by the maintainer on 2026-12-23. Open it directly; it needs no build. All drawings are its own, not the title banner. The site built from it is in `site/` and is the version to change from now on; the draft stays as the reference for its look.

The site's own colours and text sizes are in the group `site` of `tokens.json`.
