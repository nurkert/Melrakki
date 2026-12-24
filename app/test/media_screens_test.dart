// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pictures and files in every state, in the looks of screens_test.dart, which
// also says how to see the pictures.
import 'package:app/src/media/attachment_dialog.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/send_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_attachments.dart';
import 'support/media_chat.dart';
import 'support/sample_pictures.dart';

void main() {
  setUpAll(loadPictureFont);

  for (final look in looks) {
    _pictures(look);
  }
}

void _pictures(Look look) {
  final german = look.locale.languageCode == 'de';
  String t(String en, String de) => german ? de : en;
  final isDesktop = look.size == desktop;
  final platform = TargetPlatformVariant.only(
    isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
  );
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int seconds) => noon.add(Duration(seconds: seconds));

  Future<AppTester> open(
    WidgetTester tester,
    Future<List<MediaMessage>> Function() messages, {
    void Function(MediaChat chat)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final chat = MediaChat.of((await tester.runAsync(messages))!);
    prepare?.call(chat);
    app.account = chat.account;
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

  Future<List<MediaMessage>> talk() async => [
    pictured(
      await sample(Scene.evening, 600, 1000),
      sender: anna,
      time: at(400),
      content: described(
        await sample(Scene.evening, 600, 1000),
        caption: t(
          'This was the view from the ridge just before we turned back.',
          'So sah es oben am Grat aus, kurz bevor wir umgekehrt sind.',
        ),
      ),
      reactions: [
        Reaction('❤️', [person(ben), person(mira)], isMine: false),
      ],
    ),
    filed('Hut booking and packing list for January 2026.pdf', time: at(300)),
    for (final (i, scene) in [
      Scene.snow,
      Scene.forest,
      Scene.lake,
      Scene.dunes,
      Scene.evening,
    ].indexed.toList().reversed)
      pictured(
        await sample(scene, i.isEven ? 900 : 600, i.isEven ? 600 : 800),
        time: at(200 + i),
        content: described(
          await sample(scene, i.isEven ? 900 : 600, i.isEven ? 600 : 800),
          caption: i == 0 ? t('The best of today', 'Das Beste von heute') : '',
        ),
      ),
    pictured(await sample(Scene.lake, 1200, 800), sender: ben, time: at(100)),
  ];

  group(look.name, () {
    testWidgets('pictures in a chat', variant: platform, (tester) async {
      final app = await open(tester, talk);
      await app.picture('1-chat-${look.name}');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 420));
      await app.settle();
      await _decode(app);
      await app.picture('2-album-${look.name}');
    });

    testWidgets('files and what can be wrong', variant: platform, (
      tester,
    ) async {
      final app = await open(
        tester,
        () async => [
          filed('setup.exe', time: at(520), size: 48000000),
          filed(
            'voice.ogg',
            kind: AttachmentKind.voice,
            duration: const Duration(seconds: 42),
            size: 91000,
            time: at(510),
            sender: ben,
          ),
          filed(
            t('Rental contract.docx', 'Mietvertrag.docx'),
            time: at(450),
            size: 1240000,
            sender: anna,
            caption: t('Please have a look', 'Schau bitte mal drüber'),
          ),
          filed(
            'maps.zip',
            time: at(400),
            size: 61000000,
            states: {
              AttachmentPart.full: const AttachmentStatus(
                progress: AttachmentProgress(38, 100),
              ),
            },
          ),
          filed(
            'notes.txt',
            time: at(395),
            size: 900,
            states: {
              AttachmentPart.full: const AttachmentStatus(
                problem: AttachmentProblem.missing,
              ),
            },
          ),
          filed(
            'invoice.pdf',
            time: at(300),
            sender: ben,
            cameUnencrypted: true,
          ),
        ],
      );
      await app.picture('3-files-${look.name}');
      await app.tap(find.textContaining('setup.exe').last);
      expect(find.byType(AttachmentDialog), findsOneWidget);
      await app.picture('4-program-${look.name}');
    });

    testWidgets('states of a picture', variant: platform, (tester) async {
      final app = await open(tester, () async {
        final lake = await sample(Scene.lake, 1200, 800);
        final forest = await sample(Scene.forest, 1200, 800);
        final dunes = await sample(Scene.dunes, 1200, 800);
        return [
          pictured(
            forest,
            sender: anna,
            time: at(900),
            delivery: Delivery.failed,
            states: {
              AttachmentPart.full: const AttachmentStatus(
                problem: AttachmentProblem.tooLarge,
              ),
            },
          ),
          pictured(
            dunes,
            sender: anna,
            time: at(800),
            delivery: Delivery.sending,
            content: described(dunes, caption: t('On its way', 'Unterwegs')),
            states: {
              AttachmentPart.full: const AttachmentStatus(
                progress: AttachmentProgress(62, 100),
              ),
            },
          ),
          pictured(
            lake,
            time: at(700),
            states: {
              AttachmentPart.preview: const AttachmentStatus(
                problem: AttachmentProblem.unreachable,
              ),
            },
          ),
          pictured(
            lake,
            time: at(600),
            sender: ben,
            content: described(lake, size: 14300000, hasPreview: false),
          ),
          pictured(
            dunes,
            time: at(500),
            content: described(dunes, cameUnencrypted: true),
          ),
        ];
      }, prepare: (chat) => chat.files.problem = null);
      app.account.timelines['g']!.attachments.problem =
          AttachmentProblem.unreachable;
      await app.picture('5-states-${look.name}');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 560));
      await app.settle();
      await _decode(app);
      await app.picture('6-states-${look.name}');
    });

    testWidgets('long, wide, small and moving', variant: platform, (
      tester,
    ) async {
      final app = await open(tester, () async {
        final film = await sample(Scene.snow, 1200, 675);
        return [
          pictured(await sample(Scene.dunes, 60, 60), time: at(900)),
          pictured(
            film,
            time: at(800),
            sender: ben,
            content: described(
              film,
              kind: AttachmentKind.video,
              duration: const Duration(minutes: 1, seconds: 24),
              size: 31000000,
            ),
          ),
          pictured(await sample(Scene.lake, 1600, 300), time: at(700)),
          pictured(
            await sample(Scene.forest, 400, 1800),
            sender: anna,
            time: at(600),
          ),
        ];
      });
      await app.picture('7-forms-${look.name}');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 480));
      await app.settle();
      await _decode(app);
      await app.picture('8-forms-${look.name}');
    });

    testWidgets('one in large', variant: platform, (tester) async {
      final app = await open(tester, talk);
      await tester.tap(find.byType(AppPicture).hitTestable().last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      await app.picture('9-opening-${look.name}');
      await _decode(app);
      await app.picture('10-large-${look.name}');
    });

    testWidgets('problems in large', variant: platform, (tester) async {
      final app = await open(tester, () async {
        final dunes = await sample(Scene.dunes, 1200, 800);
        return [
          (
            message: message(
              '',
              time: at(500),
              content: described(dunes, hasPreview: false),
            ),
            files: {AttachmentPart.full: FakeFile(Uint8List(300))},
            states: const {},
          ),
          pictured(
            dunes,
            time: at(400),
            content: described(dunes, cameUnencrypted: true),
          ),
        ];
      });
      app.account.timelines['g']!.attachments.problem =
          AttachmentProblem.unreachable;
      await app.picture('14-broken-${look.name}');
      await app.tap(find.byType(AppPicture).last);
      await _decode(app);
      await app.picture('15-small-${look.name}');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await app.settle();
      await _decode(app);
      await app.picture('16-problem-${look.name}');
    });

    testWidgets('before sending', variant: platform, (tester) async {
      final app = await open(tester, talk);
      final timeline = app.account.timelines['g']!;
      timeline.attachments.limit = 50000000;
      final pictures = await tester.runAsync(
        () async => [
          for (final (scene, name) in [
            (Scene.lake, 'IMG_2041.png'),
            (Scene.dunes, 'IMG_2042.png'),
          ])
            ChosenFile.ofBytes(name, await paintedPng(scene, 1200, 800)),
        ],
      );
      app.files.chosen = PickedFiles([pictures!.first]);
      await _attach(app, t('Files', 'Dateien'), isDesktop: isDesktop);
      await _decode(app);
      expect(find.byType(SendDialog), findsOneWidget);
      await app.picture('11-send-${look.name}');
      app.files.chosen = PickedFiles([
        pictures.last,
        ChosenFile.ofBytes(
          t('Rental contract.pdf', 'Mietvertrag.pdf'),
          Uint8List(1400000),
        ),
        ChosenFile.ofBytes('film.mov', Uint8List(64000000)),
      ], unreadable: 1);
      await app.tap(
        find.widgetWithText(AppButton, t('Add more', 'Mehr hinzufügen')),
      );
      if (!isDesktop) await app.tap(find.text(t('Files', 'Dateien')));
      await _decode(app);
      await app.picture('12-send-more-${look.name}');
    });

    if (isDesktop) {
      testWidgets('files over the window', variant: platform, (tester) async {
        final app = await open(tester, talk);
        app.drops.value = true;
        await app.settle();
        await app.picture('13-drop-${look.name}');
      });
    }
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

Future<void> _attach(
  AppTester app,
  String files, {
  required bool isDesktop,
}) async {
  await app.tap(
    find
        .descendant(
          of: find.byType(AppComposer),
          matching: find.byType(AppPressable),
        )
        .first,
  );
  if (!isDesktop) await app.tap(find.text(files));
}
