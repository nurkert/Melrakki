# Prototype 12, sharing: times

How long one shared state takes to be packed, encrypted, opened and merged, on the interface and away from it. Result: `docs/prototypes/12-sharing.md`, S5. Nothing here is imported by the app.

```sh
sh ../../tool/fetch_vodozemac.sh
dart pub get
dart build cli --target bin/times.dart --output build
build/bundle/bin/times ../../packages/app_matrix/build/native/    # alone on the computer
```

The other questions are answered by tests that stay:

| Question | Test in `packages/app_matrix/test` |
|---|---|
| S1, S2, S3, volume of S5 | `integration/sharing_test.dart`, needs Synapse; `SHARING_ROUNDS=1000` for the numbers of the proof, `SHARING_PAUSE=real` for the pause of the app |
| S4 | `element/sharing_test.dart`, needs Synapse and Element Web |
| The two faults of the SDK | `sharing_sdk_test.dart` and `integration/sharing_test.dart` |
