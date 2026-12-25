// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What stands above the field: its order, what waits behind it, Esc, and the
// room that is left for the messages.
import 'dart:math' as math;

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/composer_bars.dart';
import 'package:app/src/home/identity_dialog.dart';
import 'package:app/src/home/issue_note.dart';
import 'package:app/src/media/recording.dart';
import 'package:app/src/search/chat_finder.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _linux = TargetPlatformVariant.only(TargetPlatform.linux);
final _phone = TargetPlatformVariant.only(TargetPlatform.android);

/// The smallest phone, with the bar of the system and a tall keyboard.
const _small = Size(360, 640);
const _status = 24.0;
const _keyboard = 280.0;

const _changed = RecipientIssue(
  ben,
  RecipientProblem.identityChanged,
  identity: 'k3Jd8sPq2mVx',
  name: 'Ben',
);
const _noKeys = RecipientIssue(mira, RecipientProblem.noKeys, name: 'Mira');

final _start = DateTime.now().subtract(const Duration(days: 2));

void main() {
  late FakeTimeline timeline;
  late FakeSound sound;

  Future<AppTester> open(
    WidgetTester tester, {
    Size size = desktop,
    double textScale = 1,
    Locale locale = const Locale('en'),
    int count = 40,
  }) async {
    timeline = FakeTimeline([
      for (var i = count; i > 0; i--)
        message(
          'line $i',
          sender: i.isEven ? anna : ben,
          time: _start.add(Duration(minutes: i)),
        ),
    ]);
    final app = await AppTester.create(tester);
    await app.createVault();
    sound = app.sound = FakeSound(tester);
    app.account = FakeAccount(
      chats: [
        chat('a', name: 'Ben Brandt', contactId: ben, last: message('last')),
        chat('z', name: 'Somewhere else', people: ['Mira']),
      ],
    )..timelines['a'] = timeline;
    await app.start(size: size, textScale: textScale, locale: locale);
    await app.unlock();
    await app.tap(find.text('Ben Brandt'));
    return app;
  }

  ProviderContainer container(AppTester app) => ProviderScope.containerOf(
    app.tester.element(find.byType(AppTimelineView).first),
  );
  String idOf(String text) => timeline.state.messages
      .firstWhere((m) => (m.content as TextContent).text == text)
      .id;
  Finder labelled(Pattern label) => find.bySemanticsLabel(label);
  Finder more(String names, [int count = 1]) => labelled(
    count == 1
        ? 'One more above the field: $names'
        : '$count more above the field: $names',
  );
  Finder field() => find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  bool hasField(WidgetTester tester) =>
      tester.widget<EditableText>(field()).focusNode.hasFocus;
  Future<void> escape(AppTester app) async {
    await app.tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
  }

  /// The text could not be stored for sending.
  Future<void> fail(AppTester app, [String text = 'not stored']) async {
    await app.tester.enterText(field(), text);
    await app.settle();
    timeline.failure = AccountFailure.unexpected;
    await app.tap(labelled('Send'));
  }

  /// Records and goes away, so that the recording waits.
  Future<void> keepVoice(AppTester app) async {
    final isNarrow = app.tester.view.physicalSize.width < 1500;
    final texts = AppLocalizations.of(
      app.tester.element(find.byType(AppComposer)),
    );
    await app.tap(labelled(texts.actionRecordVoiceMessage));
    await app.until(() => sound.microphone.isOn);
    sound.microphone.speak(const Duration(seconds: 12));
    await app.settle();
    if (isNarrow) {
      await app.tap(labelled(texts.back));
    } else {
      await app.tap(find.text('Somewhere else'));
    }
    await app.until(() => find.textContaining('· 0:12').evaluate().isNotEmpty);
    await app.tap(find.text('Ben Brandt'));
  }

  Future<void> replyTo(AppTester app, String text) async {
    container(app).read(draftsProvider).reply('a', idOf(text));
    await app.settle();
  }

  group('the order', () {
    ComposerBar bar(BarRank rank, [String? id]) => (
      rank: rank,
      bar: AppComposerBar(
        id: id ?? rank.name,
        name: rank.name,
        room: 44,
        build: (_, {required isTight}) =>
            SizedBox(height: 44, child: Text('bar ${id ?? rank.name}')),
      ),
    );

    test('is by rank, and by age within one', () {
      final all = [
        bar(BarRank.people, 'new'),
        bar(BarRank.scheduled),
        bar(BarRank.people, 'old'),
        bar(BarRank.blocked),
      ];
      List<String> ids(List<String> arrived) => [
        for (final b in orderBars(all, arrived: arrived)) b.bar.id,
      ];
      expect(ids(['old']), ['blocked', 'old', 'new', 'scheduled']);
      expect(ids([]), ['blocked', 'new', 'old', 'scheduled']);
      expect(ids(['new', 'old']), ['blocked', 'new', 'old', 'scheduled']);
    });

    // All 511 that are not empty, with the 127 of the seven ranks that were
    // planned before voice messages among them.
    testWidgets('shows one of every combination and reaches the others', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(600, 900);
      addTearDown(tester.view.reset);
      final random = math.Random(5);
      const ranks = BarRank.values;
      var combinations = 0;
      for (var set = 1; set < 1 << ranks.length; set++) {
        final there = [
          for (final rank in ranks)
            if (set & 1 << rank.index != 0) rank,
        ];
        final bars = orderBars(
          [for (final r in there) bar(r)]..shuffle(random),
        );
        final names = [for (final b in bars.skip(1)) b.bar.name].join('; ');
        var isOpen = false;
        await tester.pumpWidget(
          WidgetsApp(
            key: ValueKey(set),
            color: AppColors.light.accent,
            pageRouteBuilder: <T>(route, builder) => PageRouteBuilder<T>(
              settings: route,
              pageBuilder: (context, _, _) => builder(context),
            ),
            home: AppTheme(
              settings: const AppearanceSettings(reduceMotion: true),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: StatefulBuilder(
                  builder: (context, setState) => AppComposerArea(
                    bars: [for (final b in bars) b.bar],
                    composer: const SizedBox(height: 54),
                    maxHeight: 800,
                    isOpen: isOpen,
                    onToggle: (value) => setState(() => isOpen = value),
                    more: 'more',
                    moreLabel: names,
                    less: 'less',
                  ),
                ),
              ),
            ),
          ),
        );
        Set<String> shown() => {
          for (final e in find.textContaining('bar ').hitTestable().evaluate())
            (e.widget as Text).data!.substring(4),
        };
        expect(shown(), {there.first.name});
        combinations++;
        if (there.length == 1) {
          expect(find.text('more'), findsNothing);
          continue;
        }
        expect(names, there.skip(1).map((r) => r.name).join('; '));
        await tester.tapAt(tester.getCenter(find.text('more')));
        await tester.pump();
        expect(shown(), {for (final rank in there) rank.name});
        final tops = [
          for (final rank in there)
            tester.getTopLeft(find.text('bar ${rank.name}')).dy,
        ];
        expect(tops, [...tops]..sort((a, b) => b.compareTo(a)));
        await tester.tapAt(tester.getCenter(find.text('less')));
        await tester.pump();
        expect(shown(), {there.first.name});
      }
      expect(combinations, 511);
    });

    testWidgets('holds in the app for all that is built', variant: _linux, (
      tester,
    ) async {
      final app = await open(tester);
      await keepVoice(app);
      expect(find.byType(AppUnsentVoice), findsOneWidget);
      timeline.issues = const [_noKeys];
      await app.settle();
      expect(find.byType(IssueNote), findsNothing);
      expect(more('Not everyone can read along'), findsOneWidget);
      await replyTo(app, 'line 40');
      expect(find.byType(AppReplyBar), findsOneWidget);
      expect(find.byType(AppUnsentVoice), findsNothing);
      await app.account.ignore(ben);
      await app.settle();
      await fail(app);
      expect(find.byType(AppReplyBar), findsNothing);
      expect(
        more(
          'Reply to yourself; Voice message, not sent yet; '
          'Not everyone can read along; You ignore this person',
          4,
        ),
        findsOneWidget,
      );
      timeline.issues = const [_noKeys, _changed];
      await app.settle();
      expect(find.textContaining('has a new identity'), findsOneWidget);
      final notices = find.byType(AppNotice);
      expect(notices, findsOneWidget);
      await app.tap(
        more(
          'Not sent; Reply to yourself; Voice message, not sent yet; '
          'Not everyone can read along; You ignore this person',
          5,
        ),
      );
      final tops = [
        for (final bar in [
          find.textContaining('has a new identity'),
          find.textContaining('That did not work'),
          find.byType(AppReplyBar),
          find.byType(AppUnsentVoice),
          find.byType(IssueNote),
          find.textContaining('You ignore this person'),
        ])
          tester.getCenter(bar).dy,
      ];
      expect(tops, [...tops]..sort((a, b) => b.compareTo(a)));
      expect(tops.toSet(), hasLength(6));
      // The answer comes back once the warning and the failure are gone.
      await escape(app);
      timeline.issues = const [_noKeys];
      await app.settle();
      await app.tap(labelled('Send'));
      expect(timeline.calls.last, contains(idOf('line 40')));
      expect(find.byType(AppUnsentVoice), findsOneWidget);
    });
  });

  group('Esc', () {
    test('lets go of the first that is there, in all 64 states', () {
      const order = [
        EscapeStep.panel,
        EscapeStep.bars,
        EscapeStep.preview,
        EscapeStep.target,
        EscapeStep.find,
        EscapeStep.lane,
      ];
      expect(EscapeStep.values, order);
      for (var set = 0; set < 64; set++) {
        final there = {
          for (final (i, step) in order.indexed)
            if (set & 1 << i != 0) step,
        };
        // Pressed again and again, everything goes in this order.
        final gone = <EscapeStep>[];
        for (var left = {...there}; left.isNotEmpty;) {
          final step = nextEscape(left)!;
          gone.add(step);
          left = left.difference({step});
        }
        expect(gone, order.where(there.contains));
        expect(nextEscape(const {}), isNull);
      }
    });

    testWidgets('goes from the list to the answer to the search', (
      tester,
    ) async {
      final app = await open(tester);
      final finder = container(app);
      bool isFinding() => finder.read(chatFinderProvider) != null;
      bool isListOpen() => finder.read(openBarsProvider) != null;
      // All eight states of what can be there now.
      for (var set = 0; set < 8; set++) {
        final (hasList, hasTarget, finds) = (
          set & 1 != 0,
          set & 2 != 0,
          set & 4 != 0,
        );
        await app.account.ignore(ben);
        timeline.issues = const [_noKeys];
        if (hasTarget) await replyTo(app, 'line 40');
        if (finds) finder.read(chatFinderProvider.notifier).open('a');
        if (hasList) finder.read(openBarsProvider.notifier).open('a');
        await app.settle();
        tester.widget<EditableText>(field()).focusNode.requestFocus();
        await tester.pump();
        expect(isListOpen(), hasList);
        if (hasList) {
          // From a button in the list too.
          final inside = hasTarget
              ? find
                    .descendant(
                      of: find.byType(AppReplyBar),
                      matching: find.byType(AppIcon),
                    )
                    .last
              : find.text('Less');
          Focus.of(tester.element(inside)).requestFocus();
          await tester.pump();
          expect(hasField(tester), isFalse);
          await escape(app);
          expect(isListOpen(), isFalse, reason: 'state $set');
          expect(find.byType(AppReplyBar).evaluate(), hasLength(set >> 1 & 1));
          expect(isFinding(), finds);
          expect(hasField(tester), isTrue);
        }
        if (hasTarget) {
          await escape(app);
          expect(find.byType(AppReplyBar), findsNothing);
          expect(isFinding(), finds);
        }
        if (finds) {
          await escape(app);
          expect(isFinding(), isFalse);
        }
        await escape(app);
        expect(find.byType(IssueNote), findsOneWidget);
        expect(hasField(tester), isTrue);
      }
    }, variant: _linux);

    testWidgets('keeps an answer that waits behind a warning', (tester) async {
      final app = await open(tester);
      await replyTo(app, 'line 40');
      timeline.issues = const [_changed];
      await app.settle();
      expect(find.byType(AppReplyBar), findsNothing);
      tester.widget<EditableText>(field()).focusNode.requestFocus();
      await tester.pump();
      await escape(app);
      timeline.issues = const [];
      await app.settle();
      expect(find.byType(AppReplyBar), findsOneWidget);
      await escape(app);
      expect(find.byType(AppReplyBar), findsNothing);
    }, variant: _linux);

    testWidgets('closes a dialog of the list and not the list', (tester) async {
      final app = await open(tester);
      await replyTo(app, 'line 40');
      timeline.issues = const [_changed];
      await app.settle();
      await app.tap(more('Reply to yourself'));
      await app.press('Check');
      expect(find.byType(IdentityDialog), findsOneWidget);
      await escape(app);
      expect(find.byType(IdentityDialog), findsNothing);
      expect(find.byType(AppReplyBar), findsOneWidget);
      await escape(app);
      expect(find.byType(AppReplyBar), findsNothing);
    }, variant: _linux);

    testWidgets('closes the list and does not discard the recording in it', (
      tester,
    ) async {
      final app = await open(tester);
      await keepVoice(app);
      await replyTo(app, 'line 40');
      await app.tap(more('Voice message, not sent yet'));
      await app.tap(
        find.descendant(
          of: find.byType(AppUnsentVoice),
          matching: labelled('Play'),
        ),
      );
      tester
          .widget<AppVoiceRecorder>(find.byType(AppVoiceRecorder))
          .focusNode!
          .requestFocus();
      await tester.pump();
      await escape(app);
      expect(find.byType(AppUnsentVoice), findsNothing);
      final recording = container(app).read(recordingProvider);
      expect(recording.kept, contains('a'));
      expect(recording.preview, isNull, reason: 'nobody could stop it');
      expect(find.byType(AppReplyBar), findsOneWidget);
    }, variant: _mac);

    testWidgets('the step back of the system closes the list first', (
      tester,
    ) async {
      final app = await open(tester, size: phone);
      await app.account.ignore(ben);
      await replyTo(app, 'line 40');
      await app.tap(more('You ignore this person'));
      expect(labelled('Less'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await app.settle();
      expect(labelled('Less'), findsNothing);
      expect(find.byType(AppReplyBar), findsOneWidget);
      await tester.binding.handlePopRoute();
      await app.settle();
      expect(find.byType(AppReplyBar), findsNothing);
      expect(find.text('Somewhere else'), findsOneWidget);
    }, variant: _phone);
  });

  group('nobody is surprised:', () {
    testWidgets('an answer that is begun behind a failure is shown', (
      tester,
    ) async {
      final app = await open(tester);
      await fail(app);
      expect(find.byType(AppReplyBar), findsNothing);
      await replyTo(app, 'line 40');
      expect(find.byType(AppReplyBar), findsOneWidget);
      expect(find.textContaining('That did not work'), findsOneWidget);
      // Closed by hand it stays closed, and it closes itself with the last one.
      await app.tap(labelled('Less'));
      expect(find.byType(AppReplyBar), findsNothing);
      await app.tap(more('Reply to yourself'));
      await app.tap(labelled('Send'));
      expect(find.byType(AppReplyBar), findsNothing);
      expect(container(app).read(openBarsProvider), isNull);
    }, variant: _linux);

    testWidgets('the key of the microphone finds a recording that waits', (
      tester,
    ) async {
      final app = await open(tester);
      await keepVoice(app);
      await replyTo(app, 'line 40');
      expect(find.byType(AppUnsentVoice), findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await app.settle();
      expect(find.byType(AppUnsentVoice), findsOneWidget);
      expect(
        tester
            .widget<AppVoiceRecorder>(find.byType(AppVoiceRecorder))
            .focusNode!
            .hasFocus,
        isTrue,
      );
    }, variant: _mac);

    testWidgets('a recording that is heard keeps its controls', (tester) async {
      final app = await open(tester);
      await keepVoice(app);
      await app.tap(
        find.descendant(
          of: find.byType(AppUnsentVoice),
          matching: labelled('Play'),
        ),
      );
      timeline.issues = const [_changed];
      await app.settle();
      expect(find.textContaining('has a new identity'), findsOneWidget);
      expect(find.byType(AppUnsentVoice), findsOneWidget);
    }, variant: _mac);

    testWidgets('the end of a recording comes first and goes with it', (
      tester,
    ) async {
      final app = await open(tester);
      await app.account.ignore(ben);
      await replyTo(app, 'line 40');
      await app.tap(labelled('Record a voice message'));
      await app.until(() => sound.microphone.isOn);
      for (var i = 0; i < 14; i++) {
        sound.microphone.speak(const Duration(minutes: 1));
      }
      await app.settle();
      expect(find.textContaining('left for this recording'), findsOneWidget);
      expect(
        more('Reply to yourself; You ignore this person', 2),
        findsOneWidget,
      );
      await app.tap(labelled('Send the voice message'));
      await app.until(() => timeline.attachments.sent.isNotEmpty);
      expect(find.textContaining('left for this recording'), findsNothing);
      expect(find.textContaining('You ignore this person'), findsOneWidget);
    }, variant: _mac);

    testWidgets('what is hidden can be shown by its command', (tester) async {
      final app = await open(tester);
      await replyTo(app, 'line 40');
      Future<void> keys() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await app.settle();
      }

      final read = container(app).read;
      await keys();
      expect(read(openBarsProvider), isNull, reason: 'there is only one');
      await app.account.ignore(ben);
      await app.settle();
      await keys();
      expect(find.textContaining('Nothing new from them'), findsOneWidget);
      await keys();
      expect(find.textContaining('Nothing new from them'), findsNothing);
      await keys();
      // Another chat begins with one.
      await app.tap(find.text('Somewhere else'));
      await app.tap(find.text('Ben Brandt'));
      expect(find.textContaining('Nothing new from them'), findsNothing);
    }, variant: _linux);

    testWidgets('and the first explanation waits until it is seen', (
      tester,
    ) async {
      final app = await open(tester);
      await replyTo(app, 'line 40');
      timeline.issues = const [_noKeys];
      await app.settle();
      await escape(app);
      tester.widget<EditableText>(field()).focusNode.requestFocus();
      await tester.pump();
      await escape(app);
      expect(find.byType(AppReplyBar), findsNothing);
      expect(find.text('Got it'), findsOneWidget);
    }, variant: _linux);
  });

  group('the messages', () {
    double bottomOf(WidgetTester tester, String text) => tester
        .getRect(
          find.descendant(
            of: find.byType(AppBubble),
            matching: find.text(text),
          ),
        )
        .bottom;
    double topOfArea(WidgetTester tester) =>
        tester.getRect(find.byType(AppComposerArea)).top;

    testWidgets('make room at the end, frame by frame', (tester) async {
      final app = await open(tester);
      final before = bottomOf(tester, 'line 40');
      final composer = tester.getRect(find.byType(AppComposer));
      var last = before;
      Future<void> follow() async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final now = bottomOf(tester, 'line 40');
          expect((now - last).abs(), lessThan(40), reason: 'no jump');
          expect(
            tester.getRect(find.byType(AppComposer)).bottom,
            closeTo(composer.bottom, 0.001),
          );
          expect(
            tester.getRect(find.byType(AppComposer)).top,
            closeTo(composer.top, 0.001),
          );
          last = now;
        }
        expect(last, lessThan(topOfArea(tester)));
      }

      container(app).read(draftsProvider).reply('a', idOf('line 40'));
      await follow();
      expect(last, lessThan(before));
      timeline.issues = const [_changed];
      await follow();
      container(app).read(openBarsProvider.notifier).open('a');
      await follow();
      container(app).read(openBarsProvider.notifier).close('a');
      await follow();
      timeline.issues = const [];
      container(app).read(draftsProvider).clearTarget('a');
      await follow();
      expect(last, closeTo(before, 0.01));
    }, variant: _linux);

    testWidgets('stay where they are for who reads further up', (tester) async {
      final app = await open(tester);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
      await app.settle();
      Map<String, double> places() => {
        for (var i = 1; i <= 40; i++)
          if (find.text('line $i').hitTestable().evaluate().isNotEmpty)
            'line $i': bottomOf(tester, 'line $i'),
      };
      final before = places();
      expect(before.length, greaterThan(4));
      // One frame is needed to measure what has changed.
      var past = 0.0;
      Future<void> still() async {
        for (var i = 0; i < 25; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          for (final MapEntry(:key, :value) in before.entries) {
            if (find.text(key).evaluate().isEmpty) continue;
            past = math.max(past, (bottomOf(tester, key) - value).abs());
          }
        }
      }

      timeline.issues = const [_changed];
      await still();
      container(app).read(draftsProvider).reply('a', idOf('line 40'));
      await still();
      container(app).read(openBarsProvider.notifier).open('a');
      await still();
      timeline.issues = const [];
      container(app).read(draftsProvider).clearTarget('a');
      await still();
      expect(past, lessThan(0.01));
    }, variant: _linux);

    testWidgets('nothing moves by itself with reduced motion', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      final app = await open(tester);
      timeline.issues = const [_changed];
      container(app).read(draftsProvider).reply('a', idOf('line 40'));
      // To hear of it, to build it, and to measure it.
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      final height = topOfArea(tester);
      final line = bottomOf(tester, 'line 40');
      expect(line, lessThan(height));
      await app.settle();
      expect(topOfArea(tester), height);
      expect(bottomOf(tester, 'line 40'), line);
    }, variant: _linux);
  });

  // 360 x 640, 130 % text, a keyboard of 280: at least 40 % of what is between
  // the header and the keyboard belongs to the messages.
  for (final locale in const [Locale('en'), Locale('de')]) {
    testWidgets(
      'the smallest phone leaves room for the messages in $locale',
      variant: _phone,
      (tester) async {
        final german = locale.languageCode == 'de';
        final app = await open(
          tester,
          size: _small,
          textScale: 1.3,
          locale: locale,
          count: 12,
        );
        await keepVoice(app);
        tester.view
          ..padding = const FakeViewPadding(top: _status * 2)
          ..viewPadding = const FakeViewPadding(top: _status * 2)
          ..viewInsets = const FakeViewPadding(bottom: _keyboard * 2);
        await tester.showKeyboard(field());
        await app.settle();
        final drafts = container(app).read(draftsProvider);
        final shares = <String, double>{};
        void check(String what) {
          expect(tester.takeException(), isNull, reason: what);
          final list = tester.widget<AppTimelineView>(
            find.byType(AppTimelineView),
          );
          final header = list.topPadding;
          const keyboard = 640 - _keyboard;
          final area = tester.getRect(find.byType(AppComposerArea));
          expect(area.bottom, lessThanOrEqualTo(keyboard), reason: what);
          final share = (area.top - header) / (keyboard - header);
          shares[what] = share;
          expect(share, greaterThanOrEqualTo(0.4), reason: what);
          expect(field().hitTestable(), findsOneWidget, reason: what);
        }

        Future<void> each(String what, {required bool isLong}) async {
          final name = '$what${isLong ? ', long text' : ''}';
          await tester.enterText(
            field(),
            isLong ? 'a long text that needs more lines ' * 9 : '',
          );
          await app.settle();
          check(name);
          if (find.byType(IssueNote).evaluate().isEmpty) return;
        }

        final all = <String, (void Function(), void Function())>{
          'a recording': (() {}, () {}),
          'an answer': (
            () => drafts.reply('a', idOf('line 12')),
            () => drafts.clearTarget('a'),
          ),
          'a warning': (
            () => timeline.issues = const [_changed],
            () => timeline.issues = const [],
          ),
          'three who cannot read along': (
            () => timeline.issues = const [
              _noKeys,
              RecipientIssue(ben, RecipientProblem.noKeys, name: 'Ben'),
              RecipientIssue(
                '@lena:example.org',
                RecipientProblem.unconfirmedDevices,
                name: 'Lena with a long name',
              ),
            ],
            () => timeline.issues = const [],
          ),
        };
        for (final MapEntry(:key, :value) in all.entries) {
          value.$1();
          await each(key, isLong: false);
          await each(key, isLong: true);
          value.$2();
        }
        // All of them, and then the list.
        await app.account.ignore(ben);
        for (final (put, _) in all.values) {
          put();
        }
        await each('several', isLong: false);
        await each('several', isLong: true);
        container(app).read(openBarsProvider.notifier).open('a');
        await each('the open list', isLong: false);
        await each('the open list', isLong: true);
        // Everything in it can be reached.
        final last = find.textContaining(
          german ? 'Du ignorierst diese Person' : 'You ignore this person',
        );
        await tester.ensureVisible(last);
        await app.settle();
        expect(last.hitTestable(), findsOneWidget);
        await app.tap(last);
        expect(
          find.widgetWithText(
            AppButton,
            german ? 'Nicht mehr ignorieren' : 'Stop ignoring',
          ),
          findsOneWidget,
        );
        printOnFailure('$shares');
        expect(shares, hasLength(12));
      },
    );
  }
}
