// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Every phase of the app must leave a tree that Flutter for macOS and Windows
// can show to screen readers. See package:app_ui/testing.dart.
import 'dart:ui' as ui;

import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';

final _tree = ScreenReaderTree();

final class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() => _tree.builder();
}

void main() {
  _Binding();

  testWidgets('stays readable from the start to the lock', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.accountError = AccountFailure.startFailed;
    _tree.clear();
    await app.start();
    await app.unlock();
    expect(app.phase, isA<AccountNotOpened>());
    app.accountError = null;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    // Shows nothing at all.
    expect(app.phase, isA<Covered>());
    expect(find.byType(Text), findsNothing);
    await app.until(() => app.phase is Unlocked);
    await app.lock();
    expect(app.phase, isA<Locked>());
    expect(_tree.refusals, isEmpty);
  });
}
