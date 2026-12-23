# Contributing

Thank you for helping. Please read [AGENTS.md](AGENTS.md) first; its rules apply to people and coding agents alike.

- Discuss features that are not in the [plan](docs/PLAN.md) in an issue before you build them.
- Run `python3 tool/check_rules.py` before every commit.
- **License:** you contribute under AGPL-3.0-or-later including the [App Store exception](APP_STORE_EXCEPTION.md).
- **Sign-off:** add one to every commit with `git commit -s`. It confirms the [Developer Certificate of Origin](https://developercertificate.org/) and the license terms above.

## Building

**Use invented accounts in debug builds.** Their development tools keep what was on the screen in memory, also after the app has locked. Do not pass debug builds on; use `flutter build` with `--release`.

Linux, Windows and Android builds compile the Matrix encryption library, so they need [rustup](https://rustup.rs); its `cargo` and `rustc` have to come before any other on the `PATH`, such as Homebrew's. Without that, `flutter build apk` says that a target "may not be installed". Mac and iPhone builds download the library and check it.

To try the whole app against a throwaway server (needs Docker and a screen):

```sh
sh tool/with_homeserver.sh sh tool/test_real_app.sh
```

On a Mac this also reads the app as VoiceOver would, if the terminal is allowed to control the computer (System Settings, Privacy & Security, Accessibility). Otherwise it says that it did not.

To look at every screen without starting the app, run this in `app/`:

```sh
PICTURES=<folder> PICTURE_FONT=<file.ttf> PICTURE_KEY_FONT=<monospace.ttf> flutter test test/screens_test.dart
```
