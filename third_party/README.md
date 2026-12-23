# Third-party code with corrections

Copies of published packages that need a correction before their authors have released one. Never edit a copy by hand: change the patch and run `python3 tool/vendor.py --write`.

| Package | Why |
|---|---|
| `matrix` 20.0.0, AGPL-3.0-or-later, © Famedly GmbH | Three read functions of the database cache could replace newer values with older ones, so a message was missing after some restarts. Reported as [#2641](https://github.com/famedly/matrix-dart-sdk/issues/2641) |

`python3 tool/vendor.py` downloads the published archive, checks its SHA-256, applies the patch and compares every file with the copy here. CI runs it, so nothing else can be changed unnoticed. It also asks OSV for known vulnerabilities, because scanners skip local copies.

**When a correction is released upstream:** remove the copy and the patch, and depend on the published version. `packages/app_matrix/test/sdk_cache_test.dart` stays and shows whether it works.
