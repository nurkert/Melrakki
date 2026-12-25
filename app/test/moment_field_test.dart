// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The field for day and time in the words of both languages, in a dialog as it
// will be used. screens_test.dart says how to see the pictures.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/shared/moment_field.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// Berlin in the winter of 2026 and the summer after it.
final _berlin = LocalZone(
  (time) =>
      Duration(hours: time.isBefore(DateTime.utc(2027, 3, 28, 1)) ? 1 : 2),
);

class _Page extends StatefulWidget {
  const _Page({required this.now, this.value, this.zone});

  final DateTime Function() now;
  final DateTime? value;
  final LocalZone? zone;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late DateTime? value = widget.value;

  @override
  Widget build(BuildContext context) => MomentField(
    value: value,
    onChanged: (time) => setState(() => value = time),
    now: widget.now,
    least: const Duration(minutes: 1),
    most: const Duration(days: 93),
    limit: AppLocalizations.of(context).localeName == 'de'
        ? 'Der Server hebt Nachrichten höchstens 93 Tage auf.'
        : 'The server keeps messages for at most 93 days.',
    zone: widget.zone ?? _berlin,
  );
}

void main() {
  setUpAll(loadPictureFont);

  // Friday, 25 December 2026, 14:31 in Berlin.
  final start = DateTime.utc(2026, 12, 25, 13, 31, 20);
  DateTime berlin(CalendarDay day, int hour, [int minute = 0]) =>
      _berlin.find(day, (hour: hour, minute: minute)).time;

  Future<AppTester> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    Size size = desktop,
    double scale = 1,
    Brightness brightness = Brightness.light,
    DateTime? value,
    LocalZone? zone,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(chats: [chat('a', name: 'Ben Brandt')]);
    tester.platformDispatcher.localesTestValue = [
      if (locale.languageCode == 'de')
        const Locale('de', 'DE')
      else
        const Locale('en', 'US'),
    ];
    await app.start(
      locale: locale,
      size: size,
      textScale: scale,
      brightness: brightness,
    );
    await app.unlock();
    final german = locale.languageCode == 'de';
    showAppDialog<void>(
      tester.element(find.text('Ben Brandt').first),
      closeLabel: german ? 'Schließen' : 'Close',
      builder: (context) => AppDialog(
        title: german ? 'Andere Zeit' : 'Another time',
        closeLabel: german ? 'Schließen' : 'Close',
        child: _Page(now: () => start, value: value, zone: zone),
      ),
    ).ignore();
    await app.settle();
    return app;
  }

  final time = find.descendant(
    of: find.byType(MomentField),
    matching: find.byType(EditableText),
  );
  Future<void> type(AppTester app, String text) async {
    await app.tester.enterText(time, text);
    await app.settle();
  }

  for (final Look look in looks) {
    final german = look.locale.languageCode == 'de';
    testWidgets(
      'day and time ${look.name}',
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
      (tester) async {
        final app = await open(
          tester,
          locale: look.locale,
          size: look.size,
          scale: look.scale,
          brightness: look.brightness,
        );
        var number = 0;
        Future<void> picture(String what) async {
          await app.settle();
          // Large text or the keyboard makes it scroll.
          await app.picture(
            '${++number}-$what-${look.name}',
            isCut: look.scale > 1 || tester.view.viewInsets.bottom > 0,
          );
        }

        await picture('empty');
        final next = find.bySemanticsLabel(
          german ? 'Nächster Monat' : 'Next month',
        );
        final place = tester.getRect(next);
        await app.tap(
          find.bySemanticsLabel(
            RegExp(german ? '^Montag, 28. Dezember' : '^Monday, December 28'),
          ),
        );
        await type(app, '9');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await picture('chosen');
        await type(app, '9:');
        await picture('unreadable');
        await type(app, '9');
        await app.tap(
          find.bySemanticsLabel(
            RegExp(german ? '^Freitag, 25. Dezember' : '^Friday, December 25'),
          ),
        );
        await picture('too-early');
        for (var i = 0; i < 3; i++) {
          await app.tap(
            find.bySemanticsLabel(german ? 'Nächster Monat' : 'Next month'),
          );
        }
        await app.tap(
          find.bySemanticsLabel(
            RegExp(german ? '^Sonntag, 28. März' : '^Sunday, March 28'),
          ),
        );
        await type(app, '2:30');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await picture('missing-hour');
        expect(
          find.textContaining(german ? 'Daraus wird 03:30' : 'becomes 3:30'),
          findsOneWidget,
        );
        // After every warning, a note and the last month.
        expect(tester.getRect(next).size, place.size);
        if (look.scale == 1) expect(tester.getRect(next), place);
        if (look.size == desktop) {
          FocusManager.instance.primaryFocus!.unfocus();
          await app.settle();
          return;
        }
        tester.view.viewInsets = FakeViewPadding(
          bottom: 280 * tester.view.devicePixelRatio,
        );
        // Frames as a device draws them, not only every 100 ms.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        await picture('keyboard');
        // What it becomes can be read above the keyboard.
        expect(
          tester
              .getRect(find.textContaining(german ? 'Daraus' : 'becomes'))
              .bottom,
          lessThan(look.size.height - 280 - 20),
        );
      },
    );
  }

  testWidgets(
    'fits on the narrowest phone, with the largest text',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      for (final (scale, name) in [(1.3, '130'), (2.0, '200')]) {
        final app = await open(
          tester,
          size: const Size(320, 568),
          scale: scale,
          value: berlin(CalendarDay(2026, 12, 28), 21, 15),
        );
        await app.picture('narrow-$name-top', isCut: true);
        // The arrow stays under the finger, however long the month is called.
        final next = find.bySemanticsLabel('Next month');
        final place = tester.getRect(next);
        // Not by the app tester, which would scroll to it first.
        await tester.tap(next);
        await app.settle();
        expect(find.text('January 2027'), findsOneWidget);
        expect(tester.getRect(next), place);
        await tester.ensureVisible(time);
        await app.settle();
        await app.picture('narrow-$name', isCut: true);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets('is mirrored from right to left', (tester) async {
    for (final (name, size, platform) in [
      ('phone', phone, TargetPlatform.iOS),
      ('desktop', desktop, TargetPlatform.macOS),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final app = await open(tester, size: size);
      await app.showMirrored(
        Builder(
          builder: (context) => ColoredBox(
            color: AppTheme.of(context).colors.dialog,
            child: Center(
              child: SizedBox(
                width: 346,
                child: _Page(
                  now: () => start,
                  value: berlin(CalendarDay(2026, 12, 28), 21, 15),
                ),
              ),
            ),
          ),
        ),
      );
      final next = tester.getCenter(find.bySemanticsLabel('Next month'));
      final before = tester.getCenter(find.bySemanticsLabel('Previous month'));
      expect(next.dx, lessThan(before.dx));
      expect(
        tester.getCenter(find.text('PM')).dx,
        lessThan(tester.getCenter(time).dx),
      );
      await app.picture('mirrored-$name');
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('says each day in words, in both languages', (tester) async {
    for (final (locale, words) in [
      (
        const Locale('en'),
        [
          'Thursday, December 24, 2026, not possible',
          'Friday, December 25, 2026, today',
          'Monday, December 28, 2026',
        ],
      ),
      (
        const Locale('de'),
        [
          'Donnerstag, 24. Dezember 2026, nicht möglich',
          'Freitag, 25. Dezember 2026, heute',
          'Montag, 28. Dezember 2026',
        ],
      ),
    ]) {
      await open(
        tester,
        locale: locale,
        value: berlin(CalendarDay(2026, 12, 28), 21, 15),
      );
      for (final word in words) {
        expect(find.bySemanticsLabel(word), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a time that moves to the next day names the day', (
    tester,
  ) async {
    // As in Nuuk: on Saturday 23:00 becomes 0:00 on Sunday.
    final nuuk = LocalZone(
      (time) => Duration(
        hours: time.isBefore(DateTime.utc(2027, 3, 28, 1)) ? -2 : -1,
      ),
    );
    final app = await open(
      tester,
      locale: const Locale('de'),
      value: DateTime.utc(2027, 3, 27, 12),
      zone: nuuk,
    );
    await type(app, '23:30');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await app.settle();
    expect(
      find.text(
        '23:30 gibt es an diesem Tag nicht, weil die Uhr umgestellt wird. '
        'Daraus wird So., 28. März, 00:30.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('12 and 24 hours follow the language and the system', (
    tester,
  ) async {
    Future<String> shown(Locale locale, {bool is24 = false}) async {
      tester.platformDispatcher.alwaysUse24HourFormatTestValue = is24;
      await open(
        tester,
        locale: locale,
        value: berlin(CalendarDay(2026, 12, 28), 21, 15),
      );
      final text = tester.widget<EditableText>(time).controller.text;
      final hasHalves = find.text('PM').evaluate().isNotEmpty;
      await tester.pumpWidget(const SizedBox());
      return hasHalves ? '$text PM' : text;
    }

    expect(await shown(const Locale('en')), '9:15 PM');
    expect(await shown(const Locale('en'), is24: true), '21:15');
    expect(await shown(const Locale('de')), '21:15');
  });

  testWidgets('the week begins where people live', (tester) async {
    // Loads the habits of all regions.
    await open(tester);
    for (final (language, device, day) in [
      ('en', ['en_US'], DateTime.sunday),
      ('en', ['en_GB'], DateTime.monday),
      ('en', ['de_DE', 'en_US'], DateTime.sunday),
      ('de', ['de_DE'], DateTime.monday),
      ('de', ['de_AT'], DateTime.monday),
      // German in New York, and English in Paris and in Cairo.
      ('de', ['de_US'], DateTime.sunday),
      ('en', ['fr_FR'], DateTime.monday),
      ('en', ['ar_EG'], DateTime.saturday),
      ('en', ['en_PH'], DateTime.sunday),
      ('en', ['dv_MV'], DateTime.friday),
      ('en', ['en_DE'], DateTime.monday),
      ('en', <String>[], DateTime.sunday),
      ('de', ['de'], DateTime.monday),
    ]) {
      expect(
        firstWeekday(language, [
          for (final name in device)
            switch (name.split('_')) {
              [final code, final region] => Locale(code, region),
              final parts => Locale(parts.first),
            },
        ]),
        day,
        reason: '$language on $device',
      );
    }
  });
}
