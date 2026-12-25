// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What plays and what records, apart from any player.
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'inputs_and_layers_test.dart' show app;

const _place = (
  label: 'Position',
  value: '12 seconds of 42 seconds',
  later: '17 seconds',
  earlier: '7 seconds',
);

const _words = (
  title: 'Recording a voice message',
  discard: 'Discard',
  pause: 'Pause',
  goOn: 'Go on',
  play: 'Play',
  send: 'Send',
);

void main() {
  final phone = TargetPlatformVariant.only(TargetPlatform.iOS);
  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  group('a slider', () {
    late List<Object> calls;
    setUp(() => calls = []);

    Widget slider({bool isOn = true, bool takesFocus = true}) => SizedBox(
      width: 200,
      child: AppSlider(
        value: 0.25,
        texts: _place,
        takesFocus: takesFocus,
        onChanged: isOn ? (v) => calls.add(v.toStringAsFixed(2)) : null,
        onStep: isOn ? calls.add : null,
      ),
    );

    testWidgets('goes where it is touched and follows a finger', (
      tester,
    ) async {
      await tester.pumpWidget(app(slider()));
      final box = tester.getRect(find.byType(AppSlider));
      await tester.tapAt(box.centerLeft + const Offset(150, 0));
      expect(calls, ['0.75']);
      final finger = await tester.startGesture(box.center);
      await finger.moveBy(const Offset(20, 0));
      await finger.moveBy(const Offset(500, 0));
      expect(calls.last, '1.00');
      await finger.up();
    });

    testWidgets('runs the other way from right to left', (tester) async {
      await tester.pumpWidget(
        app(Directionality(textDirection: TextDirection.rtl, child: slider())),
      );
      final box = tester.getRect(find.byType(AppSlider));
      await tester.tapAt(box.centerLeft + const Offset(50, 0));
      expect(calls, ['0.75']);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(calls.last, 1);
    });

    testWidgets('steps with the arrows, and Tab finds it only if it may', (
      tester,
    ) async {
      await tester.pumpWidget(app(slider()));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(calls, [1, -1]);
      expect(
        tester.widget<AppFocusRing>(find.byType(AppFocusRing)).isVisible,
        isTrue,
      );
      await tester.pumpWidget(app(slider(takesFocus: false), key: UniqueKey()));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(calls, [1, -1]);
    });

    testWidgets('says its place in words and can be stepped', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(app(slider()));
      final node = tester.getSemantics(find.bySemanticsLabel('Position'));
      expect(
        node,
        isSemantics(
          isSlider: true,
          isEnabled: true,
          label: 'Position',
          value: '12 seconds of 42 seconds',
          increasedValue: '17 seconds',
          decreasedValue: '7 seconds',
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
      tester.binding.performSemanticsAction(
        SemanticsActionEvent(
          type: SemanticsAction.increase,
          viewId: tester.view.viewId,
          nodeId: node.id,
        ),
      );
      expect(calls, [1]);
      handle.dispose();
    });

    testWidgets('does nothing while it is off', (tester) async {
      await tester.pumpWidget(app(slider(isOn: false)));
      await tester.tap(find.byType(AppSlider));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(calls, isEmpty);
    });
  });

  group('a voice message', () {
    AppVoiceMessage voice({
      bool isUnheard = false,
      String? warning,
      bool isLoading = false,
      Widget? below,
    }) => AppVoiceMessage(
      levels: [for (var i = 0; i < 100; i++) i / 100],
      value: 0.3,
      time: '0:12 / 0:42',
      isPlaying: false,
      playLabel: 'Play',
      onPlay: () {},
      texts: _place,
      onSeek: (_) {},
      isUnheard: isUnheard,
      isLoading: isLoading,
      warning: warning,
      below: below,
    );

    testWidgets('fits, however it is and however large the text is', (
      tester,
    ) async {
      for (final scale in [1.0, 1.3, 2.0]) {
        for (final brightness in Brightness.values) {
          for (final message in [
            voice(),
            voice(isUnheard: true),
            voice(isLoading: true),
            voice(warning: 'This device cannot play this format.'),
            voice(below: const Text('What was said')),
          ]) {
            await tester.pumpWidget(
              app(
                SizedBox(width: 240, child: message),
                key: UniqueKey(),
                settings: AppearanceSettings(
                  textScale: scale,
                  brightness: brightness,
                  reduceMotion: scale == 2,
                ),
              ),
            );
            await tester.pump(const Duration(seconds: 1));
            expect(tester.takeException(), isNull);
          }
        }
      }
      expect(find.text('What was said'), findsOneWidget);
    });

    test('shows what was not heard yet with enough contrast', () {
      double light(Color c) => c.computeLuminance() + 0.05;
      for (final colors in [AppColors.light, AppColors.dark]) {
        for (final (ink, ground) in [
          (colors.text, colors.bubbleTheirs),
          (colors.onAccent, colors.accent),
          (colors.text, colors.dialog),
        ]) {
          final bar = Color.alphaBlend(
            ink.withValues(alpha: AppWaveform.quiet),
            ground,
          );
          final (a, b) = (light(bar), light(ground));
          expect(a > b ? a / b : b / a, greaterThanOrEqualTo(3));
        }
      }
    });

    testWidgets('keeps its waveform as wide while it is heard', (tester) async {
      double width() => tester.getSize(find.byType(AppWaveform)).width;
      await tester.pumpWidget(app(SizedBox(width: 280, child: voice())));
      final before = width();
      await tester.pumpWidget(
        app(SizedBox(width: 280, child: voice(isUnheard: true))),
      );
      expect(width(), before);
    });
  });

  group('the bar for what plays elsewhere', () {
    testWidgets('leads there, pauses and closes', (tester) async {
      final calls = <String>[];
      for (final scale in [1.0, 1.3, 2.0]) {
        await tester.pumpWidget(
          app(
            SizedBox(
              width: 260,
              child: AppPlayingBar(
                title: 'Somebody with a rather long name',
                text: '0:12 / 0:42 · Harz in January',
                semanticLabel: 'Voice message, Mira',
                value: 0.3,
                isPlaying: true,
                playLabel: 'Pause',
                playKeys: const [],
                onPlay: () => calls.add('play'),
                openLabel: 'Go to the message',
                onOpen: () => calls.add('open'),
                closeLabel: 'Close',
                closeKeys: const [],
                onClose: () => calls.add('close'),
              ),
            ),
            settings: AppearanceSettings(textScale: scale),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.bySemanticsLabel('Pause'));
      await tester.tap(find.bySemanticsLabel('Close'));
      await tester.tap(find.textContaining('0:12'));
      expect(calls, ['play', 'close', 'open']);
    });
  });

  group('the controls of a film', () {
    testWidgets('play, move and silence, and Tab goes through them', (
      tester,
    ) async {
      final calls = <Object>[];
      await tester.pumpWidget(
        app(
          SizedBox(
            width: 320,
            child: AppPlayerBar(
              value: 0.3,
              time: '0:12',
              length: '0:42',
              texts: _place,
              isPlaying: false,
              playLabel: 'Play',
              onPlay: () => calls.add('play'),
              onSeek: (_) => calls.add('seek'),
              onStep: calls.add,
              isMuted: false,
              soundLabel: 'Sound off',
              onSound: () => calls.add('sound'),
            ),
          ),
          settings: const AppearanceSettings(textScale: 1.3),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(calls, ['play', 1, 'sound']);
    });
  });

  group('the microphone', () {
    late List<String> calls;
    setUp(() => calls = []);

    Future<Offset> show(WidgetTester tester, {bool isOn = true}) async {
      await tester.pumpWidget(
        app(
          AppVoiceButton(
            isListening: false,
            onSlide: (_) {},
            voice: AppVoiceInput(
              label: 'Record',
              onStart: isOn
                  ? ({required isHeld}) =>
                        calls.add(isHeld ? 'start held' : 'start')
                  : null,
              onSend: () => calls.add('send'),
              onLock: () => calls.add('lock'),
              onDiscard: () => calls.add('discard'),
              discardHint: 'Slide to discard',
            ),
          ),
        ),
      );
      return tester.getCenter(find.byType(AppVoiceButton));
    }

    Future<TestGesture> hold(WidgetTester tester, Offset at) async {
      final finger = await tester.startGesture(at);
      await tester.pump(const Duration(seconds: 1));
      return finger;
    }

    testWidgets('sends what was spoken while it was held', variant: phone, (
      tester,
    ) async {
      final at = await show(tester);
      final finger = await tester.startGesture(at);
      expect(calls, ['start held']);
      await tester.pump(const Duration(seconds: 1));
      await finger.up(timeStamp: const Duration(seconds: 1));
      expect(calls, ['start held', 'send']);
    });

    testWidgets('locks after a short touch', variant: phone, (tester) async {
      await tester.tapAt(await show(tester));
      expect(calls, ['start held', 'lock']);
    });

    testWidgets('locks upwards and discards aside, once', variant: phone, (
      tester,
    ) async {
      final at = await show(tester);
      final up = await hold(tester, at);
      await up.moveBy(const Offset(0, -40));
      expect(calls, ['start held']);
      await up.moveBy(const Offset(0, -60));
      await up.up(timeStamp: const Duration(seconds: 2));
      expect(calls, ['start held', 'lock']);
      calls.clear();
      final aside = await hold(tester, at);
      await aside.moveBy(const Offset(-60, 0));
      await aside.moveBy(const Offset(-60, 0));
      await aside.up(timeStamp: const Duration(seconds: 2));
      expect(calls, ['start held', 'discard']);
    });

    testWidgets('changes its mind with the finger', variant: phone, (
      tester,
    ) async {
      final at = await show(tester);
      Future<void> move(List<Offset> steps) async {
        calls.clear();
        final finger = await hold(tester, at);
        for (final step in steps) {
          await finger.moveBy(step);
        }
        await finger.up(timeStamp: const Duration(seconds: 2));
      }

      // Up first, then aside, and the other way round.
      await move(const [Offset(-4, -14), Offset(-60, 10), Offset(-60, 0)]);
      expect(calls, ['start held', 'discard']);
      await move(const [Offset(-14, -4), Offset(8, -50), Offset(0, -40)]);
      expect(calls, ['start held', 'lock']);
      // There and back is no way at all.
      await move(const [Offset(-70, 0), Offset(68, -3)]);
      expect(calls, ['start held', 'send']);
    });

    testWidgets('sends only near the button', variant: phone, (tester) async {
      final at = await show(tester);
      for (final (place, isSent) in [
        (const Offset(-20, -10), true),
        (const Offset(12, 20), true),
        (const Offset(-105, 0), false),
        (const Offset(-60, 0), false),
        (const Offset(0, -70), false),
        (const Offset(-70, -70), false),
        (const Offset(-20, 90), false),
      ]) {
        calls.clear();
        final finger = await hold(tester, at);
        await finger.moveBy(place);
        await finger.up(timeStamp: const Duration(seconds: 2));
        expect(calls, ['start held', if (isSent) 'send' else 'lock']);
      }
    });

    testWidgets('does not hear a finger that outlasts it', variant: phone, (
      tester,
    ) async {
      final finger = await hold(tester, await show(tester));
      await tester.pumpWidget(const SizedBox());
      await finger.up(timeStamp: const Duration(seconds: 2));
      expect(calls, ['start held']);
    });

    testWidgets(
      'never sends when the system takes the finger',
      variant: phone,
      (tester) async {
        final finger = await hold(tester, await show(tester));
        await finger.cancel();
        expect(calls, ['start held', 'lock']);
      },
    );

    testWidgets('starts with a click or a key', variant: desktop, (
      tester,
    ) async {
      final at = await show(tester);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(calls, ['start', 'start']);
    });

    testWidgets('does nothing while it is off', variant: phone, (tester) async {
      await tester.tapAt(await show(tester, isOn: false));
      expect(calls, isEmpty);
    });
  });

  group('the recorder', () {
    late List<Object> calls;
    setUp(() => calls = []);

    Widget recorder(AppRecorderState state, {FocusNode? focus}) => SizedBox(
      width: 330,
      child: AppVoiceRecorder(
        state: state,
        texts: _words,
        time: '14:18',
        levels: const [0.2, 0.9, 0.4],
        place: _place,
        focusNode: focus,
        onDiscard: () => calls.add('discard'),
        onPause: () => calls.add('pause'),
        onGoOn: () => calls.add('go on'),
        onPlay: () => calls.add('play'),
        onSeek: (_) => calls.add('seek'),
        onStep: calls.add,
        onSend: () => calls.add('send'),
      ),
    );

    testWidgets('fits in every state', (tester) async {
      for (final state in AppRecorderState.values) {
        for (final scale in [1.0, 1.3]) {
          await tester.pumpWidget(
            app(
              recorder(state),
              key: UniqueKey(),
              settings: AppearanceSettings(textScale: scale),
            ),
          );
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets('says what it is above the field, and fits', (tester) async {
      for (final scale in [1.0, 1.3, 2.0]) {
        await tester.pumpWidget(
          app(
            SizedBox(
              width: 332,
              child: AppUnsentVoice(
                recorder: AppVoiceRecorder(
                  state: AppRecorderState.resting,
                  texts: _words,
                  time: '0:12 / 14:18',
                  levels: const [0.2, 0.9, 0.4],
                  onDiscard: () {},
                  onPlay: () {},
                  onSend: () {},
                ),
              ),
            ),
            settings: AppearanceSettings(textScale: scale),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Recording a voice message'), findsOneWidget);
      }
    });

    testWidgets('says on every line that it is not sent', (tester) async {
      for (final (width, scale) in const [
        (330.0, 1.0),
        (240.0, 1.0),
        (240.0, 1.3),
        (280.0, 2.0),
      ]) {
        calls.clear();
        await tester.pumpWidget(
          app(
            SizedBox(
              width: width,
              child: AppUnsentVoice(
                isTight: true,
                recorder: AppVoiceRecorder(
                  state: AppRecorderState.resting,
                  texts: _words,
                  unsent: 'Unsent',
                  time: '0:27',
                  levels: const [0.2, 0.9, 0.4],
                  onDiscard: () => calls.add('discard'),
                  onPlay: () => calls.add('play'),
                  onSend: () => calls.add('send'),
                ),
              ),
            ),
            settings: AppearanceSettings(textScale: scale),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Unsent').hitTestable(), findsOneWidget);
        expect(find.byType(AppWaveform), findsNothing);
        // Play is a button or the words themselves.
        for (final what in [_words.discard, _words.play, _words.send]) {
          await tester.tap(find.bySemanticsLabel(what));
        }
        expect(calls, ['discard', 'play', 'send']);
        await tester.pump(const Duration(seconds: 1));
      }
    });

    testWidgets('gives up its waveform before the time gets small', (
      tester,
    ) async {
      for (final (width, hasWave) in const [(330.0, true), (200.0, false)]) {
        await tester.pumpWidget(
          app(
            SizedBox(
              width: width,
              child: AppVoiceRecorder(
                state: AppRecorderState.resting,
                texts: _words,
                time: '0:27',
                levels: const [0.2, 0.9, 0.4],
                onDiscard: () {},
                onPlay: () {},
                onSend: () {},
              ),
            ),
          ),
        );
        expect(
          find.byType(AppWaveform).evaluate().isNotEmpty,
          hasWave,
          reason: '$width',
        );
        final time = find.text('0:27');
        final box = tester.renderObject<RenderBox>(time);
        final scale = box.getTransformTo(null).getMaxScaleOnAxis();
        final size = tester.widget<Text>(time).style!.fontSize!;
        expect(size * scale, greaterThanOrEqualTo(AppTextSizes.small));
      }
    });

    testWidgets('has its own keys', variant: desktop, (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        app(recorder(AppRecorderState.recording, focus: focus)),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpWidget(
        app(recorder(AppRecorderState.resting, focus: focus)),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(calls, ['pause', 'play', 1, 'send', 'discard']);
    });

    testWidgets('stands still with reduced motion', (tester) async {
      await tester.pumpWidget(
        app(
          recorder(AppRecorderState.recording),
          settings: const AppearanceSettings(reduceMotion: true),
        ),
      );
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(app(recorder(AppRecorderState.recording)));
      await tester.pump();
      expect(tester.hasRunningAnimations, isTrue);
    });
  });
}
