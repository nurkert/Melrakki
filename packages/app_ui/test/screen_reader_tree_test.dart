// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Flutter for macOS and Windows gives up on the tree for screen readers, or
// crashes, after an update that does not fit it. See lib/testing.dart.
import 'dart:ui' as ui;

import 'package:app_ui/app_ui.dart';
import 'package:app_ui/testing.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final _tree = ScreenReaderTree();

final class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() => _tree.builder();
}

Widget _app(Widget child) => WidgetsApp(
  color: AppColors.light.accent,
  builder: (_, child) =>
      AppTheme(settings: const AppearanceSettings(), child: child!),
  pageRouteBuilder: <T>(route, builder) => PageRouteBuilder<T>(
    settings: route,
    pageBuilder: (context, _, _) => builder(context),
  ),
  home: Center(child: child),
);

Widget _button(String label) => AppIconButton(
  icon: AppIcon(AppIcons.clock),
  label: label,
  onPressed: () {},
);

void main() {
  _Binding();
  setUp(_tree.clear);

  Future<TestGesture> hover(WidgetTester tester, String label) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.bySemanticsLabel(label)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text(label), findsOneWidget, reason: 'the name is shown');
    return mouse;
  }

  group('A name under the pointer fits the tree', () {
    testWidgets('while it comes and goes', (tester) async {
      await tester.pumpWidget(
        _app(Row(children: [_button('One'), _button('Two')])),
      );
      final mouse = await hover(tester, 'One');
      await mouse.moveTo(tester.getCenter(find.bySemanticsLabel('Two')));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(_tree.refusals, isEmpty);
    });

    // They come with the pointer only and are never read, see AppBubble.
    testWidgets('beside a message', (tester) async {
      await tester.pumpWidget(
        _app(
          AppBubble(
            text: 'Words',
            isMine: false,
            semanticLabel: 'Words',
            tools: [_button('React'), _button('Reply')],
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(AppBubble)));
      await tester.pump();
      for (final tool in find.byType(AppIconButton).evaluate().toList()) {
        await mouse.moveTo(tester.getCenter(find.byWidget(tool.widget)));
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text((tool.widget as AppIconButton).label), findsOneWidget);
      }
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_tree.refusals, isEmpty);
    });

    for (final (name, around) in <(String, Widget Function(bool, Widget))>[
      ('covered', (on, child) => ExcludeSemantics(excluding: on, child: child)),
      ('faded', (on, child) => Opacity(opacity: on ? 0 : 1, child: child)),
      (
        'behind a dialog',
        (on, child) => Stack(
          children: [
            child,
            if (on) const BlockSemantics(child: Text('Dialog')),
          ],
        ),
      ),
    ]) {
      testWidgets('while its control is $name', (tester) async {
        final isOn = ValueNotifier(false);
        addTearDown(isOn.dispose);
        await tester.pumpWidget(
          _app(
            ValueListenableBuilder(
              valueListenable: isOn,
              builder: (_, on, child) => around(on, child!),
              child: _button('One'),
            ),
          ),
        );
        await hover(tester, 'One');
        isOn.value = true;
        await tester.pump();
        isOn.value = false;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_tree.refusals, isEmpty);
      });
    }

    testWidgets('in a row that is read as one', (tester) async {
      await tester.pumpWidget(
        _app(
          MergeSemantics(
            child: Row(
              children: [
                for (final text in ['One', 'Two'])
                  AppTooltip(text: text, child: Text('a $text')),
              ],
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      for (final text in ['a One', 'a Two']) {
        await mouse.moveTo(tester.getCenter(find.text(text)));
        await tester.pump(const Duration(seconds: 2));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_tree.refusals, isEmpty);
    });
  });

  test('knows what the desktop refuses', () {
    String? after(List<Map<int, List<int>>> updates) {
      _tree.clear();
      updates.forEach(_tree.apply);
      return _tree.refusals.firstOrNull;
    }

    const whole = {
      0: [1, 2],
      1: [3],
      2: <int>[],
      3: [4],
      4: <int>[],
    };
    expect(after([whole]), isNull);
    expect(
      after([
        whole,
        {2: []},
      ]),
      isNull,
    );
    expect(
      after([
        whole,
        {0: []},
      ]),
      'the root loses its last child',
    );
    expect(
      after([
        {
          3: [4],
          4: [],
        },
      ]),
      'the first update has no root',
    );
    expect(
      after([
        whole,
        {5: []},
      ]),
      'node 5 has no parent',
    );
    expect(
      after([
        whole,
        {
          2: [5],
        },
      ]),
      'node 5 is not sent',
    );
    expect(
      after([
        whole,
        {
          2: [0],
        },
      ]),
      'the root is a child of node 2',
    );
    // Moved with everything below it, and without.
    expect(
      after([
        whole,
        {
          1: [],
          2: [3],
          3: [4],
          4: [],
        },
      ]),
      isNull,
    );
    expect(
      after([
        whole,
        {
          1: [],
          2: [3],
          3: [4],
        },
      ]),
      'node 4 is not sent',
    );
    // What flutter/flutter#195448 repairs.
    expect(
      after([
        whole,
        {
          0: [2, 5],
          5: [1, 6],
          1: [3],
          3: [],
          6: [4],
          4: [],
        },
      ]),
      'node 4 leaves node 3, which moves with node 1',
    );
  });
}
