// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What stands around the field, alone, behind one another and all at once, in
// the looks of screens_test.dart, which also says how to see the pictures.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/composer_bars.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';

void main() {
  setUpAll(loadPictureFont);
  for (final look in looks) {
    _screens(look);
  }
}

void _screens(Look look) {
  final german = look.locale.languageCode == 'de';
  String t(String en, String de) => german ? de : en;
  final isDesktop = look.size == desktop;

  testWidgets(
    'around the field ${look.name}',
    variant: TargetPlatformVariant.only(
      isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    ),
    (tester) async {
      DateTime at(int minutes) =>
          DateTime.now().subtract(Duration(minutes: minutes));
      final question = message(
        t(
          'Who brings the raclette? And does somebody have a second pan?',
          'Wer bringt das Raclette mit? Und hat jemand eine zweite Pfanne?',
        ),
        time: at(1),
      );
      final timeline = FakeTimeline([
        question,
        message(t('I am there at seven', 'Bin um sieben da'), time: at(3)),
        message(
          t(
            'The key is in the box beside the door, the code comes later',
            'Der Schlüssel liegt im Kasten neben der Tür, der Code kommt noch',
          ),
          sender: anna,
          time: at(9),
        ),
        message(t('Great', 'Super'), sender: mira, time: at(12)),
        for (var i = 0; i < 12; i++)
          message(
            t('And the list for the shopping', 'Und die Liste zum Einkaufen'),
            sender: i.isEven ? ben : anna,
            time: at(20 + 7 * i),
          ),
      ]);
      final app = await AppTester.create(tester);
      await app.createVault();
      final sound = app.sound = FakeSound(tester);
      final name = t('Harz in January', 'Harz im Januar');
      final other = t('Choir', 'Chor');
      app.account = FakeAccount(
        chats: [
          chat(
            'a',
            name: name,
            isDirect: false,
            people: ['Ben', 'Mira'],
            last: question,
          ),
          chat(
            'z',
            name: other,
            last: message('8', time: at(90)),
          ),
        ],
      )..timelines['a'] = timeline;
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      await app.unlock();
      await app.tap(find.text(name));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppTimelineView)),
      );
      final drafts = container.read(draftsProvider);
      final bars = container.read(openBarsProvider.notifier);
      var number = 0;
      Future<void> picture(String what) async {
        await app.settle();
        await app.picture('${++number}-$what-${look.name}');
      }

      await picture('none');
      const cannotRead = RecipientIssue(
        mira,
        RecipientProblem.noKeys,
        name: 'Mira',
      );
      const changed = RecipientIssue(
        ben,
        RecipientProblem.identityChanged,
        identity: 'k3Jd8sPq2mVx',
        name: 'Ben',
      );
      timeline.issues = const [cannotRead];
      await picture('people');
      timeline.issues = const [];
      drafts.reply('a', question.id, threadId: null);
      await picture('answer');
      final field = find.byType(EditableText).last;
      final text = t('I bring both', 'Ich bringe beides mit');
      drafts.onFailed('a', drafts.targetOf('a'), AccountFailure.unexpected);
      expect(drafts.failureOf('a'), isNull, reason: 'there is no text');
      await tester.enterText(field, text);
      drafts.onFailed('a', drafts.targetOf('a'), AccountFailure.unexpected);
      await picture('not-sent');
      await tester.enterText(field, '');
      drafts.clearTarget('a');
      await app.settle();
      await app.tap(
        find.bySemanticsLabel(
          t('Record a voice message', 'Sprachnachricht aufnehmen'),
        ),
      );
      await app.until(() => sound.microphone.isOn);
      sound.microphone.speak(const Duration(seconds: 27));
      await app.settle();
      isDesktop
          ? await app.tap(find.text(other))
          : await app.tap(find.bySemanticsLabel(t('Back', 'Zurück')));
      await app.until(
        () => find.textContaining('· 0:27').evaluate().isNotEmpty,
      );
      await app.tap(find.text(name));
      timeline.issues = const [cannotRead];
      await picture('recording');
      drafts.reply('a', question.id, threadId: null);
      await picture('several');
      timeline.issues = const [changed, cannotRead];
      await picture('warning');
      bars.open('a');
      await picture('open');
      if (isDesktop) return;
      bars.close('a');
      tester.view.viewInsets = FakeViewPadding(
        bottom: 280 * tester.view.devicePixelRatio,
      );
      await tester.enterText(
        find.byType(EditableText).last,
        t('Let me check that first', 'Das prüfe ich erst'),
      );
      await picture('keyboard');
      bars.open('a');
      await picture('keyboard-open');
      timeline.issues = const [cannotRead];
      bars.close('a');
      await tester.enterText(
        find.byType(EditableText).last,
        t('The raclette and the old pan', 'Das Raclette und die alte Pfanne'),
      );
      await picture('keyboard-answer');
      drafts.onFailed('a', drafts.targetOf('a'), AccountFailure.unexpected);
      await picture('keyboard-not-sent');
      expect(number, 12);
    },
  );
}
