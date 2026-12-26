// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

double contrast(Color a, Color b) {
  final l = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (l[1] + 0.05) / (l[0] + 0.05);
}

void main() {
  test('initials work for every kind of name', () {
    const expected = {
      'Lena Brandt': 'LB',
      'Anna Maria von Berg': 'AB',
      'Harz': 'H',
      '  mira  ': 'M',
      '(Team) Garten': 'TG',
      '👩‍👩‍👧 Familie': '👩‍👩‍👧F',
      'Émile Zola': 'ÉZ',
      '': '?',
      '...': '?',
    };
    expected.forEach((name, initials) {
      expect(initialsOf(name), initials, reason: name);
    });
  });

  test('colours belong to the id and all of them are used', () {
    expect(
      avatarColorsFor('@a:example.org'),
      avatarColorsFor('@a:example.org'),
    );
    final random = Random(1);
    final used = {
      for (var i = 0; i < 200; i++)
        avatarColorsFor('@user${random.nextInt(1 << 30)}:example.org'),
    };
    expect(used, hasLength(AppAvatarColors.pairs.length));
  });

  for (final brightness in Brightness.values) {
    testWidgets('initials are readable in every colour, ${brightness.name}', (
      tester,
    ) async {
      final ids = <Object, String>{};
      for (var i = 0; ids.length < AppAvatarColors.pairs.length; i++) {
        ids.putIfAbsent(avatarColorsFor('$i'), () => '$i');
      }
      for (final id in ids.values) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(platformBrightness: brightness),
              child: AppTheme(
                child: AppAvatar(id: id, name: 'A B'),
              ),
            ),
          ),
        );
        final ground = tester.widget<ColoredBox>(
          find.descendant(
            of: find.byType(AppAvatar),
            matching: find.byType(ColoredBox),
          ),
        );
        final text = tester.widget<Text>(find.text('AB'));
        expect(
          contrast(ground.color, text.style!.color!),
          greaterThanOrEqualTo(4.5),
          reason: 'pair $id',
        );
      }
    });
  }

  test('what floats above messages is readable on its ground', () {
    for (final colors in [AppColors.light, AppColors.dark]) {
      for (final text in [colors.text, colors.textMuted, colors.warning]) {
        expect(contrast(text, colors.dialog), greaterThanOrEqualTo(4.5));
      }
    }
  });

  testWidgets('the title and the count lie on a solid ground', (tester) async {
    for (final child in [
      const AppTitlePill(
        avatar: SizedBox(),
        title: 'Harz',
        subtitle: 'not encrypted',
      ),
      AppCountButton(
        icon: AppIcons.pin,
        count: 2,
        label: 'P',
        onPressed: () {},
      ),
    ]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(),
            child: AppTheme(child: Center(child: child)),
          ),
        ),
      );
      final ground = tester.widget<AppGlass>(find.byType(AppGlass).first);
      expect(ground.isSolid, isTrue);
    }
  });

  testWidgets('a tile reads as one sentence and survives long text', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: AppTheme(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 280,
                child: AppConversationTile(
                  avatar: const AppAvatar(id: 'a', name: 'Lena'),
                  name: 'Lena mit einem ausgesprochen langen Namen',
                  preview: 'Eine Vorschau, die nie in eine Zeile passt, ' * 3,
                  time: '18:04',
                  unread: 1200,
                  unreadLabel: '1200 unread',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('999+'), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(AppConversationTile)).label,
      startsWith('Lena mit einem ausgesprochen langen Namen, 1200 unread, '),
    );
    semantics.dispose();
  });

  testWidgets('a long time leaves room for the name in large text', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: AppTheme(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 280,
                child: AppConversationTile(
                  avatar: const AppAvatar(id: 'a', name: 'Lena'),
                  name: 'Lena',
                  preview: 'See you',
                  time: '10:12 PM',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('Lena')).width, greaterThan(50));
  });

  testWidgets('all icons draw', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Wrap(
          children: [
            AppIcon(AppIcons.mail, size: 24),
            AppIcon(AppIcons.back, size: 24, mirrored: true),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a conversation without messages has a clean name', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    Future<void> show({String time = '', String? timeLabel}) =>
        tester.pumpWidget(
          WidgetsApp(
            color: AppColors.light.accent,
            builder: (_, _) => AppTheme(
              child: AppConversationTile(
                avatar: const AppAvatar(id: 'a', name: 'Lena'),
                name: 'Lena',
                preview: '',
                time: time,
                timeLabel: timeLabel,
                onPressed: () {},
              ),
            ),
          ),
        );
    await show();
    expect(find.bySemanticsLabel('Lena'), findsOneWidget);
    await show(time: 'Oct 30', timeLabel: 'October 30, 2029');
    expect(find.bySemanticsLabel(RegExp('October 30, 2029')), findsOneWidget);
    semantics.dispose();
  });
}
