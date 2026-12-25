// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the room of a sticker comes from what is said about it', () {
    Size of(double w, double h, {double widest = 160}) =>
        AppSticker.roomFor(Size(w, h), widest: widest);
    expect(of(512, 512), const Size(160, 160));
    expect(of(512, 256), const Size(160, 80));
    expect(of(256, 512), const Size(80, 160));
    // Never larger than it is, but large enough for a finger.
    expect(of(100, 60), const Size(100, 60));
    expect(of(8, 8), const Size(44, 44));
    expect(of(9000, 1), const Size(160, 44));
    expect(of(1, 9000), const Size(44, 160));
    // There is not always so much.
    expect(of(512, 512, widest: 120), const Size(120, 120));
    expect(of(512, 512, widest: 900), const Size(160, 160));
    for (final pixels in [null, Size.zero, const Size(0, 90)]) {
      expect(AppSticker.roomFor(pixels), const Size(160, 160));
    }
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    double scale = 1,
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFFFFFFFF),
      builder: (context, _) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: Directionality(
          textDirection: direction,
          child: AppTheme(child: Center(child: child)),
        ),
      ),
    ),
  );

  testWidgets('a sticker is a button only if a press does something', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var presses = 0;
    const size = Size(120, 80);
    await pump(tester, const AppSticker(size: size));
    expect(tester.getSize(find.byType(AppSticker)), size);
    expect(find.byType(AppPictureTag), findsNothing);
    expect(find.semantics.byAction(ui.SemanticsAction.tap), findsNothing);
    await pump(
      tester,
      AppSticker(
        size: size,
        isResting: true,
        label: 'Play',
        onPressed: () => presses++,
      ),
    );
    expect(tester.getSize(find.byType(AppSticker)), size);
    expect(find.byType(AppPictureTag), findsOneWidget);
    await tester.tap(find.byType(AppSticker));
    expect(
      tester.getSemantics(find.bySemanticsLabel('Play')),
      matchesSemantics(label: 'Play', isButton: true, hasTapAction: true),
    );
    expect(presses, 1);
    semantics.dispose();
  });

  testWidgets('the note in its place has a way out for a finger', (
    tester,
  ) async {
    var presses = 0;
    for (final direction in TextDirection.values) {
      await pump(
        tester,
        SizedBox(
          width: 200,
          child: AppStickerNote(
            icon: AppIcons.warning,
            title: 'Sticker: ${'W' * 200}',
            text: 'It could not be loaded.',
            action: 'Try again',
            onPressed: () => presses++,
          ),
        ),
        scale: 2,
        direction: direction,
      );
      expect(tester.takeException(), isNull);
      final button = find.ancestor(
        of: find.text('Try again'),
        matching: find.byType(AppPressable),
      );
      expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
      await tester.tap(button);
    }
    expect(presses, 2);
  });

  testWidgets('a bare bubble has no ground, only its quote has one', (
    tester,
  ) async {
    Iterable<Color> groundsAround(Type part) => tester
        .widgetList<DecoratedBox>(
          find.ancestor(
            of: find.byType(part),
            matching: find.descendant(
              of: find.byType(AppBubble),
              matching: find.byType(DecoratedBox),
            ),
          ),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.color)
        .nonNulls;
    for (final isMine in [true, false]) {
      for (final hasQuote in [true, false]) {
        await pump(
          tester,
          AppBubble(
            text: '',
            isMine: isMine,
            semanticLabel: 'Sticker',
            quote: hasQuote
                ? const AppQuote(sender: 'Ben', text: 'Which one?')
                : null,
            media: AppBubbleMedia(
              width: (_) => 160,
              isBare: true,
              builder: (_, _) => const AppSticker(size: Size(160, 160)),
            ),
          ),
        );
        final colors = AppTheme.of(tester.element(find.byType(AppBubble)))
            .colors;
        expect(groundsAround(AppSticker), isEmpty);
        if (hasQuote) expect(groundsAround(AppQuote), [colors.bubbleTheirs]);
      }
    }
  });
}
