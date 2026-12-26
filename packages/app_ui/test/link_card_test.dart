// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The card of a link: what stands on it is the word of the sender, but for the
// name of the site.
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double width = 320,
  double scale = 1,
  TextDirection direction = TextDirection.ltr,
  Brightness brightness = Brightness.light,
}) => tester.pumpWidget(
  MediaQuery(
    data: MediaQueryData(
      textScaler: TextScaler.linear(scale),
      platformBrightness: brightness,
    ),
    child: Directionality(
      textDirection: direction,
      child: AppTheme(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  ),
);

/// Every text on the screen, without the marks for icons.
List<String> _texts(WidgetTester tester) => [
  for (final text in tester.widgetList<RichText>(find.byType(RichText)))
    text.text.toPlainText(includePlaceholders: false),
];

void main() {
  testWidgets('the site stands first and in the strongest colour', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      for (final onAccent in [false, true]) {
        await _pump(
          tester,
          AppLinkCard(
            site: 'example.org',
            title: 'A garden',
            description: 'All year',
            onAccent: onAccent,
          ),
          brightness: brightness,
        );
        expect(_texts(tester), ['example.org', 'A garden', 'All year']);
        final colors = AppTheme.of(tester.element(find.byType(AppLinkCard)))
            .colors;
        final site = tester.renderObject<RenderBox>(
          find.byType(RichText).first,
        );
        expect(
          tester
              .widget<RichText>(find.byType(RichText).first)
              .text
              .style!
              .color,
          onAccent ? colors.onAccent : colors.text,
        );
        expect(site.size.height, greaterThan(0));
      }
    }
  });

  for (final direction in TextDirection.values) {
    testWidgets('a long site keeps its end, ${direction.name}', (tester) async {
      Future<String> site(String name, {double width = 320, double scale = 1}) {
        return _pump(
          tester,
          AppLinkCard(site: name, title: 'x'),
          width: width,
          scale: scale,
          direction: direction,
        ).then((_) => _texts(tester).first);
      }

      const long = 'bank.example.login.with-many-parts.evil.example:8443';
      expect(await site('example.org'), 'example.org');
      expect(await site(long, width: 2000), long);
      final short = await site(long);
      expect(short, startsWith('…'));
      expect(short, endsWith('.evil.example:8443'));
      // Never within a part.
      expect(long, endsWith('.${short.substring(1)}'));
      // Where even that has no room, it takes more lines and loses nothing.
      final least = await site('${'a' * 63}.${'b' * 63}.example', scale: 2);
      expect(least, '${'a' * 63}.${'b' * 63}.example');
      final text = tester.widget<RichText>(find.byType(RichText).first);
      expect(text.maxLines, isNull);
      expect(text.textDirection, TextDirection.ltr);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('no picture is higher than the words may wait for', (
    tester,
  ) async {
    const picture = ColoredBox(
      key: ValueKey('picture'),
      color: Color(0xFF000000),
    );
    final cases = <(Size?, Size)>[
      (const Size(1200, 630), const Size(320, 168)),
      (const Size(50000, 400), const Size(320, 80)),
      (const Size(600, 400), const Size(320, 168)),
      (const Size(400, 400), const Size.square(64)),
      (const Size(400, 50000), const Size.square(64)),
      (const Size(16, 9), const Size.square(64)),
      (const Size(1, 1), const Size.square(64)),
      (Size.zero, const Size.square(64)),
      (null, const Size.square(64)),
    ];
    for (final (claimed, shown) in cases) {
      await _pump(
        tester,
        AppLinkCard(
          site: 'example.org',
          title: 'A garden',
          picture: picture,
          pictureSize: claimed,
        ),
      );
      final size = tester.getSize(find.byKey(const ValueKey('picture')));
      expect(size.width, shown.width, reason: '$claimed');
      expect(size.height, closeTo(shown.height, 1), reason: '$claimed');
    }
  });

  testWidgets('a bubble with one is wide enough, and never too wide', (
    tester,
  ) async {
    Future<double> bubble(String text, {double width = 800}) async {
      await _pump(
        tester,
        AppBubble(
          text: text,
          isMine: false,
          semanticLabel: text,
          card: const AppLinkCard(site: 'example.org', title: 'A garden'),
        ),
        width: width,
      );
      expect(tester.takeException(), isNull);
      return tester.getSize(find.byType(AppBubbleLook)).width;
    }

    expect(await bubble('Hi'), closeTo(312, 1));
    expect(await bubble('word ' * 40), greaterThan(400));
    expect(await bubble('Hi', width: 360), lessThan(290));
    expect(find.byType(AppLinkCard), findsOneWidget);
  });

  testWidgets('signs that pile up stay in their line', (tester) async {
    await _pump(
      tester,
      AppLinkCard(site: 'example.org', title: 'Z${'\u0351' * 90}algo'),
    );
    expect(
      find.ancestor(
        of: find.textContaining('algo'),
        matching: find.byType(ClipRect),
      ),
      findsWidgets,
    );
  });
}
