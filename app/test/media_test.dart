// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What can be done with pictures and files, and what is said about them.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/src/media/attachment_dialog.dart';
import 'package:app/src/media/attachment_picture.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/picture_store.dart';
import 'package:app/src/media/picture_viewer.dart';
import 'package:app/src/media/send_dialog.dart';
import 'package:app/src/media/system_files.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_attachments.dart';
import 'support/media_chat.dart';
import 'support/sample_pictures.dart';

final _noon = DateTime.now().copyWith(hour: 12, minute: 0, second: 0);
DateTime at(int seconds) => _noon.add(Duration(seconds: seconds));

void main() {
  late MediaChat chat;
  late Map<PictureSize, int> sizes;

  Future<AppTester> open(
    WidgetTester tester,
    Future<List<MediaMessage>> Function() messages, {
    void Function(MediaChat chat)? prepare,
    Size size = desktop,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    chat = MediaChat.of((await tester.runAsync(messages))!);
    prepare?.call(chat);
    app.account = chat.account;
    await app.start(size: size);
    await app.unlock();
    await app.tap(find.text('Harz in January'));
    await decode(app);
    return app;
  }

  Future<List<MediaMessage>> one() async => [
    pictured(await sample(Scene.lake, 1200, 800), time: at(0)),
  ];
  Future<List<MediaMessage>> album() async => [
    for (final (i, scene) in Scene.values.indexed.toList().reversed)
      pictured(
        await sample(scene, 900, 600),
        sender: anna,
        time: at(i),
        content: described(
          await sample(scene, 900, 600),
          caption: i == 0 ? 'all of them' : '',
        ),
      ),
  ];

  final tiles = find.descendant(
    of: find.byType(AppTimelineView),
    matching: find.byType(AttachmentPicture),
  );
  PicturePlaces places(AppTester app) =>
      (app.phase as Unlocked).content.read(picturePlacesProvider);
  final onLinux = TargetPlatformVariant.only(TargetPlatform.linux);
  final onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
  void test(String name, WidgetTesterCallback body) =>
      testWidgets(name, variant: onLinux, body);

  Future<void> key(
    AppTester app,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? held,
  }) async {
    if (held != null) await app.tester.sendKeyDownEvent(held);
    await app.tester.sendKeyEvent(key);
    if (held != null) await app.tester.sendKeyUpEvent(held);
    await app.settle();
  }

  group('a picture', () {
    test('has its size before anything is loaded', (tester) async {
      final app = await open(
        tester,
        one,
        prepare: (c) => c.files.stuckAt = const AttachmentProgress(1, 10),
      );
      final before = tester.getSize(tiles);
      expect(tester.widget<AppPicture>(picture(tiles)).image, isNull);
      chat.files.stuckAt = null;
      chat.files.set(
        chat.timeline.state.messages.first,
        AttachmentPart.preview,
        const AttachmentStatus(),
      );
      // It was stopped nowhere, so the ring says how to go on.
      await tester.runAsync(
        () => chat.files.load(
          chat.timeline.state.messages.first.id,
          AttachmentPart.preview,
        ),
      );
      await decode(
        app,
        until: () => tester.widget<AppPicture>(picture(tiles)).image != null,
      );
      expect(tester.widget<AppPicture>(picture(tiles)).image, isNotNull);
      expect(tester.getSize(tiles), before);
    });

    test('from a stranger waits for a press', (tester) async {
      final app = await open(
        tester,
        one,
        prepare: (c) => c.files.isWithStrangers = true,
      );
      expect(chat.files.calls, isEmpty);
      await app.tap(find.text('Load'));
      await decode(
        app,
        until: () => tester.widget<AppPicture>(picture(tiles)).image != null,
      );
      expect(chat.files.calls, ['load preview']);
      expect(tester.widget<AppPicture>(picture(tiles)).image, isNotNull);
    });

    test('says why it is not here, and tries again', (tester) async {
      final app = await open(
        tester,
        one,
        prepare: (c) => c.files.problem = AttachmentProblem.unreachable,
      );
      expect(find.textContaining('could not be reached'), findsOneWidget);
      chat.files.problem = null;
      await app.tap(find.text('Try again'));
      await decode(app);
      expect(find.textContaining('could not be reached'), findsNothing);
    });

    test('that is none is not drawn', (tester) async {
      await open(tester, () async {
        final lake = await sample(Scene.lake, 1200, 800);
        return [
          (
            message: message(
              '',
              time: at(0),
              content: described(lake, hasPreview: false),
            ),
            files: {AttachmentPart.full: FakeFile(Uint8List(300))},
            states: const {},
          ),
        ];
      });
      expect(find.textContaining('cannot be shown here'), findsOneWidget);
    });

    Future<List<MediaMessage>> broken() async {
      final lake = await sample(Scene.lake, 1200, 800);
      return [
        (
          message: message(
            '',
            time: at(0),
            content: described(lake, hasPreview: false),
          ),
          files: {AttachmentPart.full: FakeFile(Uint8List(300))},
          states: const {},
        ),
      ];
    }

    test('that is none is saved by the press that says so', (tester) async {
      final app = await open(tester, broken);
      // The words have a calm ground, whatever the colours behind them are.
      final card = AppTheme.of(tester.element(tiles)).colors.card;
      expect(
        find.descendant(
          of: tiles,
          matching: find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == card,
          ),
        ),
        findsOneWidget,
      );
      await app.tap(find.text('Save as …'));
      expect(app.files.calls.last, startsWith('save '));
      expect(find.byType(AppViewer), findsNothing);
      // The same way out in large.
      await app.tap(tiles);
      await decode(app);
      app.files.calls.clear();
      await app.tap(
        find.descendant(
          of: find.byType(AppPictureProblem).last,
          matching: find.text('Save as …'),
        ),
      );
      expect(app.files.calls.single, startsWith('save '));
    });

    testWidgets('that is none is shared on a phone', variant: onPhone, (
      tester,
    ) async {
      final app = await open(tester, broken, size: phone);
      expect(find.textContaining('You can still share it'), findsOneWidget);
      await app.tap(find.text('Share'));
      expect(app.files.calls.last, startsWith('share '));
    });

    test('that was too large goes out again only smaller', (tester) async {
      final app = await open(tester, () async {
        final lake = await sample(Scene.lake, 1200, 800);
        return [
          pictured(
            lake,
            sender: anna,
            time: at(0),
            content: described(lake, caption: 'the lake'),
            delivery: Delivery.failed,
            states: {
              AttachmentPart.full: AttachmentStatus(
                file: FakeFile(lake.full, kind: AttachmentKind.picture),
                problem: AttachmentProblem.tooLarge,
              ),
            },
          ),
        ];
      });
      final id = chat.timeline.state.messages.first.id;
      await tester.enterText(find.byType(EditableText).last, 'a draft');
      expect(find.text('Send again'), findsNothing);
      expect(
        find.descendant(of: tiles, matching: find.byType(AppPictureButton)),
        findsNothing,
      );
      await app.tap(find.text('Send smaller'));
      await decode(app);
      expect(
        tester.widget<SendDialog>(find.byType(SendDialog)).caption,
        'the lake',
      );
      expect(chat.timeline.calls, isNot(contains('cancel $id')));
      await app.press('Send');
      await decode(app, until: () => chat.files.sent.isNotEmpty);
      expect(chat.files.sent.single.caption, 'the lake');
      expect(chat.timeline.calls, contains('cancel $id'));
      expect(find.text('a draft'), findsOneWidget);
    });

    test('goes out again as the answer that it was', (tester) async {
      final app = await open(tester, () async {
        final lake = await sample(Scene.lake, 1200, 800);
        final asked = message('Where was that?', time: at(0));
        return [
          pictured(
            lake,
            sender: anna,
            time: at(1),
            delivery: Delivery.failed,
            states: {
              AttachmentPart.full: AttachmentStatus(
                file: FakeFile(lake.full, kind: AttachmentKind.picture),
                problem: AttachmentProblem.tooLarge,
              ),
            },
            replyTo: MessageReference(asked.id, ReferenceState.found, asked),
          ),
          (message: asked, files: const {}, states: const {}),
        ];
      });
      final asked = chat.timeline.state.messages.last.id;
      await app.tap(find.text('Send smaller'));
      await decode(app);
      await app.press('Send');
      await decode(app, until: () => chat.files.sent.isNotEmpty);
      expect(chat.files.calls, contains('send 1 > $asked'));
    });

    test('that was not sent can be sent again', (tester) async {
      final app = await open(tester, () async {
        final lake = await sample(Scene.lake, 1200, 800);
        return [
          pictured(
            lake,
            sender: anna,
            time: at(0),
            delivery: Delivery.failed,
            states: {
              AttachmentPart.full: const AttachmentStatus(
                problem: AttachmentProblem.unreachable,
              ),
            },
          ),
        ];
      });
      expect(find.textContaining('Not sent: no connection'), findsOneWidget);
      final id = chat.timeline.state.messages.first.id;
      await tester.tap(
        find.descendant(of: tiles, matching: find.byType(AppPictureButton)),
      );
      await app.settle();
      expect(chat.timeline.calls.last, 'retry $id');
      chat.timeline.answer = FakeAnswer.accepts;
    });

    test('moves only a while, and not with reduced motion', (tester) async {
      Future<List<MediaMessage>> gif() async => [
        (
          message: message(
            '',
            time: at(0),
            content: AttachmentContent(
              kind: AttachmentKind.picture,
              name: 'a.gif',
              type: 'image/gif',
              size: 900,
              width: 16,
              height: 16,
            ),
          ),
          files: {
            AttachmentPart.full: FakeFile(
              movingGif(),
              kind: AttachmentKind.picture,
              type: 'image/gif',
            ),
          },
          states: const {},
        ),
      ];
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await open(tester, gif);
      // The sign that it could move.
      expect(find.byType(AppPictureTag), findsOneWidget);
      final still = tester.widget<AppPicture>(picture(tiles)).image;
      await decode(app);
      expect(tester.widget<AppPicture>(picture(tiles)).image, same(still));
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
      await app.settle();
      await decode(app);
      expect(
        tester.widget<AppPicture>(picture(tiles)).image,
        isNot(same(still)),
      );
      for (var i = 0; i < 6; i++) {
        await decode(app);
      }
      expect(find.byType(AppPictureTag), findsOneWidget);
    });
  });

  group('an album', () {
    test('is one bubble, whose parts have names and their own menu', (
      tester,
    ) async {
      final app = await open(tester, album);
      expect(find.byType(AppBubble), findsOneWidget);
      expect(tiles, findsNWidgets(5));
      expect(find.text('all of them'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(find.bySemanticsLabel('Picture, 2 of 5'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('5 pictures.*all of them')),
        findsOneWidget,
      );
      semantics.dispose();
      await tester.tap(tiles.at(1), buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text('Delete'));
      expect(find.textContaining('Will be deleted'), findsOneWidget);
      expect(tiles, findsNWidgets(5));
      await app.tap(find.text('Undo'));
      // The keyboard can mean all of it.
      await tester.tap(find.text('all of them'), buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text('Delete all 5'));
      expect(find.textContaining('5 messages will be'), findsOneWidget);
      expect(tiles, findsNothing);
      await app.tap(find.text('Undo'));
    });

    test('lets the keyboard go from one to the next', (tester) async {
      final app = await open(tester, album);
      await key(app, LogicalKeyboardKey.keyK, held: LogicalKeyboardKey.altLeft);
      await key(app, LogicalKeyboardKey.arrowRight);
      await key(app, LogicalKeyboardKey.arrowRight);
      expect(
        tester.widgetList<AttachmentPicture>(tiles).map((t) => t.isChosen),
        [false, true, false, false, false],
      );
      await key(app, LogicalKeyboardKey.keyV, held: LogicalKeyboardKey.altLeft);
      expect(
        tester.widget<PictureViewer>(find.byType(PictureViewer)).messageKey,
        chat.timeline.state.messages[3].key,
      );
    });
  });

  group('in large', () {
    test('grows out of its place and goes back into it', (tester) async {
      final app = await open(tester, album);
      final place = tester.getRect(tiles.at(1));
      await tester.tap(tiles.at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      Rect large() => tester.getRect(
        find
            .descendant(
              of: find.byType(AppViewer),
              matching: find.byType(ClipRRect),
            )
            .first,
      );
      expect(large().center.dx, closeTo(place.center.dx, 40));
      await decode(app);
      expect(large().width, greaterThan(place.width * 2));
      expect(chat.files.calls, contains('load full'));
      await key(app, LogicalKeyboardKey.escape);
      expect(find.byType(AppViewer), findsNothing);
      expect(places(app).lifted, isNull);
    });

    test('goes on by key and button, and is answered', (tester) async {
      final app = await open(tester, album);
      await app.tap(tiles.at(1));
      await decode(app);
      final shown = [
        for (final m in chat.timeline.state.messages.reversed) m.key,
      ];
      expect(places(app).lifted, shown[1]);
      await key(app, LogicalKeyboardKey.arrowRight);
      expect(places(app).lifted, shown[2]);
      await tester.tap(find.bySemanticsLabel('Older picture'));
      await app.settle();
      expect(places(app).lifted, shown[1]);
      await key(app, LogicalKeyboardKey.keyA, held: LogicalKeyboardKey.altLeft);
      expect(find.byType(AppViewer), findsNothing);
      expect(find.byType(AppReplyBar), findsOneWidget);
    });

    test('is zoomed by the wheel and by keys', (tester) async {
      final app = await open(tester, one);
      await app.tap(tiles);
      await decode(app);
      final view = find.byType(AppViewer);
      Size size() => tester.getSize(
        find.descendant(of: view, matching: find.byType(ClipRRect)).first,
      );
      final fit = size();
      final mouse = TestPointer(1, PointerDeviceKind.mouse)
        ..hover(tester.getCenter(view));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -200)));
      await tester.pump();
      final zoomed = size();
      expect(zoomed.width, greaterThan(fit.width * 1.4));
      await key(app, LogicalKeyboardKey.numpadAdd);
      expect(size().width, greaterThan(zoomed.width * 1.4));
      await key(app, LogicalKeyboardKey.digit0);
      expect(size(), fit);
      // The same as commands, for the menu and for shortcuts of one's own.
      final registry = ActionScope.registryOf(tester.element(view));
      registry.run(AppAction.zoomIn);
      await app.settle();
      expect(size().width, greaterThan(fit.width * 1.4));
      registry.run(AppAction.zoomOut);
      await app.settle();
      expect(size().width, closeTo(fit.width, 1));
      registry.run(AppAction.zoomIn);
      await app.settle();
      registry.run(AppAction.zoomToFit);
      await app.settle();
      expect(size(), fit);
    });

    testWidgets('is put away by a finger', variant: onPhone, (tester) async {
      final app = await open(tester, album, size: phone);
      await app.tap(tiles.at(2));
      await decode(app);
      await tester.fling(find.byType(AppViewer), const Offset(-250, 0), 900);
      await app.settle();
      await app.settle();
      expect(
        places(app).lifted,
        chat.timeline.state.messages.reversed.toList()[3].key,
      );
      // Not far enough, so it comes back.
      await tester.drag(find.byType(AppViewer), const Offset(0, 30));
      await app.settle();
      expect(find.byType(AppViewer), findsOneWidget);
      await tester.fling(find.byType(AppViewer), const Offset(0, 300), 900);
      await app.settle();
      expect(find.byType(AppViewer), findsNothing);
    });

    test('leaves the screen with the lock', (tester) async {
      final app = await open(tester, one);
      await app.tap(tiles);
      await decode(app);
      await app.lock();
      expect(find.byType(AppViewer), findsNothing);
      expect(find.byType(AppPicture), findsNothing);
      expect(app.files.calls.last, 'forget');
    });

    test('is saved and opened elsewhere only on request', (tester) async {
      final app = await open(tester, one);
      await app.tap(tiles);
      await decode(app);
      expect(app.files.calls.toSet(), {'forget'});
      await tester.tap(find.bySemanticsLabel('Save as …'));
      await app.settle();
      expect(app.files.calls.last, 'save picture.jpg');
      expect(find.text('Saved'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Open in another app'));
      await app.settle();
      expect(find.textContaining('You see a copy'), findsOneWidget);
      app.files.handout = Handout.failed;
      await tester.tap(find.bySemanticsLabel('Open in another app'));
      await app.settle();
      expect(app.files.calls.last, 'open picture.jpg');
      expect(find.textContaining('could not be written'), findsOneWidget);
    });
  });

  group('in large', () {
    test(
      'a program that claims to be a picture is saved only after a warning',
      (tester) async {
        final app = await open(tester, () async {
          final lake = await sample(Scene.lake, 1200, 800);
          final shown = pictured(
            lake,
            time: at(0),
            content: described(lake, name: 'holiday.exe'),
          );
          return [
            (
              message: shown.message,
              files: {
                ...shown.files,
                AttachmentPart.full: FakeFile(
                  Uint8List.fromList('MZ, a program'.codeUnits),
                ),
              },
              states: shown.states,
            ),
          ];
        });
        bool isOut() => app.files.calls.any((c) => c != 'forget');
        await app.tap(tiles);
        await decode(app);
        // What can be seen stays free.
        expect(find.byType(AppPictureProblem), findsNothing);
        expect(find.textContaining('Only the small version'), findsOneWidget);
        for (final way in ['Save as …', 'Open in another app', 'Share']) {
          await tester.tap(find.bySemanticsLabel(way).first);
          await app.settle();
          expect(find.text('This is a program'), findsOneWidget, reason: way);
          expect(isOut(), isFalse, reason: way);
          await key(app, LogicalKeyboardKey.escape);
        }
        await key(app, LogicalKeyboardKey.escape);
        // The same from the menu.
        await tester.tap(tiles, buttons: kSecondaryButton);
        await app.settle();
        await app.tap(find.text('Save as …'));
        expect(find.text('This is a program'), findsOneWidget);
        expect(isOut(), isFalse);
        await app.press('Save as …');
        expect(app.files.calls.last, 'save holiday.exe');
      },
    );

    test('a file with another content opens elsewhere only after a word', (
      tester,
    ) async {
      final app = await open(tester, () async {
        final lake = await sample(Scene.lake, 1200, 800);
        final shown = pictured(lake, time: at(0));
        return [
          (
            message: shown.message,
            files: {
              ...shown.files,
              AttachmentPart.full: FakeFile(Uint8List(9)),
            },
            states: shown.states,
          ),
        ];
      });
      await app.tap(tiles);
      await decode(app);
      await tester.tap(find.bySemanticsLabel('Open in another app'));
      await app.settle();
      expect(find.text('Not recognised as a picture'), findsOneWidget);
      expect(app.files.calls.toSet(), {'forget'});
      await app.press('Open in another app');
      expect(app.files.calls.last, startsWith('open '));
    });

    test('says at the edge that only the preview is here', (tester) async {
      final app = await open(tester, one);
      chat.files.problem = AttachmentProblem.unreachable;
      await app.tap(tiles);
      await decode(app);
      expect(find.byType(AppPictureProblem), findsNothing);
      expect(find.textContaining('Only the small version'), findsOneWidget);
      chat.files.problem = null;
      await app.tap(find.text('Try again'));
      await decode(app);
      expect(find.textContaining('Only the small version'), findsNothing);
    });

    test('explains what came unencrypted, also from the chat', (tester) async {
      final app = await open(tester, () async {
        final lake = await sample(Scene.lake, 1200, 800);
        return [
          pictured(
            lake,
            time: at(0),
            content: described(lake, cameUnencrypted: true),
          ),
        ];
      });
      final said = find.textContaining('This chat is encrypted, but');
      await app.tap(
        find.descendant(of: tiles, matching: find.byType(AppPictureTag)),
      );
      expect(said, findsOneWidget);
      await key(app, LogicalKeyboardKey.escape);
      await app.tap(tiles);
      await decode(app);
      expect(said, findsNothing);
      await tester.tap(find.text('File came unencrypted').last);
      await app.settle();
      expect(said, findsOneWidget);
      // The keys mean the dialog now, and only that one goes.
      await key(app, LogicalKeyboardKey.escape);
      expect(find.byType(AppViewer), findsOneWidget);
    });

    test('keeps one large picture in memory, and none after the lock', (
      tester,
    ) async {
      final alive = <ui.Image>{};
      ui.Image.onCreate = alive.add;
      ui.Image.onDispose = alive.remove;
      addTearDown(() => ui.Image.onCreate = ui.Image.onDispose = null);
      int large() => alive.where((i) => i.width >= 900).length;
      final app = await open(tester, album);
      await app.tap(tiles.at(0));
      await decode(app, until: () => large() > 0);
      expect(large(), greaterThan(0));
      final before = large();
      for (var i = 0; i < 3; i++) {
        await key(app, LogicalKeyboardKey.arrowRight);
        await decode(app);
        expect(large(), lessThanOrEqualTo(before));
      }
      await app.lock();
      expect(large(), 0);
    });
  });

  group('a file', () {
    test('that is there already is replaced only after a question', (
      tester,
    ) async {
      final app = await open(tester, () async => [filed('a.pdf', time: at(0))]);
      app.files.isTaken = true;
      await app.tap(find.byType(AppFileName));
      await app.press('Save as …');
      expect(find.text('Replace this file?'), findsOneWidget);
      await app.press('Cancel');
      expect(app.files.calls.toSet(), {'forget'});
      await app.press('Save as …');
      await app.press('Replace');
      expect(app.files.calls.last, 'save a.pdf');
    });

    test('has its dialog, and gets the ending of what it is', (tester) async {
      final app = await open(tester, () async => [filed('a.pdf', time: at(0))]);
      await app.tap(find.byType(AppFileName));
      expect(find.byType(AttachmentDialog), findsOneWidget);
      expect(chat.files.calls, isEmpty);
      await app.press('Open in another app');
      expect(app.files.calls.last, 'open a.pdf');
      app.files.handout = Handout.stopped;
      await app.press('Open in another app');
      expect(find.textContaining('No app on this device'), findsOneWidget);
    });

    test('that is a program is only saved', (tester) async {
      final app = await open(
        tester,
        () async => [filed('plan.pdf', time: at(0), start: 'MZ, a program')],
      );
      await app.tap(find.byType(AppFileName));
      // Its name does not say it, so it shows with the first bytes.
      await app.press('Open in another app');
      expect(app.files.calls.where((c) => c.startsWith('open')), isEmpty);
      expect(find.text('This is a program'), findsOneWidget);
      expect(find.text('Open in another app'), findsNothing);
      await app.press('Save as …');
      expect(app.files.calls.last, 'save plan.pdf');
    });
  });

  group('before sending', () {
    Future<ChosenFile> chosen(Scene scene, String name) async =>
        ChosenFile.ofBytes(name, await paintedPng(scene, 300, 200));
    Future<void> attach(AppTester app) async {
      await key(
        app,
        LogicalKeyboardKey.keyO,
        held: LogicalKeyboardKey.controlLeft,
      );
      await decode(app);
    }

    test('shows, orders, and sends with a caption', (tester) async {
      final app = await open(tester, one);
      final files = (await tester.runAsync(
        () async => [
          await chosen(Scene.lake, 'a.png'),
          await chosen(Scene.dunes, 'b.png'),
        ],
      ))!;
      app.files.chosen = PickedFiles(files);
      await tester.enterText(find.byType(EditableText).last, 'typed before');
      await attach(app);
      expect(find.byType(SendDialog), findsOneWidget);
      expect(chat.files.sent, isEmpty);
      expect(find.text('typed before'), findsWidgets);
      await tester.tap(find.bySemanticsLabel(RegExp('Move .*b.png.* forward')));
      await app.settle();
      await app.press('Send');
      await decode(app, until: () => chat.files.sent.length == 2);
      expect(find.byType(SendDialog), findsNothing);
      expect(chat.files.sent.map((f) => f.name), ['b.png', 'a.png']);
      expect(chat.files.sent.map((f) => f.caption), ['typed before', '']);
      expect(chat.files.sent.every((f) => f.isCleaned), isTrue);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .controller
            .text,
        isEmpty,
      );
    });

    /// Without waiting: something happens while it is prepared.
    Future<void> beginSending(AppTester app) async {
      await app.tester.tap(find.widgetWithText(AppButton, 'Send'));
      await app.tester.pump();
    }

    Future<AppTester> withOne(WidgetTester tester) async {
      final app = await open(tester, one);
      final file = (await tester.runAsync(() => chosen(Scene.lake, 'a.png')))!;
      app.files.chosen = PickedFiles([file]);
      await attach(app);
      return app;
    }

    test('closing stops what is still being prepared', (tester) async {
      final app = await withOne(tester);
      await beginSending(app);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 20));
      // It is ready while the dialog is still moving away.
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
      await decode(app);
      expect(chat.files.sent, isEmpty);
      expect(find.byType(SendDialog), findsNothing);
      expect(find.byType(AppTimelineView), findsOneWidget);
    });

    test('what is being stored already is not closed', (tester) async {
      final app = await withOne(tester);
      final stored = Completer<void>();
      chat.files.delay = stored.future;
      await beginSending(app);
      await decode(app, until: () => chat.files.calls.lastOrNull == 'send 1');
      expect(chat.files.calls.last, 'send 1');
      await key(app, LogicalKeyboardKey.escape);
      await tester.tapAt(const Offset(5, 5));
      await app.settle();
      expect(find.byType(SendDialog), findsOneWidget);
      stored.complete();
      chat.files.delay = Future.value();
      await decode(app);
      expect(find.byType(SendDialog), findsNothing);
      expect(find.byType(AppTimelineView), findsOneWidget);
      expect(chat.files.sent, hasLength(1));
      expect(find.text('Undo'), findsNothing);
    });

    test('what comes while the others go out stays for the next time', (
      tester,
    ) async {
      final app = await withOne(tester);
      app.files.onDisk['/b'] = ChosenFile.ofBytes('b.pdf', Uint8List(5));
      await beginSending(app);
      app.drops.drop(['/b']);
      await decode(app, until: () => chat.files.sent.isNotEmpty);
      expect(chat.files.sent.map((f) => f.name), ['a.png']);
      expect(find.byType(SendDialog), findsOneWidget);
      expect(find.text('b.pdf'), findsOneWidget);
      expect(find.text('a.png'), findsNothing);
      await app.press('Send');
      await decode(app, until: () => chat.files.sent.length == 2);
      expect(chat.files.sent.map((f) => f.name), ['a.png', 'b.pdf']);
      expect(find.byType(SendDialog), findsNothing);
    });

    test('a touch beside it can be taken back', (tester) async {
      final app = await open(tester, one);
      final all = [
        for (var i = 0; i < 3; i++) ChosenFile.ofBytes('$i.pdf', Uint8List(5)),
      ];
      app.files.chosen = PickedFiles(all);
      await attach(app);
      await tester.tap(find.bySemanticsLabel(RegExp('Move .*2.pdf.* forward')));
      await app.settle();
      await tester.tapAt(const Offset(5, 5));
      await app.settle();
      expect(find.byType(SendDialog), findsNothing);
      expect(find.text('3 files removed'), findsOneWidget);
      // Typing on loses nothing of them.
      await tester.enterText(find.byType(EditableText).last, 'x');
      await app.settle();
      await app.tap(find.text('Undo'));
      await app.settle();
      expect(find.byType(SendDialog), findsOneWidget);
      expect(
        tester
            .widgetList<AppFileName>(find.byType(AppFileName))
            .map((n) => n.name),
        ['0.pdf', '2.pdf', '1.pdf'],
      );
    });

    test('what the server does not take is known before it goes', (
      tester,
    ) async {
      final app = await withOne(tester);
      int size(PictureSize size) => sizes[size]!;
      sizes = (await tester.runAsync(() async {
        final file = await paintedPng(Scene.lake, 300, 200);
        return {
          for (final s in PictureSize.values)
            s: (await preparedPicture(file, name: 'a', size: s)).size!,
        };
      }))!;
      expect(size(PictureSize.small), lessThan(size(PictureSize.normal)));
      await key(app, LogicalKeyboardKey.escape);
      chat.files.limit = size(PictureSize.small);
      await attach(app);
      await app.tap(find.text('Original'));
      await app.press('Send');
      await decode(app);
      expect(chat.files.sent, isEmpty);
      expect(find.textContaining('Too large in this size'), findsOneWidget);
      expect(
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, 'Send'))
            .onPressed,
        isNull,
      );
      await app.press('Switch to “Normal”');
      await app.press('Send');
      await decode(app);
      await app.press('Switch to “Small”');
      await app.press('Send');
      await decode(app, until: () => chat.files.sent.isNotEmpty);
      expect(chat.files.sent, hasLength(1));
      expect(find.byType(SendDialog), findsNothing);
    });

    test('a large picture of one’s own is cleaned as well', (tester) async {
      final app = await open(tester, one);
      final file = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(AppColors.light.accent, BlendMode.src);
        // More pixels than are opened from a stranger.
        final image = await recorder.endRecording().toImage(5100, 5000);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        return ChosenFile.ofBytes('a.png', data!.buffer.asUint8List());
      }))!;
      app.files.chosen = PickedFiles([file]);
      await attach(app);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 3)),
      );
      await decode(app);
      expect(find.textContaining('Sent unchanged'), findsNothing);
      await app.tap(find.text('Small'));
      await app.press('Send');
      await app.until(() => chat.files.sent.isNotEmpty);
      expect(chat.files.sent.single.isCleaned, isTrue);
    });

    test('what has to be known is in sight with many files', (tester) async {
      final app = await open(tester, one);
      app.files.chosen = PickedFiles([
        for (var i = 0; i < 35; i++) ChosenFile.ofBytes('$i.pdf', Uint8List(5)),
      ], folders: 1);
      await attach(app);
      for (final said in ['At most 30', 'Folders cannot', 'Sent unchanged']) {
        expect(
          find.textContaining(said).hitTestable(),
          findsOneWidget,
          reason: said,
        );
      }
      expect(
        find
            .descendant(
              of: find.byType(SendDialog),
              matching: find.byType(EditableText),
            )
            .hitTestable(),
        findsOneWidget,
      );
    });

    test('is ordered by the mouse', (tester) async {
      final app = await open(tester, one);
      app.files.chosen = PickedFiles([
        for (var i = 0; i < 4; i++) ChosenFile.ofBytes('$i.pdf', Uint8List(5)),
      ]);
      await attach(app);
      final last = tester.getCenter(find.text('3.pdf'));
      final first = tester.getCenter(find.text('0.pdf'));
      final mouse = await tester.startGesture(
        last,
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 10; i++) {
        await mouse.moveBy(Offset(0, (first.dy - last.dy - 20) / 10));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await mouse.up();
      await app.settle();
      await app.press('Send');
      await decode(app, until: () => chat.files.sent.isNotEmpty);
      expect(chat.files.sent.first.name, '3.pdf');
    });

    test('takes what is pasted or dropped into it, and shows that', (
      tester,
    ) async {
      final app = await withOne(tester);
      app.files.copied = PickedFiles([
        ChosenFile.ofBytes('second.pdf', Uint8List(5)),
      ]);
      await key(
        app,
        LogicalKeyboardKey.keyV,
        held: LogicalKeyboardKey.controlLeft,
      );
      await decode(app);
      expect(find.text('second.pdf'), findsOneWidget);
      app.drops.value = true;
      await app.settle();
      expect(find.text('Drop to add'), findsOneWidget);
      expect(find.textContaining('Drop to send to'), findsNothing);
      app.drops.value = false;
      await app.settle();
    });

    test('says which message it answers, and lets go of it', (tester) async {
      final app = await open(tester, one);
      await key(app, LogicalKeyboardKey.keyA, held: LogicalKeyboardKey.altLeft);
      app.files.chosen = PickedFiles([
        ChosenFile.ofBytes('a.pdf', Uint8List(5)),
      ]);
      await attach(app);
      final bar = find.descendant(
        of: find.byType(SendDialog),
        matching: find.byType(AppReplyBar),
      );
      expect(bar, findsOneWidget);
      await tester.tap(
        find.descendant(of: bar, matching: find.byType(AppIconButton)),
      );
      await app.settle();
      expect(bar, findsNothing);
      await app.press('Send');
      await decode(app, until: () => chat.files.calls.lastOrNull == 'send 1');
      expect(chat.files.calls.last, 'send 1');
    });

    testWidgets('says that the camera is not allowed', variant: onPhone, (
      tester,
    ) async {
      final app = await open(tester, one, size: phone);
      app.files.problem = const SourceException(isRefused: true);
      await app.tap(find.bySemanticsLabel('Attach'));
      await app.tap(find.text('Camera'));
      expect(find.textContaining('camera is not allowed'), findsOneWidget);
      await app.tap(find.text('Open settings'));
      expect(app.files.calls.last, 'settings');
    });

    test('says what goes out unchanged, and what is too large', (tester) async {
      final app = await open(tester, one, prepare: (c) => c.files.limit = 1000);
      app.files.chosen = PickedFiles([
        ChosenFile.ofBytes('plan.pdf', Uint8List(900)),
        ChosenFile.ofBytes('film.bin', Uint8List(2000)),
      ], unreadable: 1);
      await attach(app);
      expect(find.textContaining('Sent unchanged'), findsOneWidget);
      expect(find.textContaining('at most 1\u00a0KB'), findsOneWidget);
      expect(find.textContaining('could not be read'), findsOneWidget);
      AppButton send() => tester.widget(find.widgetWithText(AppButton, 'Send'));
      expect(send().onPressed, isNull);
      await tester.tap(find.bySemanticsLabel(RegExp('Remove .*film.bin')));
      await app.settle();
      expect(send().onPressed, isNotNull);
      await app.press('Send');
      await decode(app, until: () => chat.files.sent.isNotEmpty);
      expect(chat.files.sent.single.name, 'plan.pdf');
      expect(chat.files.sent.single.isCleaned, isFalse);
    });

    test('a broken picture goes only as a marked file', (tester) async {
      final app = await open(tester, one);
      app.files.chosen = PickedFiles([
        ChosenFile.ofBytes(
          'x.png',
          Uint8List.fromList([
            0x89,
            ...'PNG\r\n'.codeUnits,
            0x1A,
            0x0A,
            1,
            2,
            3,
            4,
            5,
          ]),
        ),
      ]);
      await attach(app);
      expect(find.textContaining('Sent unchanged'), findsOneWidget);
      await app.press('Send');
      await decode(app, until: () => chat.files.sent.isNotEmpty);
      expect(chat.files.sent.single.kind, AttachmentKind.file);
    });

    test('takes what is dropped or pasted, and nothing when it is closed', (
      tester,
    ) async {
      final app = await open(tester, one);
      expect(app.drops.taker, isNotNull);
      app.files.onDisk['/a'] = ChosenFile.ofBytes('a.pdf', Uint8List(5));
      app.drops.value = true;
      await app.settle();
      expect(find.textContaining('Drop to send to'), findsOneWidget);
      app.drops.drop(['/a', '/folder']);
      await decode(app);
      expect(find.textContaining('Drop to send to'), findsNothing);
      expect(find.byType(SendDialog), findsOneWidget);
      await key(app, LogicalKeyboardKey.escape);
      expect(find.byType(SendDialog), findsNothing);
      expect(chat.files.sent, isEmpty);

      app.files.copied = PickedFiles([
        ChosenFile.ofBytes('copied.pdf', Uint8List(5)),
      ]);
      await app.tap(find.byType(EditableText).last);
      await key(
        app,
        LogicalKeyboardKey.keyV,
        held: LogicalKeyboardKey.controlLeft,
      );
      await decode(app);
      expect(find.text('copied.pdf'), findsOneWidget);
      await app.lock();
      expect(find.byType(SendDialog), findsNothing);
    });

    test('text is pasted as always', (tester) async {
      final app = await open(tester, one);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => {'text': 'some words'},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await app.tap(find.byType(EditableText).last);
      await key(
        app,
        LogicalKeyboardKey.keyV,
        held: LogicalKeyboardKey.controlLeft,
      );
      expect(find.text('some words'), findsOneWidget);
    });

    test('says so if a file is gone before it is sent', (tester) async {
      final app = await open(tester, one);
      final folder = Directory.systemTemp.createTempSync('app-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/plan.pdf')..writeAsBytesSync([1, 2]);
      final plan = (await tester.runAsync(() => ChosenFile.at(file.path)))!;
      app.files.chosen = PickedFiles([plan]);
      await attach(app);
      file.deleteSync();
      await app.press('Send');
      await decode(app);
      expect(find.byType(SendDialog), findsOneWidget);
      expect(find.textContaining('could not be read any more'), findsOneWidget);
      expect(find.textContaining('That did not work'), findsNothing);
      expect(chat.files.sent, isEmpty);
    });

    testWidgets('comes back after a phone has covered the app', (tester) async {
      final app = await AppTester.create(tester)
        ..suspendsInBackground = true;
      await app.createVault();
      chat = MediaChat.of((await tester.runAsync(one))!);
      app.newAccount = () => FakeAccount(chats: chat.account.chats)
        ..timelines['g'] = FakeTimeline([
          for (final m in chat.timeline.state.messages) m,
        ]);
      await app.start(size: phone);
      await app.unlock();
      await app.tap(find.text('Harz in January'));
      app.files.chosen = PickedFiles([
        ChosenFile.ofBytes('a.pdf', Uint8List(5)),
      ]);
      await app.tap(find.bySemanticsLabel('Attach'));
      await app.tap(find.text('Files'));
      await app.settle();
      expect(find.byType(SendDialog), findsOneWidget);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await app.until(() => app.phase is Covered);
      expect(find.byType(SendDialog), findsNothing);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await app.until(() => app.phase is Unlocked);
      await app.settle();
      expect(find.byType(SendDialog), findsOneWidget);
    }, variant: onPhone);
  });

  test('keeps only as many opened pictures as there is room', (tester) async {
    await tester.runAsync(() async {
      final store = PictureStore(room: 500000);
      final done = <OpenedPicture>[];
      for (var i = 0; i < 8; i++) {
        final lake = await sample(Scene.lake, 300, 200);
        store.open(
          (
            chatId: 'g',
            messageKey: '$i',
            part: AttachmentPart.full,
            longest: 512,
          ),
          FakeFile(lake.full, kind: AttachmentKind.picture),
          onDone: (picture) => done.add(picture!),
        );
      }
      while (done.length < 8) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // Each has 240000 bytes. The one that was asked for last came first.
      expect(store.bytes, 480000);
      expect(store.findAny('g', '7'), isNull);
      final kept = store.findAny('g', '0');
      expect(kept, isNotNull);
      store.close();
      expect(store.bytes, 0);
      // Whoever shows one keeps it.
      expect(kept!.image.debugDisposed, isFalse);
      for (final picture in [kept, ...done]) {
        picture.dispose();
      }
    });
  });
}

Finder picture(Finder tile) =>
    find.descendant(of: tile, matching: find.byType(AppPicture));

/// Pictures are opened outside the time of a test. How long that takes depends
/// on the machine, so say with [until] what has to be there afterwards.
Future<void> decode(AppTester app, {bool Function()? until}) async {
  for (var i = 0; i < 12; i++) {
    await app.tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await app.tester.pump(const Duration(milliseconds: 20));
  }
  until == null ? await app.settle() : await app.until(until);
}
