# Prototype 3 and check C: trust and threads

Shows that `package:matrix` can run on a workplace device without backup or cross-signing secrets, and what the SDK does with threads. Results: `docs/prototypes/03-no-backup-secrets.md` and `docs/prototypes/C-threads.md`.

Needs Docker, Dart 3.12 or newer (last run on 3.14.2) and a Mac (the native library fetched is the macOS one).

```sh
cd prototypes/trust
dart pub get
tool/fetch_vodozemac.sh   # official build, pinned by checksum
tool/server.sh up         # throwaway Synapse on 127.0.0.1:28008
dart test -j 1            # about three minutes
tool/test_patched.sh      # the same with the corrected SDK file from patches/
TRUST_RESTARTS=200 dart test test/restart_loop_test.dart  # counts lost messages
tool/server.sh down       # removes container and volume
```

- `lib/guards.dart`: the barriers, for the workplace device and for the user's other devices
- `lib/secret_search.dart`: looks for the secrets in the opened database and in its files
- `TRUST_PORT` changes the port
