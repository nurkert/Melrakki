// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Everything the app ever writes to the console: codes without details.
enum AppEvent { startFailed, accountNotOpened, interfaceError, uncaughtError }

void reportEvent(AppEvent event) => Zone.root.print('event: ${event.name}');

/// Runs [main] so that nothing it prints or throws reaches the console.
///
/// Exceptions of the database carry the values of a statement, those of the
/// SDK tokens and messages, and Flutter's reports the texts on the screen. All
/// of them end here, also in debug builds.
void runQuietly(void Function() main) => runZonedGuarded(
  () {
    WidgetsFlutterBinding.ensureInitialized();
    silenceErrors();
    main();
  },
  (_, _) => reportEvent(AppEvent.uncaughtError),
  zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}),
);

/// Replaces every way in which Flutter reports an error.
void silenceErrors() {
  debugPrint = (_, {wrapWidth}) {};
  FlutterError.onError = (_) => reportEvent(AppEvent.interfaceError);
  PlatformDispatcher.instance.onError = (_, _) {
    reportEvent(AppEvent.uncaughtError);
    return true;
  };
  // In debug builds the usual one shows the text of the exception.
  ErrorWidget.builder = (_) => const SizedBox();
}
