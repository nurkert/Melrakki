// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Everything about notices, in the looks of screens_test.dart, which also says
// how to see the pictures.
import 'package:app/src/notices/system_notices.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks, sampleAccount;
import 'support/app_tester.dart';

void main() {
  setUpAll(loadPictureFont);
  for (final look in looks) {
    _pictures(look);
  }
}

void _pictures(Look look) {
  String t(String en, String de) => look.locale.languageCode == 'de' ? de : en;
  final platform = TargetPlatformVariant.only(
    look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
  );

  testWidgets('notices, ${look.name}', variant: platform, (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..account = sampleAccount()
      ..suspendsInBackground = look.size != desktop
      ..notices.allows = NoticePermission.open;
    await app.start(
      locale: look.locale,
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
    );
    await app.unlock();
    await app.picture('notices-ask-${look.name}');

    app.notices.answer = NoticePermission.refused;
    await app.press(t('Allow', 'Erlauben'));
    await app.tap(find.bySemanticsLabel(t('Account', 'Konto')));
    final row = find.widgetWithText(
      AppRow,
      t('Notifications', 'Benachrichtigungen'),
    );
    await tester.ensureVisible(row);
    await app.settle();
    await app.picture('notices-row-${look.name}');
    await app.tap(row);
    await app.picture('notices-refused-${look.name}');

    app.notices.allows = NoticePermission.granted;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await app.settle();
    await app.picture('notices-neutral-${look.name}');
    final full = find.text(t('With name and text', 'Mit Name und Text'));
    await app.tap(full.last);
    await tester.ensureVisible(find.byType(AppNotice).last);
    await app.settle();
    await app.picture('notices-full-${look.name}');
  });
}
