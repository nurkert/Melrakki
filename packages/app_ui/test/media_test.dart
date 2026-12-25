// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The rooms of pictures, the parts around them, and one in large.
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the room of a picture comes from what is said about it', () {
    Size of(double w, double h, {double widest = 300, bool text = false}) =>
        AppPictureRoom.of(Size(w, h), widest: widest, hasText: text);
    expect(of(3000, 2000), const Size(300, 200));
    expect(of(1000, 2000), const Size(190, 380));
    // Never larger than it is, but large enough for a finger.
    expect(of(200, 150), const Size(200, 150));
    expect(of(10, 10), const Size(132, 96));
    // Very long and very wide ones are cut.
    expect(of(100, 9000), const Size(132, 380));
    expect(of(9000, 100), const Size(300, 96));
    expect(AppPictureRoom.isCut(const Size(100, 9000), of(100, 9000)), isTrue);
    expect(AppPictureRoom.isCut(const Size(3000, 2000), of(3, 2)), isFalse);
    expect(AppPictureRoom.isCut(const Size(10, 10), of(10, 10)), isFalse);
    // A caption gets a line that can be read, also in a narrow window.
    expect(of(1000, 2000, text: true).width, 240);
    expect(of(1000, 2000, text: true, widest: 200).width, 200);
    // Nobody said it, or it is nonsense.
    for (final pixels in [null, Size.zero]) {
      expect(AppPictureRoom.of(pixels, widest: 300), const Size(280, 210));
    }
  });

  test('an album fills its width in the order of reading', () {
    for (var count = 1; count <= 10; count++) {
      for (final form in [
        null,
        const Size(300, 200),
        const Size(200, 300),
        const Size(9000, 10),
      ]) {
        final AppAlbumPlaces(:places, :size) = AppAlbumPlaces.of(
          List.filled(count, form),
          width: 290,
        );
        expect(places, hasLength(count));
        expect(size.width, 290);
        for (final (i, place) in places.indexed) {
          expect(place.width, greaterThan(60), reason: '$count of $form');
          expect(place.height, greaterThanOrEqualTo(84));
          expect(place.right, lessThan(290.01));
          expect(place.bottom, lessThan(size.height + 0.01));
          if (i == 0) continue;
          final last = places[i - 1];
          expect(place.overlaps(last), isFalse);
          expect(place.top >= last.top, isTrue);
          // Either beside the last one or at the beginning of the next row.
          expect(
            place.top == last.top ? place.left > last.left : place.left == 0,
            isTrue,
          );
        }
      }
    }
  });

  late ui.Image image;
  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawPaint(Paint()..color = const Color(0xFF336699));
    image = await recorder.endRecording().toImage(60, 40);
  });
  tearDownAll(() => image.dispose());

  // The page keeps what it was built with, so it listens instead.
  final shown = ValueNotifier<Widget>(const SizedBox());

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    bool reduceMotion = false,
    double textScale = 1,
  }) async {
    shown.value = child;
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, navigator) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            child: AppTheme(child: navigator!),
          ),
        ),
        onGenerateRoute: (settings) => PageRouteBuilder(
          settings: settings,
          pageBuilder: (_, _, _) => ValueListenableBuilder(
            valueListenable: shown,
            builder: (_, child, _) => Center(child: child),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Widget framed({ui.Image? picture, ui.Image? colours}) => SizedBox(
    width: 200,
    height: 150,
    child: AppPicture(image: picture, colours: colours),
  );

  testWidgets('a picture fades in over its colours', (tester) async {
    await show(tester, framed(colours: image));
    expect(find.byType(RawImage), findsOneWidget);
    await show(tester, framed(colours: image, picture: image));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(RawImage), findsNWidgets(2));
    final fade = tester.widget<FadeTransition>(
      find.descendant(
        of: find.byType(AppPicture),
        matching: find.byType(FadeTransition),
      ),
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    // What cannot be seen any more is not drawn.
    expect(find.byType(RawImage), findsOneWidget);
  });

  testWidgets('a picture does not fade with reduced motion', (tester) async {
    await show(tester, framed(colours: image), reduceMotion: true);
    await show(
      tester,
      framed(colours: image, picture: image),
      reduceMotion: true,
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(RawImage), findsOneWidget);
  });

  testWidgets('a long name keeps its beginning and its end', (tester) async {
    const name =
        'Minutes of the very long meeting about the invented bridge.docx';
    final semantics = tester.ensureSemantics();
    for (final scale in [1.0, 1.3]) {
      await show(
        tester,
        SizedBox(
          width: 290,
          child: AppFileRow(
            icon: AppIcons.file,
            name: name,
            text: 'DOCX · 2 MB',
            warning: 'File came unencrypted',
          ),
        ),
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      final shown = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(AppFileName),
              matching: find.byType(Text),
            ),
          )
          .single
          .data!;
      expect(shown, startsWith('Minut'));
      expect(shown, endsWith('bridge.docx'));
      expect(shown, contains('…'));
      expect(find.bySemanticsLabel(RegExp(RegExp.escape(name))), findsOne);
    }
    semantics.dispose();
  });

  group('in large', () {
    late List<String> calls;
    late AppViewerController controller;
    setUp(() {
      calls = [];
      controller = AppViewerController();
    });

    AppViewerPicture picture(String id, {Size pixels = const Size(600, 400)}) =>
        AppViewerPicture(
          id: id,
          pixels: pixels,
          builder: (_) =>
              ColoredBox(key: ValueKey(id), color: const Color(0xFF336699)),
        );

    Future<void> openViewer(
      WidgetTester tester, {
      Size pixels = const Size(600, 400),
      bool reduceMotion = false,
      Rect? place = const Rect.fromLTWH(20, 30, 90, 60),
      Widget? status,
    }) async {
      await show(
        tester,
        Builder(
          builder: (context) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => showAppViewer(
              context,
              builder: (_) => AppViewer(
                current: picture('b', pixels: pixels),
                older: picture('a'),
                newer: null,
                onMove: (by) => calls.add('move $by'),
                placeOf: (_) => place,
                controller: controller,
                title: 'Mira',
                status: status,
                closeLabel: 'Close',
                olderLabel: 'Older',
                newerLabel: 'Newer',
                actions: const [],
              ),
            ),
            child: const SizedBox(width: 100, height: 100),
          ),
        ),
        reduceMotion: reduceMotion,
      );
      await tester.tap(find.byType(GestureDetector).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
    }

    Rect rect(WidgetTester tester) => tester.getRect(
      find.byWidgetPredicate(
        (w) => w is ColoredBox && w.key == const ValueKey('b'),
      ),
    );

    testWidgets('begins at its place', (tester) async {
      await openViewer(tester);
      expect(rect(tester).center.dx, closeTo(65, 25));
      await tester.pumpAndSettle();
      expect(rect(tester).center.dx, closeTo(400, 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(rect(tester).center.dx, lessThan(380));
      await tester.pumpAndSettle();
      expect(find.byType(AppViewer), findsNothing);
    });

    testWidgets('does not fly with reduced motion', (tester) async {
      await openViewer(tester, reduceMotion: true);
      expect(rect(tester).center.dx, closeTo(400, 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AppViewer), findsNothing);
    });

    testWidgets('fades where there is no place any more', (tester) async {
      await openViewer(tester, place: null);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AppViewer), findsNothing);
    });

    testWidgets('keeps the point below two fingers', (tester) async {
      await openViewer(tester);
      await tester.pumpAndSettle();
      final before = rect(tester);
      const point = Offset(300, 250);
      final share = Offset(
        (point.dx - before.left) / before.width,
        (point.dy - before.top) / before.height,
      );
      final one = await tester.startGesture(point - const Offset(40, 0));
      final two = await tester.startGesture(point + const Offset(40, 0));
      for (var i = 0; i < 8; i++) {
        await one.moveBy(const Offset(-10, 0));
        await two.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final after = rect(tester);
      expect(after.width, greaterThan(before.width * 1.8));
      expect(after.left + share.dx * after.width, closeTo(point.dx, 40));
      await one.up();
      await two.up();
      await tester.pumpAndSettle();
      expect(rect(tester).width, greaterThan(before.width * 1.5));
      // Zoomed, a finger moves the picture and closes nothing.
      await tester.drag(find.byType(AppViewer), const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(find.byType(AppViewer), findsOneWidget);
      expect(calls, isEmpty);
      controller.zoomToFit();
      await tester.pumpAndSettle();
      expect(rect(tester), before);
    });

    testWidgets('a long page begins at its top', (tester) async {
      await openViewer(tester, pixels: const Size(400, 4000));
      await tester.pumpAndSettle();
      expect(rect(tester).top, greaterThanOrEqualTo(0));
      expect(rect(tester).height, greaterThan(1500));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(rect(tester).top, lessThan(0));
    });

    testWidgets('is moved by a finger that begins on what is said', (
      tester,
    ) async {
      await openViewer(
        tester,
        status: AppPictureProblem(
          text: 'It did not come',
          action: 'Again',
          onPressed: () => calls.add('again'),
        ),
      );
      await tester.pumpAndSettle();
      final said = find.text('It did not come');
      // Each counts only once it cannot be the first of two.
      await tester.tap(said);
      await tester.pumpAndSettle(kDoubleTapTimeout);
      expect(find.byType(AppViewer), findsOneWidget);
      await tester.tap(find.text('Again'));
      await tester.pumpAndSettle(kDoubleTapTimeout);
      expect(calls, ['again']);
      await tester.fling(said, const Offset(300, 0), 900);
      await tester.pumpAndSettle();
      expect(calls, ['again', 'move -1']);
      await tester.fling(said, const Offset(0, 300), 900);
      await tester.pumpAndSettle();
      expect(find.byType(AppViewer), findsNothing);
    });

    testWidgets('goes on by the arrow at the edge of a zoomed one', (
      tester,
    ) async {
      await openViewer(tester);
      await tester.pumpAndSettle();
      controller
        ..zoomIn()
        ..zoomIn();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      for (var i = 0; i < 12 && calls.isEmpty; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
      }
      expect(calls, ['move -1']);
    });

    testWidgets('turns only where there is another one', (tester) async {
      await openViewer(tester);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(calls, ['move -1']);
    });
  });

  testWidgets('the target says what happens, and takes no press', (
    tester,
  ) async {
    var presses = 0;
    Widget target({required bool isVisible}) => Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => presses++,
          ),
        ),
        Positioned.fill(
          child: AppDropTarget(
            isVisible: isVisible,
            text: 'Drop here',
            note: 'You see it first',
          ),
        ),
      ],
    );
    await show(tester, target(isVisible: false));
    expect(find.text('Drop here'), findsNothing);
    await show(tester, target(isVisible: true));
    await tester.pumpAndSettle();
    expect(find.text('Drop here'), findsOneWidget);
    await tester.tapAt(const Offset(400, 300));
    expect(presses, 1);
  });
}
