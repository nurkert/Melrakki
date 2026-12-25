// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Voice messages, sounds and films in every state, in the looks of
// screens_test.dart, which also says how to see the pictures.
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/playing.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';
import 'support/media_chat.dart';
import 'support/sample_pictures.dart';

void main() {
  setUpAll(loadPictureFont);
  for (final look in looks) {
    _screens(look);
  }
}

void _screens(Look look) {
  final german = look.locale.languageCode == 'de';
  String t(String en, String de) => german ? de : en;
  final isDesktop = look.size == desktop;
  final platform = TargetPlatformVariant.only(
    isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
  );
  final play = t('Play', 'Abspielen');
  final record = t('Record a voice message', 'Sprachnachricht aufnehmen');
  DateTime at(int seconds) =>
      DateTime.now().add(Duration(minutes: 5, seconds: seconds));
  Finder labelled(String label) => find.bySemanticsLabel(label);

  Future<AppTester> open(
    WidgetTester tester,
    Future<List<MediaMessage>> Function() messages,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.sound = FakeSound(tester);
    final media = MediaChat.of((await tester.runAsync(messages))!);
    media.account.chats = [
      ...media.account.chats,
      chat(
        'z',
        name: t('Choir', 'Chor'),
        last: message(t('See you at eight', 'Bis um acht'), time: at(0)),
      ),
    ];
    media.account.timelines['z'] = FakeTimeline([
      message(t('See you at eight', 'Bis um acht'), time: at(0)),
      message(
        t('Rehearsal is in the big hall', 'Die Probe ist im großen Saal'),
        sender: anna,
        time: at(-60),
      ),
    ]);
    app.account = media.account;
    await app.start(
      locale: look.locale,
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
    );
    await app.unlock();
    await app.tap(find.text('Harz in January'));
    await _decode(app);
    return app;
  }

  Future<List<MediaMessage>> voices() async => [
    spoken(
      const Duration(seconds: 9),
      time: at(60),
      sender: anna,
      delivery: Delivery.failed,
      seed: 5,
    ),
    spoken(const Duration(minutes: 1, seconds: 12), time: at(50), seed: 3),
    spoken(const Duration(seconds: 42), time: at(40), sender: anna, seed: 2),
    spoken(const Duration(seconds: 27), time: at(30), sender: ben, seed: 4),
    (
      message: message(
        t('I will tell you on the way', 'Ich erzähl es dir unterwegs'),
        time: at(20),
      ),
      files: const {},
      states: const {},
    ),
    played(
      filed(
        t('Rain on the hut.mp3', 'Regen auf der Hütte.mp3'),
        time: at(10),
        kind: AttachmentKind.sound,
        duration: const Duration(seconds: 90),
      ),
      kind: AttachmentKind.sound,
      type: 'audio/mpeg',
    ),
  ];

  Playing playing(AppTester app) =>
      ProviderScope.containerOf(app.tester.element(find.byType(AppComposer)))
          .read(playingProvider.notifier);

  group(look.name, () {
    testWidgets('voice messages', variant: platform, (tester) async {
      final app = await open(tester, voices);
      await app.picture('1-voices-${look.name}');
      final oldest = find.descendant(
        of: find.byType(AppFileRow),
        matching: labelled(play),
      );
      Future<void> show(Finder message) async {
        // Out from below the title or the field.
        for (var i = 0; i < 40; i++) {
          final seen = message.evaluate().isEmpty
              ? 0.0
              : tester.getCenter(message).dy;
          if (seen > 160 && seen < look.size.height - 160) return;
          final by = seen > 160 ? -60.0 : 60.0;
          await tester.drag(find.byType(CustomScrollView), Offset(0, by));
          await app.settle();
        }
      }

      await show(oldest);
      // The one of Ben, and the sound was heard to a place before.
      await app.tap(oldest);
      await app.sound!.playTo(const Duration(seconds: 31));
      await app.picture('2-sound-${look.name}');
      app.sound!.length = const Duration(seconds: 27);
      final voice = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is AppVoiceMessage && w.time.contains('0:27'),
        ),
        matching: labelled(play),
      );
      await show(voice);
      await app.tap(voice);
      await app.sound!.playTo(const Duration(seconds: 11));
      await app.picture('3-playing-${look.name}');
      await app.tap(find.byType(AppSpeedButton));
      app.sound!.reason = 'unsupported';
      await show(oldest);
      await app.tap(oldest);
      await app.settle();
      await app.picture('4-problem-${look.name}');
      playing(app).stop();
      await app.settle();
    });

    testWidgets('the bar', variant: platform, (tester) async {
      final app = await open(tester, voices);
      await app.tap(labelled(play).at(1));
      await app.sound!.playTo(const Duration(seconds: 14));
      if (isDesktop) {
        await app.tap(find.text(t('Choir', 'Chor')));
        await app.picture('5-bar-${look.name}');
      } else {
        await app.tap(labelled(t('Back', 'Zurück')));
        await app.picture('5-bar-${look.name}');
        await app.tap(find.text(t('Choir', 'Chor')));
        await app.picture('6-bar-${look.name}');
      }
    });

    testWidgets('recording', variant: platform, (tester) async {
      final app = await open(tester, voices);
      final microphone = app.sound!.microphone;
      if (!isDesktop) {
        final finger = await tester.startGesture(
          tester.getCenter(labelled(record)),
        );
        await app.until(() => microphone.isOn);
        microphone.speak(const Duration(seconds: 7));
        await app.settle();
        await app.picture('7-held-${look.name}');
        await finger.moveBy(const Offset(0, -30));
        await finger.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 50));
        await app.picture('8-locking-${look.name}');
        await finger.moveBy(const Offset(0, -40));
        await finger.up();
      } else {
        await app.tap(labelled(record));
        await app.until(() => microphone.isOn);
        microphone.speak(const Duration(seconds: 7));
      }
      await app.settle();
      await app.picture('9-recording-${look.name}');
      await app.tap(labelled(t('Pause recording', 'Aufnahme anhalten')));
      await app.picture('10-resting-${look.name}');
      app.sound!.length = const Duration(seconds: 7);
      await app.tap(
        find.descendant(
          of: find.byType(AppVoiceRecorder),
          matching: labelled(play),
        ),
      );
      await app.until(() => app.sound!.calls.contains('play'));
      await app.sound!.playTo(const Duration(seconds: 3));
      await app.picture('11-listening-${look.name}');
      if (isDesktop) {
        await app.tap(find.text(t('Choir', 'Chor')));
        await app.until(
          () => find.textContaining('0:07').evaluate().isNotEmpty,
        );
        await app.picture('12-kept-${look.name}');
      } else {
        await app.tap(labelled(t('Back', 'Zurück')));
        await app.until(
          () => find.textContaining('· 0:07').evaluate().isNotEmpty,
        );
        await app.picture('12-kept-${look.name}');
      }
      await app.tap(find.text('Harz in January'));
      await app.picture('20-waiting-${look.name}');
      await app.tap(
        labelled(t('Discard the voice message', 'Sprachnachricht verwerfen')),
      );
      await app.until(
        () => find.text(t('Undo', 'Rückgängig')).evaluate().isNotEmpty,
      );
      await app.picture('13-discarded-${look.name}');
      microphone.isAllowed = false;
      await tester.pump(const Duration(seconds: 6));
      await app.settle();
      await app.tap(labelled(record));
      await app.settle();
      await app.picture('14-refused-${look.name}');
      microphone.isAllowed = true;
      await app.tap(labelled(record));
      await app.until(() => microphone.isOn);
      for (var i = 0; i < 14; i++) {
        microphone.speak(const Duration(minutes: 1));
      }
      microphone.speak(const Duration(seconds: 18));
      await app.settle();
      await app.picture('15-near-the-end-${look.name}');
      await app.tap(
        labelled(t('Discard the voice message', 'Sprachnachricht verwerfen')),
      );
      await app.picture('21-ask-${look.name}');
    });

    testWidgets('films', variant: platform, (tester) async {
      Future<MediaMessage> film() async => played(
        pictured(
          await sample(Scene.snow, 1280, 720),
          time: at(0),
          content: AttachmentContent(
            kind: AttachmentKind.video,
            name: 'Snow.mp4',
            type: 'video/mp4',
            width: 1280,
            height: 720,
            duration: const Duration(seconds: 48),
            size: 8000000,
            hasPreview: true,
          ),
        ),
        kind: AttachmentKind.video,
        type: 'video/mp4',
      );
      final app = await open(tester, () async => [await film()]);
      await app.picture('16-film-${look.name}');
      app.sound!
        ..length = const Duration(seconds: 48)
        ..size = const Size(1280, 720);
      await app.tap(find.byType(AppPictureButton));
      await app.sound!.playTo(const Duration(seconds: 19));
      await _decode(app);
      await app.sound!.tell('paused');
      await app.settle();
      await app.picture('17-paused-${look.name}');
      await app.sound!.tell('failed', {'reason': 'unsupported'});
      await app.settle();
      await app.picture('18-unsupported-${look.name}');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      app.sound!.picture = [
        AppColors.light.telegram,
        AppColors.light.lane2,
        AppColors.light.lane3,
      ];
      final chosen = ChosenFile.ofBytes(
        t('Up to the hut.mp4', 'Aufstieg zur Hütte.mp4'),
        Uint8List.fromList([
          ...[0, 0, 0, 24],
          ...'ftypisom'.codeUnits,
          ...Uint8List(9000000),
        ]),
      );
      app.files.chosen = PickedFiles([chosen]);
      await app.tap(labelled(t('Attach', 'Anhängen')));
      if (!isDesktop) await app.tap(find.text(t('Files', 'Dateien')));
      await app.until(
        () => find.textContaining('0:48 · ').evaluate().isNotEmpty,
      );
      await app.settle();
      await app.picture('19-send-film-${look.name}');
    });
  });
}

/// Pictures are opened outside the time of a test.
Future<void> _decode(AppTester app) async {
  for (var i = 0; i < 12; i++) {
    await app.tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await app.tester.pump(const Duration(milliseconds: 20));
  }
  await app.settle();
}
