# Prototypes 1 and 2: SQLCipher under the Matrix SDK, key slots

Stage 0 only; the app never imports this. Results: `docs/prototypes/01-sqlcipher.md` and `02-key-slots.md`.

Needs Dart 3.12.2 or newer (last run on 3.14.2), Docker and, because `sodium` compiles libsodium, a C toolchain with make. The marker test uses `sandbox-exec` and the system log and therefore runs only on macOS.

```sh
sh tool/build.sh                       # fetches vodozemac, compiles the test programs
sh tool/synapse.sh start               # throwaway server on 127.0.0.1:18801
dart test
sh tool/check_guard.sh                 # other SQLite builds are refused
dart run bin/sync_comparison.dart      # first sync, plain and encrypted
build/passphrase_timing/bundle/bin/passphrase_timing
sh tool/synapse.sh stop
```

All users, passwords and secrets are invented. Run `tool/build.sh` again after a change in `lib/` or `bin/`.
