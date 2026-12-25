// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Voice messages, sounds and films: playing and recording, with the real
// player of the app and a system that is silent.
import 'dart:async';

import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/playing.dart';
import 'package:app/src/media/recording.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';
import 'support/media_chat.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _pc = TargetPlatformVariant.only(TargetPlatform.windows);
final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);

/// In a few minutes, so that every message is newer than the first look.
DateTime _at(int second) =>
    DateTime.now().add(Duration(minutes: 5, seconds: second));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeSound sound;
  late MediaChat media;

  Future<AppTester> open(
    WidgetTester tester,
    List<MediaMessage> messages, {
    Size size = desktop,
    bool opens = true,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    sound = app.sound = FakeSound(tester);
    media = MediaChat.of(messages);
    media.account.chats = [
      ...media.account.chats,
      chat('z', name: 'Somewhere else'),
    ];
    media.account.timelines['z'] = FakeTimeline([
      message('Nothing to hear', time: _at(0)),
    ]);
    app.account = media.account;
    await app.start(size: size);
    await app.unlock();
    if (opens) await app.tap(find.text('Harz in January'));
    return app;
  }

  Finder labelled(String label) => find.bySemanticsLabel(label);
  late final unheard = find.bySemanticsLabel(RegExp('not heard yet'));

  Future<void> key(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? with_,
    bool shift = false,
  }) async {
    if (with_ != null) await tester.sendKeyDownEvent(with_);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (with_ != null) await tester.sendKeyUpEvent(with_);
    await tester.pump();
  }

  /// The recorder starts an isolate, so it needs real time.
  Future<void> work(AppTester app, [bool Function()? until]) =>
      app.until(until ?? () => sound.microphone.isOn);

  RecordingView recorded(AppTester app) =>
      _container(app).read(recordingProvider);

  group('a voice message', () {
    testWidgets('plays, tells its place, and pauses', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      expect(find.text('0:42'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('not heard yet')), findsOneWidget);
      await app.tap(find.bySemanticsLabel('Play'));
      expect(sound.calls, containsAllInOrder(['open', 'play']));
      expect(find.bySemanticsLabel(RegExp('not heard yet')), findsNothing);
      await sound.playTo(const Duration(seconds: 12));
      expect(find.text('0:12 / 0:42'), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Position')),
        matchesSemantics(
          label: 'Position',
          value: '12 seconds of 42 seconds',
          increasedValue: '17 seconds of 42 seconds',
          decreasedValue: '7 seconds of 42 seconds',
          isSlider: true,
          hasEnabledState: true,
          isEnabled: true,
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
      await app.tap(labelled('Pause'));
      expect(sound.calls.last, 'pause');
    });

    testWidgets(
      'is moved through by hand, also before it plays',
      variant: _mac,
      (tester) async {
        final app = await open(tester, [
          spoken(const Duration(seconds: 40), time: _at(0)),
        ]);
        final wave = tester.getRect(labelled('Position'));
        await tester.tapAt(Offset(wave.left + wave.width / 2, wave.center.dy));
        await app.settle();
        expect(find.text('0:20 / 0:40'), findsOneWidget);
        expect(sound.calls, isNot(contains('open')), reason: 'nobody asked');
        sound.length = const Duration(seconds: 40);
        await app.tap(labelled('Play'));
        expect(sound.calls, containsAllInOrder(['open', 'seek 20000', 'play']));
        // A drag shows the place of the hand at once.
        final now = tester.getRect(labelled('Position'));
        expect(now, wave, reason: 'nothing moved');
        final hand = await tester.startGesture(wave.centerLeft);
        await hand.moveBy(Offset(wave.width / 4, 0));
        await tester.pump();
        expect(find.text('0:10 / 0:40'), findsOneWidget);
        await hand.up();
        await app.settle();
        expect(sound.calls.last, 'seek 10000');
      },
    );

    testWidgets('plays at three speeds and remembers the last', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(1), sender: anna),
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      expect(find.byType(AppSpeedButton), findsNothing);
      await app.tap(labelled('Play').first);
      await app.tap(find.text('1x'));
      await app.tap(find.text('1.5x'));
      expect(find.text('2x'), findsOneWidget);
      expect(sound.calls, containsAllInOrder(['speed 1.5', 'speed 2.0']));
      await app.tap(labelled('Play'));
      expect(find.text('2x'), findsOneWidget);
      expect(sound.calls.where((c) => c == 'speed 2.0'), hasLength(2));
    });

    testWidgets('is followed by the next of the same side', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        message('Only words', time: _at(4)).asMedia,
        spoken(const Duration(seconds: 7), time: _at(3), sender: anna),
        spoken(const Duration(seconds: 6), time: _at(2), sender: ben),
        spoken(const Duration(seconds: 5), time: _at(1)),
      ]);
      expect(unheard, findsNWidgets(2));
      await app.tap(labelled('Play').last);
      expect(sound.calls.where((c) => c == 'open'), hasLength(1));
      await sound.end();
      await app.settle();
      expect(sound.calls.where((c) => c == 'open'), hasLength(2));
      expect(unheard, findsNothing);
      await sound.end();
      await app.settle();
      expect(
        sound.calls.where((c) => c == 'open'),
        hasLength(2),
        reason: 'the next one is their own',
      );
      expect(labelled('Pause'), findsNothing);
    });

    testWidgets('has no mark if it is older than this device', variant: _mac, (
      tester,
    ) async {
      await open(tester, [
        spoken(
          const Duration(seconds: 42),
          time: DateTime.now().subtract(const Duration(days: 1)),
        ),
        spoken(const Duration(seconds: 42), time: _at(0), sender: anna),
      ]);
      expect(unheard, findsNothing);
    });

    testWidgets('keeps being heard after the lock', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      await app.tap(labelled('Play'));
      final player = sound;
      await app.lock();
      expect(player.calls.last, 'close', reason: 'nothing plays on');
      app.newAccount = () =>
          MediaChat.of([spoken(const Duration(seconds: 42), time: _at(0))])
              .account;
      await app.unlock();
      await app.settle();
      expect(labelled('Pause'), findsNothing);
    });

    testWidgets(
      'says that it cannot be played, and what works',
      variant: _mac,
      (tester) async {
        final app = await open(tester, [
          spoken(const Duration(seconds: 42), time: _at(0)),
        ]);
        sound.reason = 'unsupported';
        await app.tap(labelled('Play'));
        expect(find.textContaining('cannot play this format'), findsOneWidget);
        await app.tap(labelled('Save as …'));
        expect(app.files.calls.last, 'save voice.m4a');
        sound.reason = 'damaged';
        await app.tap(labelled('Play'));
        expect(find.textContaining('damaged'), findsOneWidget);
        expect(labelled('Save as …'), findsNothing);
      },
    );

    testWidgets('says at once that Windows is not there yet', variant: _pc, (
      tester,
    ) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      await app.tap(labelled('Play'));
      expect(find.textContaining('cannot play anything'), findsOneWidget);
      expect(labelled('Save as …'), findsOneWidget);
      expect(_container(app).read(playingProvider).now, isNull);
    });

    testWidgets('ends when its chat is gone', variant: _mac, (tester) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      await app.tap(labelled('Play'));
      await app.tap(find.text('Somewhere else'));
      expect(find.byType(AppPlayingBar), findsOneWidget);
      media.account.chats = [chat('z', name: 'Somewhere else')];
      await app.settle();
      expect(sound.calls.last, 'close');
      expect(find.byType(AppPlayingBar), findsNothing);
    });

    testWidgets(
      'without a waveform does not keep its chat open',
      variant: _mac,
      (tester) async {
        final app = await open(tester, [
          spoken(const Duration(seconds: 42), time: _at(0), waveform: const []),
        ]);
        final container = _container(app);
        expect(container.exists(timelineProvider('g')), isTrue);
        await app.tap(find.text('Somewhere else'));
        await app.settle();
        expect(container.exists(timelineProvider('g')), isFalse);
      },
    );

    testWidgets('ends when it is deleted', variant: _mac, (tester) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      await app.tap(labelled('Play'));
      await media.timeline.delete(media.timeline.state.messages.single.id);
      await app.settle();
      expect(sound.calls.last, 'close');
      expect(find.byType(AppPlayingBar), findsNothing);
    });

    testWidgets('is played by the keyboard', variant: _mac, (tester) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      const alt = LogicalKeyboardKey.altLeft;
      const command = LogicalKeyboardKey.metaLeft;
      await tester.sendKeyDownEvent(command);
      await key(tester, LogicalKeyboardKey.keyP, with_: alt);
      await tester.sendKeyUpEvent(command);
      await app.settle();
      expect(sound.calls, contains('play'));
      await tester.sendKeyDownEvent(command);
      await key(tester, LogicalKeyboardKey.keyK, with_: alt);
      await tester.sendKeyUpEvent(command);
      await app.settle();
      await key(tester, LogicalKeyboardKey.arrowRight);
      await app.settle();
      expect(sound.calls.last, 'seek 5000');
      await tester.sendKeyDownEvent(command);
      await key(tester, LogicalKeyboardKey.keyS, with_: alt, shift: true);
      await tester.sendKeyUpEvent(command);
      await app.settle();
      expect(sound.calls.last, 'speed 1.5');
      await tester.sendKeyDownEvent(command);
      await key(tester, LogicalKeyboardKey.keyX, with_: alt, shift: true);
      await tester.sendKeyUpEvent(command);
      await app.settle();
      expect(sound.calls.last, 'close');
    });
  });

  group('the bar', () {
    testWidgets('stays with what plays in another chat', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      await app.tap(labelled('Play'));
      expect(find.byType(AppPlayingBar), findsNothing);
      await app.tap(find.text('Somewhere else'));
      expect(find.byType(AppPlayingBar), findsOneWidget);
      expect(sound.calls.last, 'play');
      await sound.playTo(const Duration(seconds: 3));
      expect(find.text('0:03 / 0:42 · Harz in January'), findsOneWidget);
      await app.tap(labelled('Pause'));
      expect(sound.calls.last, 'pause');
      await app.tap(
        find.bySemanticsLabel(RegExp('^Voice message, .*Go to the message')),
      );
      expect(find.byType(AppPlayingBar), findsNothing);
      expect(find.text('0:03 / 0:42'), findsOneWidget);
      await app.tap(find.text('Somewhere else'));
      await app.tap(labelled('Stop playing'));
      expect(find.byType(AppPlayingBar), findsNothing);
      expect(sound.calls.last, 'close');
    });

    testWidgets('moves no chat when it comes and goes', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        spoken(const Duration(seconds: 42), time: _at(0)),
      ]);
      final row = find.byType(AppConversationTile).first;
      final before = tester.getRect(row);
      await app.tap(labelled('Play'));
      await app.tap(find.text('Somewhere else'));
      expect(find.byType(AppPlayingBar), findsOneWidget);
      expect(tester.getRect(row), before);
      await sound.end();
      await app.settle();
      expect(find.byType(AppPlayingBar), findsNothing);
      expect(tester.getRect(row), before);
    });

    testWidgets(
      'is there as soon as the message cannot be seen',
      variant: _phone,
      (tester) async {
        final app = await open(tester, [
          spoken(const Duration(seconds: 42), time: _at(99)),
          for (var i = 0; i < 40; i++)
            message('Line $i', time: _at(40 - i)).asMedia,
        ], size: phone);
        await app.tap(labelled('Play'));
        final view = find.byType(AppTimelineView);
        for (var i = 0; i < 12; i++) {
          await tester.drag(view, const Offset(0, 40));
          await app.settle();
          final field = tester.getRect(find.byType(AppComposer)).top;
          final voice = find.byType(AppVoiceMessage, skipOffstage: false);
          // Above the field there is a little air.
          final isBelow =
              voice.evaluate().isEmpty || tester.getRect(voice).top > field;
          if (isBelow) {
            expect(voice, findsOneWidget, reason: 'the view keeps it');
            expect(find.byType(AppPlayingBar), findsOneWidget);
            return;
          }
        }
        fail('it never left');
      },
    );

    testWidgets(
      'is there on a phone, in the list and a chat',
      variant: _phone,
      (tester) async {
        final app = await open(tester, [
          spoken(const Duration(seconds: 42), time: _at(0)),
        ], size: phone);
        await app.tap(labelled('Play'));
        await app.tap(labelled('Back'));
        expect(find.byType(AppPlayingBar), findsOneWidget);
        await app.tap(find.text('Somewhere else'));
        expect(find.byType(AppPlayingBar), findsOneWidget);
      },
    );
  });

  group('a sound', () {
    testWidgets('plays in its row, with a line to move on', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        played(
          filed(
            'Rain on the hut.mp3',
            time: _at(0),
            kind: AttachmentKind.sound,
            duration: const Duration(seconds: 90),
          ),
          kind: AttachmentKind.sound,
          type: 'audio/mpeg',
        ),
      ]);
      final play = tester.getRect(labelled('Play'));
      expect(find.text('0:00 / 1:30'), findsOneWidget);
      // The player knows better than the sender.
      sound.length = const Duration(seconds: 60);
      await app.tap(labelled('Play'));
      expect(find.text('0:00 / 1:00'), findsOneWidget);
      expect(find.textContaining('1:30'), findsNothing);
      // A second press at the same place pauses it.
      expect(tester.getRect(labelled('Pause')), play);
      await tester.tapAt(tester.getCenter(find.byType(AppSlider)));
      await app.settle();
      expect(sound.calls.last, 'seek 30000');
      expect(find.byType(AppSpeedButton), findsNothing);
    });
  });

  group('recording', () {
    testWidgets('by a click, with a pause and a listen', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, []);
      expect(sound.microphone.calls, isEmpty, reason: 'nobody asked for it');
      await app.tap(labelled('Record a voice message'));
      await work(app);
      sound.microphone.speak(const Duration(seconds: 3));
      await app.settle();
      expect(find.text('0:03'), findsOneWidget);
      expect(labelled('Recording a voice message'), findsOneWidget);
      await app.tap(labelled('Pause recording'));
      expect(labelled('Recording paused'), findsOneWidget);
      sound.length = const Duration(seconds: 3);
      await app.tap(labelled('Play'));
      await work(app, () => sound.calls.contains('play'));
      await sound.playTo(const Duration(seconds: 1));
      expect(find.text('0:01 / 0:03'), findsOneWidget);
      await app.tap(labelled('Go on recording'));
      expect(sound.calls.last, 'close');
      sound.microphone.speak(const Duration(seconds: 2));
      await app.settle();
      expect(find.text('0:05'), findsOneWidget);
      await app.tap(labelled('Send the voice message'));
      await work(app, () => media.files.sent.isNotEmpty);
      final sent = media.files.sent.single;
      expect(sent.kind, AttachmentKind.voice);
      expect(sent.duration, const Duration(seconds: 5));
      expect(sent.waveform, hasLength(100));
      expect(sound.microphone.isOn, isFalse);
      expect(find.byType(AppVoiceRecorder), findsNothing);
      expect(find.text('0:05'), findsOneWidget, reason: 'its bubble');
    });

    testWidgets('by the mouse, and Esc discards at once', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, []);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(600, 300));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(labelled('Record a voice message')));
      await mouse.down(tester.getCenter(labelled('Record a voice message')));
      await mouse.up();
      await work(app);
      sound.microphone.speak(const Duration(seconds: 4));
      // Where the microphone was, there is another button now.
      await tester.pump(const Duration(seconds: 2));
      await app.settle();
      expect(find.text('Send the voice message'), findsNothing);
      // Not even a hand that trembles holds the key back.
      await mouse.moveBy(const Offset(1, 0));
      await tester.pump(const Duration(seconds: 1));
      await app.settle();
      expect(find.text('Send the voice message'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.escape);
      await work(app, () => find.text('Undo').tryEvaluate());
      expect(recorded(app).live, isNull);
      expect(sound.microphone.isOn, isFalse);
    });

    testWidgets('by the keyboard alone', variant: _mac, (tester) async {
      final app = await open(tester, []);
      await key(
        tester,
        LogicalKeyboardKey.keyR,
        with_: LogicalKeyboardKey.metaLeft,
        shift: true,
      );
      await work(app);
      sound.microphone.speak(const Duration(seconds: 1));
      await app.settle();
      await key(tester, LogicalKeyboardKey.space);
      expect(sound.microphone.calls.last, 'pause');
      await key(tester, LogicalKeyboardKey.escape);
      await work(app, () => recorded(app).live == null);
      await work(app, () => find.text('Voice message discarded').tryEvaluate());
      await app.tap(find.text('Undo'));
      expect(labelled('Voice message, not sent yet'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.enter);
      await work(app, () => media.files.sent.isNotEmpty);
      expect(media.files.sent.single.duration, const Duration(seconds: 1));
    });

    testWidgets('by a finger that lets go', variant: _phone, (tester) async {
      final app = await open(tester, [], size: phone);
      final button = tester.getCenter(labelled('Record a voice message'));
      final finger = await tester.startGesture(button);
      await work(app);
      sound.microphone.speak(const Duration(seconds: 2));
      await app.settle();
      expect(find.text('Slide to discard'), findsOneWidget);
      expect(media.files.sent, isEmpty);
      await finger.up(timeStamp: const Duration(seconds: 2));
      await work(app, () => media.files.sent.isNotEmpty);
      expect(media.files.sent.single.duration, const Duration(seconds: 2));
    });

    testWidgets('by a finger that slides up to lock', variant: _phone, (
      tester,
    ) async {
      final app = await open(tester, [], size: phone);
      final button = tester.getCenter(labelled('Record a voice message'));
      final finger = await tester.startGesture(button);
      await work(app);
      await finger.moveBy(const Offset(0, -30));
      await finger.moveBy(const Offset(0, -60));
      await app.settle();
      await finger.up(timeStamp: const Duration(seconds: 2));
      await app.settle();
      expect(labelled('Pause recording'), findsOneWidget);
      expect(media.files.sent, isEmpty);
      expect(sound.microphone.isOn, isTrue);
    });

    testWidgets('by a finger that slides away to discard', variant: _phone, (
      tester,
    ) async {
      final app = await open(tester, [], size: phone);
      final button = tester.getCenter(labelled('Record a voice message'));
      final finger = await tester.startGesture(button);
      await work(app);
      sound.microphone.speak(const Duration(seconds: 2));
      await finger.moveBy(const Offset(-60, 0));
      await finger.moveBy(const Offset(-60, 0));
      await work(app, () => find.text('Voice message discarded').tryEvaluate());
      await finger.up(timeStamp: const Duration(seconds: 3));
      await app.settle();
      expect(media.files.sent, isEmpty);
      expect(sound.microphone.isOn, isFalse);
      expect(find.text('Undo'), findsOneWidget);
    });

    testWidgets('and sends nothing by a doubtful finger', variant: _phone, (
      tester,
    ) async {
      final app = await open(tester, [], size: phone);
      Future<TestGesture> hold() async {
        sound.microphone.calls.clear();
        final finger = await tester.startGesture(
          tester.getCenter(labelled('Record a voice message')),
        );
        await work(app);
        sound.microphone.speak(const Duration(seconds: 2));
        await app.settle();
        return finger;
      }

      Future<void> discarded() async {
        await work(app, () => find.text('Undo').tryEvaluate());
        expect(recorded(app).live, isNull);
        expect(media.files.sent, isEmpty);
      }

      // A thumb that rolls up before it slides away.
      var finger = await hold();
      await finger.moveBy(const Offset(-4, -14));
      await finger.moveBy(const Offset(-60, 10));
      await finger.moveBy(const Offset(-80, 0));
      await discarded();
      await finger.up(timeStamp: const Duration(seconds: 3));

      // Almost there is not there, and it is not sent either.
      finger = await hold();
      await finger.moveBy(const Offset(-50, 0));
      await finger.moveBy(const Offset(-55, 0));
      await finger.up(timeStamp: const Duration(seconds: 3));
      await app.settle();
      expect(labelled('Pause recording'), findsOneWidget);
      expect(sound.microphone.isOn, isTrue);
      await app.tap(labelled('Discard the voice message'));
      await discarded();
    });

    testWidgets('and never sends what ended without the finger', (
      tester,
    ) async {
      final app = await open(tester, [], size: phone);
      final button = tester.getCenter(labelled('Record a voice message'));
      for (final isCall in [true, false]) {
        final finger = await tester.startGesture(button);
        await work(app);
        sound.microphone.speak(const Duration(seconds: 2));
        if (isCall) {
          sound.microphone.interrupt();
        } else {
          for (var i = 0; i < 15; i++) {
            sound.microphone.speak(const Duration(minutes: 1));
          }
        }
        await app.settle();
        expect(labelled('Recording paused'), findsOneWidget);
        await finger.up(timeStamp: const Duration(seconds: 5));
        await app.settle();
        expect(media.files.sent, isEmpty);
        expect(recorded(app).live, isNotNull);
        await app.tap(labelled('Discard the voice message'));
        if (!isCall) await app.press('Discard');
        await work(app, () => recorded(app).live == null);
        await work(app, () => find.text('Undo').tryEvaluate());
      }
    }, variant: _phone);

    testWidgets('by a short touch, which locks at once', variant: _phone, (
      tester,
    ) async {
      final app = await open(tester, [], size: phone);
      await tester.tap(labelled('Record a voice message'));
      await work(app);
      expect(labelled('Pause recording'), findsOneWidget);
    });

    testWidgets(
      'is not sent by the finger that answered the system',
      variant: _phone,
      (tester) async {
        final app = await open(tester, [], size: phone);
        final asking = sound.microphone.asking = Completer();
        final button = tester.getCenter(labelled('Record a voice message'));
        final finger = await tester.startGesture(button);
        await app.settle();
        await finger.cancel();
        asking.complete();
        await work(app);
        sound.microphone.speak(const Duration(seconds: 1));
        await app.settle();
        expect(media.files.sent, isEmpty);
        expect(labelled('Pause recording'), findsOneWidget);
      },
    );

    testWidgets('says a refusal with a way on', variant: _mac, (tester) async {
      final app = await open(tester, []);
      sound.microphone.isAllowed = false;
      await app.tap(labelled('Record a voice message'));
      expect(find.textContaining('microphone is not allowed'), findsOneWidget);
      expect(find.byType(AppVoiceRecorder), findsNothing);
      await app.tap(find.text('Open settings'));
      expect(app.files.calls.last, 'microphone settings');
      sound.microphone
        ..isAllowed = true
        ..isThere = false;
      await app.tap(labelled('Record a voice message'));
      await work(app, () => recorded(app).live == null);
      expect(find.textContaining('No microphone is available'), findsOneWidget);
    });

    testWidgets('waits in its chat when somebody goes away', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, []);
      await app.tap(labelled('Record a voice message'));
      await work(app);
      sound.microphone.speak(const Duration(seconds: 12));
      await tester.pump();
      await app.tap(find.text('Somewhere else'));
      expect(sound.microphone.isOn, isFalse);
      await work(app, () => recorded(app).kept.isNotEmpty);
      expect(media.files.sent, isEmpty);
      expect(find.textContaining('Voice message · 0:12'), findsOneWidget);
      await app.tap(find.text('Harz in January'));
      expect(labelled('Voice message, not sent yet'), findsOneWidget);
      expect(find.text('0:12'), findsOneWidget);
    });

    testWidgets('leaves the field free while it waits', variant: _phone, (
      tester,
    ) async {
      final app = await open(tester, [], size: phone);
      final field = find.byType(EditableText).hitTestable();
      await app.tap(labelled('Record a voice message'));
      await work(app);
      sound.microphone.speak(const Duration(seconds: 12));
      await app.settle();
      expect(field, findsNothing);
      await app.tap(labelled('Back'));
      await work(app, () => find.textContaining('· 0:12').tryEvaluate());
      await app.tap(find.text('Harz in January'));
      expect(find.text('Voice message, not sent yet'), findsOneWidget);
      expect(find.text('0:12'), findsOneWidget);
      await tester.enterText(field, 'I am late');
      await app.settle();
      await app.tap(labelled('Back'));
      expect(
        find.textContaining('Voice message · 0:12 · I am late'),
        findsOneWidget,
      );
      await app.tap(find.text('Harz in January'));
      await app.tap(labelled('Send'));
      expect(media.timeline.calls.last, contains('I am late'));
      expect(find.text('Voice message, not sent yet'), findsOneWidget);
      await app.tap(labelled('Send the voice message'));
      await work(app, () => media.files.sent.isNotEmpty);
      await app.settle();
      expect(find.text('Voice message, not sent yet'), findsNothing);
    });

    testWidgets('comes back after a look elsewhere', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, []);
      await app.tap(labelled('Record a voice message'));
      await work(app);
      sound.microphone.speak(const Duration(seconds: 20));
      await app.settle();
      await app.tap(labelled('Discard the voice message'));
      await work(app, () => find.text('Undo').tryEvaluate());
      await tester.tap(find.text('Somewhere else'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Undo'), findsNothing);
      await tester.tap(find.text('Harz in January'));
      await app.settle();
      await app.tap(find.text('Undo'));
      expect(find.text('0:20'), findsOneWidget);
      expect(labelled('Voice message, not sent yet'), findsOneWidget);
    });

    testWidgets('asks before minutes are thrown away', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, []);
      await key(
        tester,
        LogicalKeyboardKey.keyR,
        with_: LogicalKeyboardKey.metaLeft,
        shift: true,
      );
      await work(app);
      for (var i = 0; i < 5; i++) {
        sound.microphone.speak(const Duration(minutes: 1));
      }
      await app.settle();
      await key(tester, LogicalKeyboardKey.escape);
      await app.settle();
      expect(find.text('You spoke for 5:00.'), findsOneWidget);
      expect(sound.microphone.calls.last, 'pause');
      // The keyboard is on the harmless answer.
      await key(tester, LogicalKeyboardKey.enter);
      await app.settle();
      expect(labelled('Recording paused'), findsOneWidget);
      expect(labelled('Go on recording'), findsOneWidget);
      await app.tap(labelled('Discard the voice message'));
      await app.press('Discard');
      await work(app, () => find.text('Undo').tryEvaluate());
      expect(recorded(app).live, isNull);
    });

    testWidgets('waits until the one before is on its way', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, []);
      await app.tap(labelled('Record a voice message'));
      await work(app);
      sound.microphone.speak(const Duration(seconds: 4));
      await app.settle();
      final waiting = Completer<void>();
      media.files.delay = waiting.future;
      await app.tap(labelled('Send the voice message'));
      sound.microphone.calls.clear();
      Future<void> shortcut() => key(
        tester,
        LogicalKeyboardKey.keyR,
        with_: LogicalKeyboardKey.metaLeft,
        shift: true,
      );
      await shortcut();
      await app.settle();
      expect(sound.microphone.calls, isEmpty);
      // Also from another look at the chat, which is left while it goes out.
      await app.tap(find.text('Somewhere else'));
      await app.tap(find.text('Harz in January'));
      await shortcut();
      await app.settle();
      expect(sound.microphone.calls, isEmpty);
      waiting.complete();
      await work(app, () => media.files.sent.isNotEmpty);
      await app.settle();
      expect(recorded(app).kept, isEmpty);
      await shortcut();
      await work(app);
    });

    testWidgets(
      'is there again after the lock, and never sent',
      variant: _mac,
      (tester) async {
        final app = await open(tester, []);
        await app.tap(labelled('Record a voice message'));
        await work(app);
        sound.microphone.speak(const Duration(seconds: 4));
        await tester.pump();
        final before = media;
        app.newAccount = () => MediaChat.of([]).account;
        final microphone = sound.microphone;
        await app.lock();
        expect(microphone.isOn, isFalse);
        expect(before.files.sent, isEmpty);
        await app.unlock();
        await app.settle();
        expect(labelled('Voice message, not sent yet'), findsOneWidget);
        expect(find.text('0:04'), findsOneWidget);
        await app.tap(labelled('Discard the voice message'));
        expect(recorded(app).kept, isEmpty);
      },
    );

    testWidgets(
      'rests for a call, and keeps the text of the draft',
      variant: _mac,
      (tester) async {
        final app = await open(tester, []);
        await app.tap(labelled('Record a voice message'));
        await work(app);
        sound.microphone
          ..speak(const Duration(seconds: 1))
          ..interrupt();
        await app.settle();
        expect(labelled('Recording paused'), findsOneWidget);
        expect(labelled('Go on recording'), findsOneWidget);
      },
    );

    testWidgets('gives way to the text', variant: _mac, (tester) async {
      final app = await open(tester, []);
      await tester.enterText(find.byType(EditableText).last, 'Words');
      await app.settle();
      expect(labelled('Record a voice message'), findsNothing);
      expect(labelled('Send'), findsOneWidget);
    });

    testWidgets('says the limit before it is reached', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, []);
      await app.tap(labelled('Record a voice message'));
      await work(app);
      for (var i = 0; i < 14; i++) {
        sound.microphone.speak(const Duration(minutes: 1));
      }
      await app.settle();
      expect(find.textContaining('1:00 left for this'), findsOneWidget);
      sound.microphone.speak(const Duration(seconds: 61));
      await app.settle();
      expect(find.textContaining('the longest a voice'), findsOneWidget);
      expect(find.text('15:00'), findsOneWidget);
      expect(labelled('Go on recording'), findsNothing);
      expect(labelled('Send the voice message'), findsOneWidget);
    });
  });

  testWidgets('a chat to read only can be left again', variant: _mac, (
    tester,
  ) async {
    final app = await open(tester, [], opens: false);
    app.account.timelines['z']!.rights = const ChatRights();
    await app.tap(find.text('Somewhere else'));
    expect(labelled('Record a voice message'), findsNothing);
    await app.tap(find.text('Harz in January'));
    expect(tester.takeException(), isNull);
    expect(labelled('Record a voice message'), findsOneWidget);
  });

  group('a film', () {
    MediaMessage film() => played(
      filed(
        'Snow.mp4',
        time: _at(0),
        kind: AttachmentKind.video,
        duration: const Duration(seconds: 20),
      ),
      kind: AttachmentKind.video,
      type: 'video/mp4',
    );

    Future<AppTester> begun(WidgetTester tester) async {
      final app = await open(tester, [film()]);
      sound
        ..length = const Duration(seconds: 20)
        ..size = const Size(1280, 720);
      await app.tap(find.text('Snow.mp4'));
      return app;
    }

    testWidgets('plays, with keys and its sound on and off', variant: _mac, (
      tester,
    ) async {
      final app = await begun(tester);
      expect(sound.calls, contains('play'));
      expect(find.byType(Texture), findsOneWidget);
      await key(tester, LogicalKeyboardKey.arrowRight);
      await app.settle();
      expect(sound.calls.last, 'seek 5000');
      await key(tester, LogicalKeyboardKey.keyM);
      expect(sound.calls.last, 'mute true');
      expect(labelled('Sound on'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.space);
      await app.settle();
      expect(sound.calls.last, 'pause');
      await key(tester, LogicalKeyboardKey.escape);
      await app.settle();
      expect(sound.calls.last, 'close');
    });

    ChosenFile chosen(String name) => ChosenFile.ofBytes(
      name,
      Uint8List.fromList([
        0,
        0,
        0,
        24,
        ...'ftypisom'.codeUnits,
        ...Uint8List(900),
      ]),
    );

    Future<void> send(AppTester app) async {
      await app.tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await app.tester.sendKeyEvent(LogicalKeyboardKey.keyO);
      await app.tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await app.until(() => find.text('Send').evaluate().isNotEmpty);
    }

    testWidgets('goes out with a picture and its length', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [film()]);
      sound
        ..length = const Duration(seconds: 20)
        ..size = const Size(1280, 720)
        ..picture = [AppColors.light.signal, AppColors.light.lane3];
      app.files.chosen = PickedFiles([chosen('Hut.mp4')]);
      await send(app);
      await app.until(
        () => find.textContaining('0:20 · ').evaluate().isNotEmpty,
      );
      expect(sound.calls, isNot(contains('play')));
      final sent = app.account.timelines['g']!.attachments.sent;
      await app.press('Send');
      await app.until(() => sent.isNotEmpty);
      final file = sent.single;
      expect(file.duration, const Duration(seconds: 20));
      expect((file.width, file.height), (1280, 720));
      expect((file.preview!.width, file.preview!.height), (800, 450));
      expect(file.preview!.bytes.take(2), [0xFF, 0xD8]);
      expect(file.blurhash, isNotEmpty);
      // The film itself is what was chosen.
      expect(file.isCleaned, isFalse);
    });

    testWidgets('goes out without them if it does not play', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [film()]);
      sound.reason = 'unsupported';
      app.files.chosen = PickedFiles([chosen('Hut.mp4')]);
      await send(app);
      final sent = app.account.timelines['g']!.attachments.sent;
      await app.press('Send');
      await app.until(() => sent.isNotEmpty);
      expect(sent.single.preview, isNull);
      expect(sent.single.duration, isNull);
    });

    testWidgets('hides its controls until somebody moves', variant: _mac, (
      tester,
    ) async {
      await begun(tester);
      double shown() => tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byType(AppPlayerBar),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(600, 300));
      await mouse.moveBy(const Offset(5, 5));
      await tester.pump();
      expect(shown(), 1);
      for (var i = 0; i < 28; i++) {
        await sound.playTo(Duration(milliseconds: 100 * i));
      }
      expect(shown(), 0);
      await mouse.moveBy(const Offset(5, 5));
      await tester.pump();
      await tester.pump();
      expect(shown(), 1);
    });

    testWidgets('says at once that Windows is not there yet', variant: _pc, (
      tester,
    ) async {
      final app = await open(tester, [film()]);
      await app.tap(find.text('Snow.mp4'));
      expect(find.textContaining('cannot play anything'), findsOneWidget);
    });

    testWidgets('that cannot be played says so', variant: _mac, (tester) async {
      final app = await open(tester, [film()]);
      sound.reason = 'unsupported';
      await app.tap(find.text('Snow.mp4'));
      expect(find.textContaining('cannot play this format'), findsOneWidget);
    });
  });
}

ProviderContainer _container(AppTester app) => ProviderScope.containerOf(
  app.tester.element(find.byType(AppComposer).first),
);

extension on Message {
  MediaMessage get asMedia =>
      (message: this, files: const {}, states: const {});
}
