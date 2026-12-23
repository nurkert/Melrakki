# Prototype 7: mail rendering

Raw mail in, our own blocks out, shown with ordinary widgets. The result is in `docs/prototypes/07-mail-rendering.md`.

- `lib/mail_reader.dart`: MIME with `enough_mail`, on a worker isolate with a time limit
- `lib/sanitizer.dart`, `lib/links.dart`: HTML to blocks, link rules
- `lib/visibility.dart`: whether text can be seen. It rests on `lib/css.dart` (splits style sheets by the CSS syntax rules), `lib/selectors.dart`, `lib/cascade.dart` (every value that may be in force), `lib/values.dart` and `lib/colors.dart`
- `lib/lines.dart`, `lib/mail_view.dart`: blocks to small pieces, pieces to widgets
- `test/corpus/`: the invented mails; `probes.dart` holds short attempts, each with one way to hide text or to look like it; `attacks.dart` holds what reviewers tried, sorted by what comes of it, **including what still goes wrong**
- `test/attacks_test.dart`: holds the outcome of every probe in `attacks.dart`. That it passes does not mean that the outcomes are right
- `test/browser_test.dart`: draws every mail and probe with a marked text, hidden or not, in headless Chrome and compares. Chrome gets no network: its proxy is a socket of the test that answers nothing

```sh
flutter test
```

The browser test looks for Chrome in the usual places or in `CHROME` and is skipped, visibly, without one. `DETAILS=1` prints the difference for each mail.

Measuring on macOS (the platform folder is generated and not committed; Xcode 27 needs the higher target):

```sh
flutter create --no-pub --platforms=macos --project-name mail_prototype . && git checkout README.md pubspec.lock && rm test/widget_test.dart
flutter pub get --enforce-lockfile
sed -i '' 's/DEPLOYMENT_TARGET = 10.15/DEPLOYMENT_TARGET = 12.0/' macos/Runner.xcodeproj/project.pbxproj
flutter build macos --profile
open -n -W --stdout bench.log build/macos/Build/Products/Profile/mail_prototype.app --args -NSAppSleepDisabled YES
```

Without `--no-pub`, `flutter create` moves the packages to newer versions.

Start it with `open` and leave the window uncovered: started from a shell, it may get no frames. The program then ends with `BENCH invalid` instead of numbers.

The table shows four times while a mail is read. *Longest pause* comes from messages the interface isolate sends to itself without end, *longest answer* from questions of another isolate: both show how long the isolate was blocked. *Latest timer* is how late a timer of 1 ms was called; macOS delays timers also when the isolate is free, so it is only there for comparison. *Longest build* is the longest frame build while scrolling.
