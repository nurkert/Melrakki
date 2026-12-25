// SPDX-License-Identifier: AGPL-3.0-or-later
// T5: pictures of the lines for a look by eye. Writes them to $PICTURES, or
// does nothing without it.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holding_prototype/lanes.dart';

const _ratios = [1.0, 1.25, 1.5, 2.0, 3.0];
const _size = Size(300, 610);
const _kinds = [
  ('3 / 1.5 / 2, distance 18', LineWidths(3, 1.5, 2), 18.0),
  ('3 / 1.5 / 2, distance 14', LineWidths(3, 1.5, 2), 14.0),
  ('4 / 2 / 3, distance 18', LineWidths(4, 2, 3), 18.0),
  ('4 / 2 / 3, distance 14', LineWidths(4, 2, 3), 14.0),
];

/// What the close-ups show: a fork, a start, and a bend across another lane.
const _part = Rect.fromLTWH(0, 60, 80, 150);

Future<ui.Image> _shot(
  WidgetTester tester,
  LineWidths widths,
  double gap,
  double ratio,
  Brightness look, {
  double shift = 0,
}) async {
  tester.view
    ..devicePixelRatio = ratio
    ..physicalSize = _size * ratio;
  final key = GlobalKey();
  final rows = [...threeLanes, ...singleLane];
  await tester.pumpWidget(
    WidgetsApp(
      key: UniqueKey(),
      color: AppColors.light.accent,
      builder: (_, _) => AppTheme(
        settings: AppearanceSettings(brightness: look),
        child: DefaultTextStyle.merge(
          style: const TextStyle(fontFamily: 'Picture'),
          child: RepaintBoundary(
            key: key,
            child: Builder(
              builder: (context) => ColoredBox(
                color: AppTheme.of(context).colors.background,
                child: AppTimelineView(
                  ids: [for (var i = rows.length; i > 0; i--) '$i'],
                  toNewestLabel: (_) => '',
                  bottomPadding: 10 + shift / ratio,
                  itemBuilder: (_, i) =>
                      LaneRowView(rows[rows.length - 1 - i], widths, gap),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() => box.toImage(pixelRatio: ratio)))!;
}

void _label(Canvas canvas, String text, Offset at, double size, Color color) {
  final paragraph =
      (ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'Picture'))
            ..pushStyle(ui.TextStyle(fontSize: size, color: color))
            ..addText(text))
          .build()
        ..layout(const ui.ParagraphConstraints(width: 2000));
  canvas.drawParagraph(paragraph, at);
}

Future<void> _save(
  WidgetTester tester,
  String name,
  Size size,
  Brightness look,
  void Function(Canvas canvas, Color ink) draw,
) async {
  final isDark = look == Brightness.dark;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawRect(
      Offset.zero & size,
      Paint()..color = Color(isDark ? 0xFF303034 : 0xFFD8D8DC),
    );
  draw(canvas, Color(isDark ? 0xFFFFFFFF : 0xFF000000));
  await tester.runAsync(() async {
    final image = await recorder.endRecording().toImage(
      size.width.ceil(),
      size.height.ceil(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${Platform.environment['PICTURES']}/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void _enlarged(Canvas canvas, ui.Image image, double ratio, Rect place) =>
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(
        (_part.left * ratio).roundToDouble(),
        (_part.top * ratio).roundToDouble(),
        (_part.width * ratio).roundToDouble(),
        (_part.height * ratio).roundToDouble(),
      ),
      place,
      Paint()..filterQuality = FilterQuality.none,
    );

void main() {
  final isOff = Platform.environment['PICTURES'] == null;

  setUpAll(() async {
    if (isOff) return;
    final font = File(
      Platform.environment['PICTURE_FONT'] ?? '/System/Library/Fonts/SFNS.ttf',
    ).readAsBytesSync();
    await (FontLoader(
      'Picture',
    )..addFont(Future.value(ByteData.sublistView(font)))).load();
  });

  for (final look in Brightness.values.reversed) {
    testWidgets('pictures ${look.name}', (tester) async {
      addTearDown(tester.view.reset);
      final shots = <double, List<ui.Image>>{};
      for (final ratio in _ratios) {
        shots[ratio] = [
          for (final (_, widths, gap) in _kinds)
            await _shot(tester, widths, gap, ratio, look),
        ];
        // One pixel of the picture is one pixel of the screen.
        final size = _size * ratio;
        await _save(
          tester,
          'lines-${ratio}x-${look.name}',
          Size(size.width * 4 + 50, size.height + 40 * ratio),
          look,
          (canvas, ink) {
            for (final (i, (label, _, _)) in _kinds.indexed) {
              final left = 10 + i * (size.width + 10);
              _label(
                canvas,
                '$label, at ${ratio}x',
                Offset(left, 10 * ratio),
                13 * ratio,
                ink,
              );
              canvas.drawImage(
                shots[ratio]![i],
                Offset(left, 40 * ratio - 10),
                Paint(),
              );
            }
          },
        );
      }
      const zoom = 4.0;
      final cell = _part.size * zoom;
      await _save(
        tester,
        'close-${look.name}',
        Size(4 * (cell.width + 20) + 90, 5 * (cell.height + 20) + 60),
        look,
        (canvas, ink) {
          for (final (i, (label, _, _)) in _kinds.indexed) {
            _label(
              canvas,
              label,
              Offset(90 + i * (cell.width + 20), 20),
              22,
              ink,
            );
          }
          for (final (row, ratio) in _ratios.indexed) {
            final top = 60 + row * (cell.height + 20);
            _label(canvas, '${ratio}x', Offset(12, top), 26, ink);
            for (final (i, image) in shots[ratio]!.indexed) {
              final at = Offset(90 + i * (cell.width + 20), top);
              _enlarged(canvas, image, ratio, at & cell);
            }
          }
        },
      );
      // While a chat scrolls, or rests between two pixels.
      final between = {
        for (final ratio in [1.0, 1.25, 1.5])
          for (final i in [0, 2])
            (ratio, i): await _shot(
              tester,
              _kinds[i].$2,
              _kinds[i].$3,
              ratio,
              look,
              shift: 0.5,
            ),
      };
      await _save(
        tester,
        'between-pixels-${look.name}',
        Size(4 * (cell.width + 20) + 90, 3 * (cell.height + 20) + 60),
        look,
        (canvas, ink) {
          for (final (row, ratio) in [1.0, 1.25, 1.5].indexed) {
            final top = 60 + row * (cell.height + 20);
            _label(canvas, '${ratio}x', Offset(12, top), 26, ink);
            for (final (k, i) in [0, 2].indexed) {
              for (final (j, image) in [
                shots[ratio]![i],
                between[(ratio, i)]!,
              ].indexed) {
                final at = Offset(90 + (2 * k + j) * (cell.width + 20), top);
                _enlarged(canvas, image, ratio, at & cell);
                if (row == 0) {
                  _label(
                    canvas,
                    '${['3 / 1.5 / 2', '4 / 2 / 3'][k]}, '
                    '${['on a pixel', 'half a pixel off'][j]}',
                    Offset(at.dx, 20),
                    20,
                    ink,
                  );
                }
              }
            }
          }
        },
      );
    }, skip: isOff);
  }

  test('widths in whole pixels', () {
    const thin = LineWidths(3, 1.5, 2), today = LineWidths(4, 2, 3);
    expect(
      [for (final ratio in _ratios) thin.on(ratio)],
      const [
        (selected: 3, other: 1, single: 2),
        (selected: 4, other: 1, single: 3),
        (selected: 5, other: 2, single: 3),
        (selected: 6, other: 3, single: 4),
        (selected: 9, other: 4, single: 6),
      ],
    );
    expect(today.on(1), (selected: 4, other: 2, single: 3));
  });
}
