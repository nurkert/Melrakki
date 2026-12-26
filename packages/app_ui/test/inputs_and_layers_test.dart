// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// With a navigator, which menus, tooltips and dialogs need.
Widget app(
  Widget child, {
  Key? key,
  AppearanceSettings settings = const AppearanceSettings(),
}) => WidgetsApp(
  key: key,
  color: AppColors.light.accent,
  localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
  builder: (_, child) => AppTheme(settings: settings, child: child!),
  pageRouteBuilder: <T>(route, builder) => PageRouteBuilder<T>(
    settings: route,
    pageBuilder: (context, _, _) => builder(context),
  ),
  home: Center(child: child),
);

void main() {
  testWidgets('a text that fits again is seen from its beginning', (
    tester,
  ) async {
    final text = TextEditingController(text: '');
    final focus = FocusNode();
    addTearDown(text.dispose);
    addTearDown(focus.dispose);
    Future<void> show(double width) => tester.pumpWidget(
      app(
        SizedBox(
          width: width,
          child: AppTextField(
            label: 'Coordinates',
            controller: text,
            focusNode: focus,
            autofocus: true,
          ),
        ),
      ),
    );
    await show(200);
    double moved() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(EditableText),
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .pixels;
    await tester.enterText(find.byType(EditableText), '52.51628, 13.37770');
    await tester.pumpAndSettle();
    expect(moved(), greaterThan(0));
    await show(500);
    await tester.pumpAndSettle();
    expect(moved(), 0);
  });

  testWidgets('Tab goes through all of a dialog before its actions', (
    tester,
  ) async {
    Widget button(String label) => AppButton(label: label, onPressed: () {});
    String? at() {
      final context = FocusManager.instance.primaryFocus?.context;
      final around = context?.findAncestorWidgetOfExactType<AppPressable>();
      return around?.label ??
          context?.findAncestorWidgetOfExactType<AppButton>()?.label;
    }

    Future<List<String?>> way({bool back = false, required int steps}) async {
      final result = <String?>[];
      for (var i = 0; i < steps; i++) {
        if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        result.add(at());
      }
      return result;
    }

    // One that fits, one that is much higher than the window, and a list.
    for (final (gap, isList) in [
      (10.0, false),
      (400.0, false),
      (150.0, true),
    ]) {
      final inside = [
        for (var i = 1; i <= 5; i++) ...[
          button('Part $i'),
          SizedBox(height: gap),
        ],
      ];
      await tester.pumpWidget(
        app(
          key: UniqueKey(),
          Builder(
            builder: (context) => AppButton(
              label: 'Open',
              onPressed: () => showAppDialog<void>(
                context,
                closeLabel: 'Close',
                builder: (_) => AppDialog(
                  title: 'Long',
                  closeLabel: 'Close',
                  isList: isList,
                  foot: button('Foot'),
                  actions: [button('Cancel'), button('Do it')],
                  child: isList
                      ? ListView(shrinkWrap: true, children: inside)
                      : Column(children: inside),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      const parts = ['Part 1', 'Part 2', 'Part 3', 'Part 4', 'Part 5'];
      const all = ['Close', ...parts, 'Foot', 'Cancel', 'Do it'];
      final first = await way(steps: 1);
      final rest = await way(steps: all.length);
      // It goes round, wherever it begins.
      final from = all.indexOf(first.single!);
      expect(
        [first.single, ...rest],
        [for (var i = 0; i <= all.length; i++) all[(from + i) % all.length]],
        reason: 'gap $gap, list $isList',
      );
      expect(await way(back: true, steps: all.length), [
        for (var i = 1; i <= all.length; i++) all[(from - i) % all.length],
      ], reason: 'back, gap $gap, list $isList');
      // What has the keyboard is to be seen.
      expect(tester.takeException(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a dialog that is held stays, and its foot does not scroll', (
    tester,
  ) async {
    final isHeld = ValueNotifier(true);
    addTearDown(isHeld.dispose);
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => AppButton(
            label: 'Open',
            onPressed: () => showAppDialog<void>(
              context,
              closeLabel: 'Close',
              builder: (_) => ValueListenableBuilder(
                valueListenable: isHeld,
                builder: (_, isHeld, _) => AppDialog(
                  title: 'On its way',
                  closeLabel: 'Close',
                  isHeld: isHeld,
                  foot: const Text('The foot'),
                  child: const SizedBox(height: 3000),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('The foot').hitTestable(), findsOneWidget);
    Future<void> tryAll() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(3, 3));
      await tester.pumpAndSettle();
    }

    await tryAll();
    await tester.tap(find.bySemanticsLabel('Close').last);
    await tester.pumpAndSettle();
    expect(find.text('The foot'), findsOneWidget);
    isHeld.value = false;
    await tester.pumpAndSettle();
    await tryAll();
    expect(find.text('The foot'), findsNothing);
  });

  late TextEditingController text;
  setUp(() => text = TextEditingController());
  tearDown(() => text.dispose());

  BoxDecoration frameOf(WidgetTester tester) =>
      tester
              .widget<AnimatedContainer>(
                find.descendant(
                  of: find.byType(AppFieldFrame),
                  matching: find.byType(AnimatedContainer),
                ),
              )
              .foregroundDecoration!
          as BoxDecoration;

  group('AppTextField', () {
    testWidgets('hides a secret until asked and never learns from it', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          AppTextField(
            label: 'Passphrase',
            controller: text,
            revealLabel: 'Show',
            concealLabel: 'Hide',
          ),
        ),
      );
      EditableText field() => tester.widget(find.byType(EditableText));
      expect(field().obscureText, isTrue);
      expect(field().autocorrect, isFalse);
      expect(field().enableSuggestions, isFalse);
      expect(field().enableIMEPersonalizedLearning, isFalse);
      await tester.tap(find.bySemanticsLabel('Show'));
      await tester.pump();
      expect(field().obscureText, isFalse);
      await tester.tap(find.bySemanticsLabel('Hide'));
      await tester.pump();
      expect(field().obscureText, isTrue);
    });

    testWidgets('shows focus and errors by more than colour', (tester) async {
      final semantics = tester.ensureSemantics();
      Widget field({String? error}) => app(
        AppTextField(
          label: 'Server',
          controller: text,
          hint: 'Such as example.org',
          error: error,
        ),
      );
      await tester.pumpWidget(field());
      expect(find.text('Such as example.org'), findsOneWidget);
      await tester.tap(find.byType(EditableText));
      await tester.pumpAndSettle();
      expect(frameOf(tester).border!.top.color, AppColors.light.accent);
      await tester.pumpWidget(field(error: 'Not found'));
      expect(find.text('Such as example.org'), findsNothing);
      expect(find.byType(AppIcon), findsOneWidget);
      expect(
        tester.getSemantics(find.text('Not found')),
        isSemantics(label: 'Not found', isLiveRegion: true),
      );
      expect(find.bySemanticsLabel('Server'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('takes no text while disabled', (tester) async {
      await tester.pumpWidget(
        app(AppTextField(label: 'Name', controller: text, enabled: false)),
      );
      await tester.tap(find.byType(EditableText), warnIfMissed: false);
      await tester.pump();
      expect(tester.testTextInput.hasAnyClients, isFalse);
    });
  });

  testWidgets('only the field with the keyboard has a ring', (tester) async {
    final other = TextEditingController();
    addTearDown(other.dispose);
    await tester.pumpWidget(
      app(
        Column(
          children: [
            AppTextField(
              label: 'First',
              controller: text,
              onSubmitted: (_) =>
                  FocusManager.instance.primaryFocus!.nextFocus(),
            ),
            AppTextField(label: 'Second', controller: other),
          ],
        ),
      ),
    );
    List<bool> rings() => [
      for (final box in tester.widgetList<AnimatedContainer>(
        find.descendant(
          of: find.byType(AppFieldFrame),
          matching: find.byType(AnimatedContainer),
        ),
      ))
        (box.foregroundDecoration! as BoxDecoration).border!.top.color ==
            AppColors.light.accent,
    ];
    await tester.tap(find.byType(EditableText).first);
    await tester.pumpAndSettle();
    expect(rings(), [true, false]);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(rings(), [false, true]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(rings(), [true, false]);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(rings(), [false, true]);
  });

  // macOS drops the label of a text field, so a named group holds it.
  testWidgets(
    'a field has a name for VoiceOver',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        app(
          AppSearchField(
            controller: text,
            label: 'Search',
            clearLabel: 'Clear',
            onChanged: (_) {},
          ),
        ),
      );
      final field = tester.getSemantics(find.byType(EditableText));
      expect(field.getSemanticsData().flagsCollection.isTextField, isTrue);
      var group = field.parent;
      while (group != null && group.label != 'Search') {
        group = group.parent;
      }
      expect(group, isNotNull);
      semantics.dispose();
    },
  );

  // Flutter for macOS crashes over a field that is off and changes its text.
  testWidgets(
    'a field that is off is plain text on macOS only',
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }),
    (tester) async {
      final semantics = tester.ensureSemantics();
      Future<SemanticsData> show({
        required bool enabled,
        bool obscure = false,
      }) async {
        await tester.pumpWidget(
          app(
            AppTextInput(
              controller: text,
              label: 'Name',
              enabled: enabled,
              obscure: obscure,
            ),
          ),
        );
        return tester
            .getSemantics(find.byType(EditableText))
            .getSemanticsData();
      }

      final isMac = defaultTargetPlatform == TargetPlatform.macOS;
      text.text = 'words';
      expect((await show(enabled: true)).flagsCollection.isTextField, isTrue);
      final off = await show(enabled: false);
      expect(off.flagsCollection.isTextField, !isMac);
      expect(off.label, 'Name');
      expect(off.value, 'words');
      final hidden = await show(enabled: false, obscure: true);
      expect(hidden.value, isNot(contains('words')));
      expect((await show(enabled: true)).flagsCollection.isTextField, isTrue);
      semantics.dispose();
    },
  );

  testWidgets('AppSplit keeps its place when the window changes', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    Future<void> width(double width) async {
      tester.view.physicalSize = Size(width, 600);
      await tester.pumpAndSettle();
    }

    await width(1000);
    await tester.pumpWidget(
      app(
        AppSplit(
          list: ListView(children: [for (var i = 0; i < 99; i++) Text('l$i')]),
          detail: ListView(
            key: const ValueKey('a'),
            children: [for (var i = 0; i < 99; i++) Text('d$i')],
          ),
          empty: const SizedBox(),
          onBack: null,
        ),
      ),
    );
    List<double> places() => [
      for (final list in tester.stateList<ScrollableState>(
        find.byType(Scrollable, skipOffstage: false),
      ))
        list.position.pixels,
    ];
    await tester.drag(find.byType(ListView).first, const Offset(0, -150));
    await tester.drag(find.byType(ListView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    final before = places();
    expect(before, everyElement(greaterThan(0)));
    await width(600);
    expect(places(), before);
    await width(1000);
    expect(places(), before);
  });

  testWidgets('each pane of AppSplit keeps clear of its own edge', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(900, 400)
      // A phone on its side.
      ..padding = const FakeViewPadding(left: 59, right: 59);
    for (final direction in TextDirection.values) {
      final padding = <String, EdgeInsets>{};
      Widget pane(String name) => Builder(
        key: ValueKey(name),
        builder: (context) {
          padding[name] = MediaQuery.paddingOf(context);
          return const SizedBox();
        },
      );
      await tester.pumpWidget(
        app(
          Directionality(
            textDirection: direction,
            child: AppSplit(
              list: pane('list'),
              detail: pane('detail'),
              empty: const SizedBox(),
              onBack: null,
            ),
          ),
        ),
      );
      final isLtr = direction == TextDirection.ltr;
      const left = EdgeInsets.only(left: 59);
      const right = EdgeInsets.only(right: 59);
      expect(padding['list'], isLtr ? left : right);
      expect(padding['detail'], isLtr ? right : left);
    }
  });

  testWidgets('a long note leaves an entry of AppPalette its title', (
    tester,
  ) async {
    const note =
        'with Maximiliane Alexandra von Hohenlohe-Langenburg (Hausverwaltung)';
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (width, scale) in [(1280.0, 1.0), (360.0, 1.3)]) {
      tester.view.physicalSize = Size(width, 800);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        app(
          key: ValueKey(width),
          Builder(
            builder: (context) => AppButton(
              label: 'Open',
              onPressed: () => showAppDialog<int>(
                context,
                closeLabel: 'Close',
                builder: (_) => AppPalette<int>(
                  texts: (
                    title: 'Commands',
                    field: 'Chat or command',
                    close: 'Close',
                    nothing: 'Nothing',
                    place: (label, place, count) => '$label, $place of $count',
                  ),
                  entriesFor: (_) => const [
                    AppPaletteEntry(
                      value: 1,
                      title: 'Cabin in the Harz',
                      leading: SizedBox(),
                      note: note,
                      shortcut: ['Ctrl', 'K'],
                      label: 'Cabin',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final title = tester.getSize(find.text('Cabin in the Harz')).width;
      expect(title, greaterThan(90), reason: '$width');
    }
  });

  testWidgets('AppLateSpinner only shows if it takes long', (tester) async {
    await tester.pumpWidget(app(const AppLateSpinner()));
    expect(tester.hasRunningAnimations, isFalse);
    expect(find.byType(AppSpinner), findsNothing);
    await tester.pump(AppDurations.late);
    expect(find.byType(AppSpinner), findsOneWidget);
  });

  testWidgets('AppMessageNote keeps a second line at its side', (tester) async {
    for (final atEnd in [true, false]) {
      await tester.pumpWidget(
        app(
          SizedBox(
            width: 220,
            child: AppMessageNote(
              text: 'Words that fill the first line',
              atEnd: atEnd,
              actions: [
                AppTextLink(label: 'One', onPressed: () {}),
                AppTextLink(label: 'Two', onPressed: () {}),
              ],
            ),
          ),
        ),
      );
      final note = tester.getRect(find.byType(AppMessageNote));
      final one = tester.getRect(find.widgetWithText(AppTextLink, 'One'));
      final two = tester.getRect(find.widgetWithText(AppTextLink, 'Two'));
      expect(one.top, greaterThan(note.top + 10));
      expect(two.top, one.top);
      expect(atEnd ? note.right - two.right : one.left - note.left, 10);
    }
  });

  group('AppBubble', () {
    testWidgets('opens links and its menu', (tester) async {
      final semantics = tester.ensureSemantics();
      final log = <String>[];
      await tester.pumpWidget(
        app(
          AppBubble(
            text: 'see a.example or b.example',
            isMine: false,
            links: [
              AppBubbleLink(4, 13, () => log.add('a')),
              AppBubbleLink(17, 26, () => log.add('b')),
            ],
            onMenu: (_) => log.add('menu'),
            menuHint: 'show more',
            semanticLabel: 'Ben: see',
          ),
        ),
      );
      await tester.tapOnText(find.textRange.ofSubstring('b.example'));
      await tester.tapOnText(find.textRange.ofSubstring('a.example'));
      expect(log, ['b', 'a']);
      log.clear();
      final place = tester.getCenter(find.byType(AppBubble));
      await tester.tapAt(place, buttons: kSecondaryButton);
      await tester.longPressAt(place);
      expect(log, ['menu', 'menu']);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Ben: see')),
        isSemantics(
          label: 'Ben: see',
          isFocusable: true,
          hasTapAction: true,
          onTapHint: 'show more',
        ),
      );
      semantics.dispose();
    });
  });

  testWidgets('AppSearchField clears itself', (tester) async {
    final searches = <String>[];
    await tester.pumpWidget(
      app(
        AppSearchField(
          controller: text,
          label: 'Search',
          clearLabel: 'Clear',
          trailing: const AppKeyCaps(['K']),
          onChanged: searches.add,
        ),
      ),
    );
    expect(find.byType(AppKeyCaps), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'ben');
    await tester.pump();
    expect(find.byType(AppKeyCaps), findsNothing);
    await tester.tap(find.bySemanticsLabel('Clear'));
    await tester.pump();
    expect(searches, ['ben', '']);
  });

  testWidgets('AppSwitchRow says whether it is on', (tester) async {
    final semantics = tester.ensureSemantics();
    var value = false;
    await tester.pumpWidget(
      app(
        StatefulBuilder(
          builder: (context, setState) => AppSwitchRow(
            label: 'Fingerprint',
            hint: 'More words',
            value: value,
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      ),
    );
    SemanticsFinder on(bool toggled) => find.semantics.byPredicate(
      (node) =>
          node.getSemanticsData().label.contains('Fingerprint') &&
          node.getSemanticsData().flagsCollection.isToggled.toBoolOrNull() ==
              toggled,
    );
    expect(on(false), findsOne);
    await tester.tap(find.byType(AppSwitchRow));
    await tester.pumpAndSettle();
    expect(on(true), findsOne);
    // With the keyboard.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(on(false), findsOne);
    semantics.dispose();
  });

  group('AppComposer', () {
    Future<List<String>> pump(
      WidgetTester tester, {
      bool canSend = true,
    }) async {
      final sent = <String>[];
      await tester.pumpWidget(
        app(
          AppComposer(
            controller: text,
            label: 'Message',
            sendLabel: 'Send',
            onSend: canSend ? () => sent.add(text.text) : null,
          ),
        ),
      );
      await tester.tap(find.byType(EditableText));
      await tester.pump();
      return sent;
    }

    testWidgets('sends with Enter, but never nothing', (tester) async {
      final sent = await pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      tester.testTextInput.enterText('hi');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Send'));
      expect(sent, ['hi', 'hi']);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(sent, hasLength(2), reason: 'Shift starts a new line');
    });

    testWidgets('leaves Enter to a word that is being composed', (
      tester,
    ) async {
      final sent = await pump(tester);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'にほ',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sent, isEmpty);
    });

    testWidgets('can be written in while sending is stopped', (tester) async {
      final sent = await pump(tester, canSend: false);
      tester.testTextInput.enterText('hi');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.tap(find.bySemanticsLabel('Send'), warnIfMissed: false);
      expect(sent, isEmpty);
      expect(text.text, 'hi');
    });

    testWidgets('grows with the text up to a limit', (tester) async {
      await pump(tester);
      final low = tester.getSize(find.byType(AppComposer)).height;
      tester.testTextInput.enterText('a\nb\nc');
      await tester.pump();
      final higher = tester.getSize(find.byType(AppComposer)).height;
      expect(higher, greaterThan(low));
      tester.testTextInput.enterText('a\n' * 40);
      await tester.pump();
      expect(tester.getSize(find.byType(AppComposer)).height, lessThan(200));
    });
  });

  testWidgets(
    'the text menu copies and pastes',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final copied = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') copied.add(call.arguments);
          if (call.method == 'Clipboard.hasStrings') return {'value': true};
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      text.text = 'words';
      await tester.pumpWidget(
        app(
          SizedBox(
            width: 300,
            child: AppTextInput(controller: text, label: 'Field'),
          ),
        ),
      );
      await tester.tapAt(
        tester.getTopLeft(find.byType(EditableText)) + const Offset(8, 8),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppTextMenu), findsOneWidget);
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(copied, [
        {'text': 'words'},
      ]);
      expect(find.byType(AppTextMenu), findsNothing);
    },
  );

  testWidgets('AppTooltip teaches name and shortcut', (tester) async {
    await tester.pumpWidget(
      app(
        AppIconButton(
          icon: AppIcon(AppIcons.lock),
          label: 'Lock',
          shortcut: const ['Alt', 'L'],
          onPressed: () {},
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(AppIconButton)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Lock'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Lock'), findsOneWidget);
    expect(find.text('L'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Lock'), findsNothing);
  });

  testWidgets(
    'AppTooltip does not name what comes up below a resting pointer',
    (tester) async {
      final isSecond = ValueNotifier(false);
      addTearDown(isSecond.dispose);
      await tester.pumpWidget(
        app(
          ValueListenableBuilder(
            valueListenable: isSecond,
            builder: (_, isSecond, _) => isSecond
                ? const AppTooltip(
                    key: Key('2'),
                    text: 'Two',
                    child: Text('ab'),
                  )
                : const AppTooltip(
                    key: Key('1'),
                    text: 'One',
                    child: Text('ab'),
                  ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('ab')));
      isSecond.value = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Two'), findsNothing);
      await mouse.moveBy(const Offset(1, 0));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Two'), findsOneWidget);
    },
  );

  testWidgets('AppTooltip leaves Escape to what needs it more', (tester) async {
    var escapes = 0;
    await tester.pumpWidget(
      app(
        AppOwnEscape(
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) escapes++;
              return KeyEventResult.handled;
            },
            child: const AppTooltip(text: 'One', child: Text('a')),
          ),
        ),
      ),
    );
    await tester.longPress(find.text('a'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('One'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
    expect(escapes, 1);
  });

  testWidgets('AppTooltip goes with a press, Escape, and its page', (
    tester,
  ) async {
    final isThere = ValueNotifier(true);
    final isAwake = ValueNotifier(true);
    addTearDown(isThere.dispose);
    addTearDown(isAwake.dispose);
    var escapes = 0;
    await tester.pumpWidget(
      app(
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () => escapes++,
          },
          child: Focus(
            autofocus: true,
            child: ListenableBuilder(
              listenable: Listenable.merge([isThere, isAwake]),
              builder: (_, _) => TickerMode(
                enabled: isAwake.value,
                child: Row(
                  children: [
                    if (isThere.value)
                      const AppTooltip(text: 'One', child: Text('a')),
                    const AppTooltip(text: 'Two', child: Text('b')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    Future<void> hover(String control, String name) async {
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await mouse.moveTo(tester.getCenter(find.text(control)));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text(name), findsOneWidget);
    }

    await hover('a', 'One');
    // The next one comes at once and alone.
    await mouse.moveTo(tester.getCenter(find.text('b')));
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
    expect(find.text('Two'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Two'), findsNothing);
    expect(escapes, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(escapes, 1);

    await hover('a', 'One');
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);

    await tester.longPress(find.text('a'));
    await tester.pumpAndSettle();
    expect(find.text('One'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(find.text('One'), findsNothing);

    await hover('a', 'One');
    isAwake.value = false;
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
    isAwake.value = true;
    await tester.pumpAndSettle();
    await hover('a', 'One');
    isThere.value = false;
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
  });

  group('AppDialog', () {
    Future<void> open(
      WidgetTester tester, {
      AppearanceSettings settings = const AppearanceSettings(),
      Widget child = const Text('Words'),
    }) async {
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => AppButton(
              label: 'Open',
              onPressed: () => showAppDialog<void>(
                context,
                closeLabel: 'Close',
                builder: (context) => AppDialog(
                  title: 'A question',
                  closeLabel: 'Close',
                  actions: [AppButton(label: 'Fine', onPressed: () {})],
                  child: child,
                ),
              ),
            ),
          ),
          settings: settings,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Words'), findsOneWidget);
    }

    testWidgets('closes by Esc, button and a click beside it', (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Words'), findsNothing);
      await open(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.byType(AppIconButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Words'), findsNothing);
      await open(tester);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Words'), findsNothing);
    });

    testWidgets('shows that it goes on, and nothing at the end', (
      tester,
    ) async {
      await open(
        tester,
        child: Column(
          children: [
            const Text('Words'),
            for (var i = 0; i < 99; i++) Text('line $i'),
          ],
        ),
      );
      final edge = tester.getRect(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.byType(AppScrollEdge),
        ),
      );
      final area = tester.getRect(find.byType(SingleChildScrollView));
      expect(edge.bottom, area.bottom);
      expect(edge.height, greaterThan(16));
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -9999),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('line 98')).bottom,
        lessThanOrEqualTo(edge.top),
      );
    });

    testWidgets('does without motion and glass if asked', (tester) async {
      await open(
        tester,
        settings: const AppearanceSettings(
          reduceMotion: true,
          reduceTransparency: true,
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  testWidgets('AppGlass turns solid without transparency', (tester) async {
    Widget glass({required bool reduced}) => app(
      const AppGlass(child: SizedBox(width: 90, height: 40)),
      settings: AppearanceSettings(reduceTransparency: reduced),
    );
    await tester.pumpWidget(glass(reduced: false));
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.pumpWidget(glass(reduced: true));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('AppSpinner stands still with reduced motion', (tester) async {
    await tester.pumpWidget(
      app(
        const AppSpinner(),
        settings: const AppearanceSettings(reduceMotion: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('AppKeySheet reads every group letter by letter', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      app(const AppKeySheet(text: 'AB1C-XYZ9', label: 'Recovery key')),
    );
    expect(find.bySemanticsLabel('1: A B 1 C'), findsOneWidget);
    expect(find.bySemanticsLabel('2: X Y Z 9'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('AppActions run only while they are there and possible', (
    tester,
  ) async {
    final registry = ActionRegistry();
    var locks = 0;
    Widget scope({required bool shows, bool possible = true}) => app(
      ActionScope(
        registry: registry,
        keymap: Keymap.defaults,
        child: shows
            ? AppActions(
                handlers: {AppAction.lock: possible ? () => locks++ : null},
                child: const SizedBox(),
              )
            : const SizedBox(),
      ),
    );
    await tester.pumpWidget(scope(shows: true));
    expect(registry.run(AppAction.lock), isTrue);
    await tester.pumpWidget(scope(shows: true, possible: false));
    expect(registry.run(AppAction.lock), isFalse);
    await tester.pumpWidget(scope(shows: false));
    expect(registry.canRun(AppAction.lock), isFalse);
    expect(locks, 1);
  });

  group('every state fits', () {
    final components = <String, WidgetBuilder>{
      for (final kind in AppButtonKind.values)
        for (final (state, enabled, busy) in [
          ('normal', true, false),
          ('disabled', false, false),
          ('busy', true, true),
        ])
          'button ${kind.name} $state': (_) => AppButton(
            label: 'Eine ziemlich lange Beschriftung für einen Knopf',
            kind: kind,
            busy: busy,
            onPressed: enabled ? () {} : null,
          ),
      'link': (_) => AppTextLink(label: 'Erneut senden', onPressed: () {}),
      'field': (_) => AppTextField(
        label: 'Wiederherstellungsschlüssel',
        controller: TextEditingController(),
        error: 'Das ist nicht der richtige Schlüssel. Vergleiche jede Gruppe.',
        revealLabel: 'Zeigen',
        concealLabel: 'Verbergen',
      ),
      'switch': (_) => AppSwitchRow(
        label: 'Mit Fingerabdruck oder Gesicht öffnen',
        hint: 'Das Passwort funktioniert weiterhin.',
        value: true,
        onChanged: (_) {},
      ),
      'composer': (_) => AppComposer(
        controller: TextEditingController(),
        label: 'Nachricht',
        sendLabel: 'Senden',
        onSend: () {},
      ),
      'notice': (_) => AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        title: 'Ein längerer Titel über mehrere Zeilen hinweg',
        text: 'Und ein erklärender Text dazu, der ebenfalls umbricht.',
        actions: [
          AppButton(label: 'Prüfen', onPressed: () {}),
          AppButton(label: 'Noch etwas anderes', onPressed: () {}),
        ],
      ),
      'title': (_) => const AppTitlePill(
        avatar: AppAvatar(id: 'a', name: 'Ein Name'),
        title: 'Ein Name, der viel länger ist als der Platz dafür',
        subtitle: 'Nicht verschlüsselt und auch das ist recht lang',
        warns: true,
      ),
      'bubbles': (_) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppDayLabel('Heute'),
          for (final mine in [true, false])
            for (final quiet in [true, false])
              AppBubble(
                text: 'EinSehrLangesWortOhneLeerzeichenDasNichtPasst' * 2,
                isMine: mine,
                isQuiet: quiet,
                isPending: mine,
                sender: 'Jemand mit einem langen Namen in der Gruppe',
                semanticLabel: 'Text',
                footer: AppMessageNote(
                  text: 'Nicht gesendet und mit weiteren Worten dahinter',
                  icon: AppIcons.warning,
                  warns: true,
                  actions: [AppTextLink(label: 'Erneut', onPressed: () {})],
                ),
              ),
        ],
      ),
      'message with everything': (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppNewLabel('Neue Nachrichten seit dem letzten Mal'),
          for (final mine in [true, false])
            AppBubble(
              text: 'Kurz',
              isMine: mine,
              quote: AppQuote(
                sender: 'Jemand mit einem sehr langen Namen in der Gruppe',
                text: 'EinSehrLangesWortOhneLeerzeichenDasNichtPasst' * 3,
                onAccent: mine,
                onPressed: () {},
              ),
              mark: 'bearbeitet, noch nicht gesendet',
              onMark: () {},
              onMenu: (_) {},
              onReply: () {},
              semanticLabel: 'Text',
              reactions: AppReactions(
                onDetails: () {},
                more: 4,
                moreLabel: '4 weitere',
                reactions: [
                  for (final (i, symbol) in ['👍', '❤️', 'xyz' * 20].indexed)
                    AppReaction(
                      symbol: symbol,
                      count: 1 + i * 80,
                      isMine: i == 1,
                      isPending: i == 0,
                      label: symbol,
                      onPressed: () {},
                    ),
                ],
              ),
              footer: AppReaders(
                people: [
                  for (var i = 0; i < 9; i++) (id: '$i', name: 'Person $i'),
                ],
                label: 'Gelesen',
                names: 'Gelesen',
                onPressed: () {},
              ),
            ),
        ],
      ),
      'reply bar': (_) => AppReplyBar(
        icon: AppIcons.reply,
        title: 'Antwort an jemanden mit einem sehr langen Namen',
        text: 'Und ein Text, der ebenfalls viel länger ist als der Platz',
        closeLabel: 'Schließen',
        onClose: () {},
      ),
      'reply bar on one line': (_) => AppReplyBar(
        icon: AppIcons.reply,
        title: 'Antwort an jemanden mit einem sehr langen Namen',
        text: 'Und ein Text, der ebenfalls viel länger ist als der Platz',
        closeLabel: 'Schließen',
        isTight: true,
        onPressed: () {},
        onClose: () {},
      ),
      'notice on one line': (_) => AppNoticeLine(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        isTight: true,
        text: 'Nicht alle können mitlesen, und das ist ein langer Text',
        onPressed: () {},
      ),
      'composer area': (_) => AppComposerArea(
        maxHeight: 300,
        isOpen: true,
        onToggle: (_) {},
        more: 'Noch 12',
        moreLabel: 'Noch 12',
        less: 'Weniger',
        bars: [
          for (final id in ['a', 'b', 'c'])
            AppComposerBar(
              id: id,
              name: id,
              build: (_, {required isTight}) => AppNoticeLine(
                icon: AppIcon(AppIcons.info),
                isTight: isTight,
                text: 'Nicht alle können mitlesen, und das ist lang',
                onPressed: () {},
              ),
            ),
        ],
        composer: AppNotice(icon: AppIcon(AppIcons.info), text: 'Text'),
      ),
      'day and time': (_) => AppDateTimeField(
        value: DateTime.utc(2027, 1, 15, 20),
        onChanged: (_) {},
        now: () => DateTime.utc(2027, 1, 15, 21),
        least: const Duration(minutes: 1),
        most: const Duration(days: 9),
        firstWeekday: DateTime.monday,
        limit: 'Später nimmt der Server nichts an, und das ist ein langer Text',
        zone: LocalZone((_) => Duration.zero),
        texts: (
          day: 'Tag',
          time: 'Uhrzeit',
          earlierMonth: 'Voriger Monat',
          laterMonth: 'Nächster Monat',
          month: (_) => 'Ein Monat mit einem sehr langen Namen 2027',
          weekday: (_) => 'Wochentag',
          spokenDay: (day, {required isPossible, required isToday}) => '$day',
          clock: (_) => '12:00',
          halves: (morning: 'vorm.', afternoon: 'nachm.'),
          unreadable: 'Gib eine Uhrzeit ein',
          tooEarly: (_) => 'Der früheste mögliche Zeitpunkt ist später',
          tooLate: (_) => '',
          skipped: (_, _, {required isNextDay}) => '',
          twice: (_) => '',
        ),
      ),
      'reply bar with trouble': (_) => AppReplyBar(
        icon: AppIcons.reply,
        title: 'Antwort an jemanden mit einem sehr langen Namen',
        text: 'Diese Nachricht ließ sich nicht laden, und das ist lang.',
        closeLabel: 'Schließen',
        onClose: () {},
        actions: [
          AppTextLink(label: 'Erneut versuchen', onPressed: () {}),
          AppTextLink(label: 'Ohne Bezug senden', onPressed: () {}),
        ],
      ),
      'toast': (_) => AppToast(
        text: 'Für alle gelöscht. Andere können eine Kopie behalten haben.',
        isBusy: true,
        actionLabel: 'Rückgängig',
        onAction: () {},
      ),
      'count': (_) => AppCountButton(
        icon: AppIcons.pin,
        count: 120,
        label: 'Angeheftet',
        onPressed: () {},
      ),
      'person': (_) => Column(
        children: [
          const AppSectionLabel('Reaktionen'),
          AppPersonRow(
            avatar: const AppAvatar(id: 'a', name: 'Ein Name', size: 32),
            title: 'Jemand mit einem sehr langen Namen in der Gruppe',
            text: 'EinSehrLangesWortOhneLeerzeichenDasNichtPasst' * 3,
            note: 'Gestern, 12:10',
            onPressed: () {},
            actions: [AppTextLink(label: 'Lösen', onPressed: () {})],
          ),
        ],
      ),
      'key': (_) => AppKeySheet(
        text: List.filled(13, 'WMWM').join('-'),
        label: 'Schlüssel',
      ),
      'title to press': (_) => AppTitlePill(
        avatar: const AppAvatar(id: 'a', name: 'Ein Name'),
        title: 'Ein Name, der viel länger ist als der Platz dafür',
        pressHint: 'Identität zeigen',
        onPressed: () {},
      ),
      'compared pictures': (_) => AppComparedPictures([
        for (final name in ['Schraubenschlüssel', 'Weihnachtsmann', 'Hut'])
          ('🐶', name),
      ]),
      'fact': (_) => const AppFact(label: 'Name', value: 'Wert'),
    };

    for (final MapEntry(:key, :value) in components.entries) {
      testWidgets(key, (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 900);
        addTearDown(tester.view.reset);
        for (final brightness in Brightness.values) {
          for (final reduced in [true, false]) {
            await tester.pumpWidget(
              app(
                SingleChildScrollView(child: Builder(builder: value)),
                settings: AppearanceSettings(
                  brightness: brightness,
                  textScale: 1.3,
                  reduceMotion: reduced,
                  reduceTransparency: reduced,
                ),
              ),
            );
            await tester.pump(const Duration(milliseconds: 300));
            // The ring of the keyboard focus, then a press.
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            final press = await tester.startGesture(
              tester.getCenter(find.byType(SingleChildScrollView).first),
            );
            await tester.pump(const Duration(milliseconds: 200));
            await press.up();
            await tester.pump(const Duration(milliseconds: 600));
          }
        }
      });
    }
  });
}
