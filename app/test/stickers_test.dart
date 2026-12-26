// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Stickers in the conversation, and what is done with a received one.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/src/chats/timeline_rows.dart';
import 'package:app/src/messages/forward_dialog.dart';
import 'package:app/src/messages/sticker_view.dart';
import 'package:app_core/app_core.dart';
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
import 'support/sample_stickers.dart';

final _noon = DateTime.now().copyWith(hour: 12, minute: 0, second: 0);
DateTime _at(int minutes) => _noon.add(Duration(minutes: minutes));
final _onMac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  late MediaChat chat_;
  late FakeTimeline other;
  late FakeTimeline plain;

  Future<AppTester> open(
    WidgetTester tester,
    Future<List<MediaMessage>> Function() messages, {
    void Function(MediaChat chat)? prepare,
    Size size = desktop,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    chat_ = MediaChat.of((await tester.runAsync(messages))!);
    other = FakeTimeline([message('elsewhere', sender: ben)]);
    plain = FakeTimeline([message('for all', sender: ben)]);
    chat_.account
      ..chats = [
        ...chat_.account.chats,
        chat('b', name: 'Ben Brandt', people: ['Ben']),
        chat('p', name: 'Town square', isDirect: false, isEncrypted: false),
      ]
      ..timelines['b'] = other
      ..timelines['p'] = plain;
    prepare?.call(chat_);
    app.account = chat_.account;
    await app.start(size: size);
    await app.unlock();
    await app.tap(find.text('Harz in January'));
    await _decode(app);
    return app;
  }

  void test(String name, WidgetTesterCallback body) =>
      testWidgets(name, variant: _onMac, body);

  Future<List<MediaMessage>> one() async => [
    stickered(await paintedSticker(Figure.fox), time: _at(0)),
  ];
  Future<List<MediaMessage>> moving() async => [
    stickered(
      await movingSticker(Figure.cloud),
      name: 'Rain',
      time: _at(0),
      width: 160,
      height: 160,
    ),
  ];

  final sticker = find.byType(AppSticker);
  bool isShown(WidgetTester tester) =>
      tester.widget<AppSticker>(sticker.first).image != null;
  Future<void> shown(AppTester app) =>
      _decode(app, until: () => isShown(app.tester));

  Future<void> key(
    AppTester app,
    LogicalKeyboardKey key, {
    List<LogicalKeyboardKey> held = const [],
  }) async {
    for (final each in held) {
      await app.tester.sendKeyDownEvent(each);
    }
    await app.tester.sendKeyEvent(key);
    for (final each in held.reversed) {
      await app.tester.sendKeyUpEvent(each);
    }
    await app.settle();
  }

  Future<void> openMenu(AppTester app) async {
    await app.tester.tap(
      find.byType(StickerView).last,
      buttons: kSecondaryButton,
    );
    await app.settle();
  }

  group('a sticker', () {
    test('stands without a bubble, and nothing moves when it comes', (
      tester,
    ) async {
      final app = await open(
        tester,
        one,
        prepare: (c) => c.files.stuckAt = const AttachmentProgress(1, 10),
      );
      expect(isShown(tester), isFalse);
      final before = tester.getRect(sticker);
      expect(before.size, const Size(160, 160));
      chat_.files.stuckAt = null;
      final message = chat_.timeline.state.messages.first;
      chat_.files.set(message, AttachmentPart.full, const AttachmentStatus());
      unawaited(chat_.files.load(message.id, AttachmentPart.full));
      await shown(app);
      expect(tester.getRect(sticker), before);
      // Neither a ground nor a border is around it.
      expect(
        tester.widgetList<Container>(
          find.ancestor(
            of: sticker,
            matching: find.descendant(
              of: find.byType(AppBubbleLook),
              matching: find.byType(Container),
            ),
          ),
        ),
        isEmpty,
      );
      expect(
        tester.widget<AppPicture>(find.byType(AppPicture)).hasGround,
        isFalse,
      );
      // Its name is not written beside it, only read aloud.
      expect(
        find.descendant(
          of: find.byType(AppTimelineView),
          matching: find.textContaining('A waving fox'),
        ),
        findsNothing,
      );
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(
        find.bySemanticsLabel(RegExp('Sticker: .*A waving fox')),
        findsWidgets,
      );
      semantics.dispose();
      // Only the file itself was asked for, never a preview.
      expect(chat_.files.calls.toSet(), {'load full'});
    });

    test('of any claimed size keeps to its room', (tester) async {
      const claims = [
        (1, 50000),
        (50000, 1),
        (2, 2),
        (50000, 50000),
        (null, null),
      ];
      await open(tester, () async {
        final fox = await paintedSticker(Figure.fox);
        return [
          for (final (i, (width, height)) in claims.indexed)
            stickered(fox, width: width, height: height, time: _at(-i)),
        ];
      }, size: const Size(1280, 1600));
      expect(sticker, findsNWidgets(claims.length));
      for (final element in sticker.evaluate()) {
        final size = element.size!;
        expect(size.width, inInclusiveRange(44, 160));
        expect(size.height, inInclusiveRange(44, 160));
      }
      expect(tester.takeException(), isNull);
    });

    for (final (why, prepare) in <(String, void Function(MediaChat))>[
      ('from a stranger', (c) => c.files.isWithStrangers = true),
      ('where the account forbids it', (c) => c.files.allowsPreviews = false),
    ]) {
      test('$why waits for a press', (tester) async {
        final app = await open(tester, one, prepare: prepare);
        expect(chat_.files.calls, isEmpty);
        expect(sticker, findsNothing);
        expect(
          find.descendant(
            of: find.byType(AppStickerNote),
            matching: find.textContaining('A waving fox'),
          ),
          findsOneWidget,
        );
        final load = find.textContaining('Load · ');
        expect(
          tester.getSize(find.byType(AppStickerNote)).width,
          lessThan(261),
        );
        await tester.tap(load);
        await _decode(app, until: () => sticker.evaluate().isNotEmpty);
        await shown(app);
        expect(chat_.files.calls, ['load full']);
      });
    }

    for (final (what, make) in <(String, Future<MediaMessage> Function())>[
      (
        'sticker',
        () async => stickered(await paintedSticker(Figure.fox), time: _at(0)),
      ),
      (
        'picture',
        () async => pictured(await sample(Scene.lake, 400, 300), time: _at(0)),
      ),
    ]) {
      test('comes once the account allows it, not before: a $what', (
        tester,
      ) async {
        final app = await open(
          tester,
          () async => [await make()],
          prepare: (c) => c.files.allowsPreviews = false,
        );
        expect(chat_.files.calls, isEmpty);
        expect(find.textContaining('Load'), findsOneWidget);
        chat_.files.allow(previews: true);
        await _decode(app);
        expect(chat_.files.calls, isNotEmpty);
        expect(find.textContaining('Load'), findsNothing);
      });
    }

    test('that hides its size waits as well', (tester) async {
      await open(
        tester,
        () async => [
          stickered(
            await paintedSticker(Figure.fox),
            time: _at(0),
            hasSize: false,
          ),
        ],
      );
      expect(chat_.files.calls, isEmpty);
      expect(find.text('Load'), findsOneWidget);
    });

    test('whose hash is wrong is not shown, and says so', (tester) async {
      await open(
        tester,
        one,
        prepare: (c) => c.files.problem = AttachmentProblem.damaged,
      );
      expect(sticker, findsNothing);
      final note = tester.widget<AppStickerNote>(find.byType(AppStickerNote));
      expect(note.text, contains('not the file that was sent'));
      expect(note.action, isNull);
    });

    test('whose file is gone can be tried again', (tester) async {
      final app = await open(
        tester,
        one,
        prepare: (c) => c.files.problem = AttachmentProblem.missing,
      );
      expect(sticker, findsNothing);
      chat_.files.problem = null;
      await tester.tap(find.text('Try again'));
      await _decode(app, until: () => sticker.evaluate().isNotEmpty);
      await shown(app);
    });

    for (final (what, bytes, kind) in [
      ('a page', '<html><script>1</script></html>', AttachmentKind.file),
      (
        'nothing that is a picture',
        '\u0089PNG nothing',
        AttachmentKind.picture,
      ),
    ]) {
      test('that is $what says that it cannot be shown', (tester) async {
        await open(
          tester,
          () async => [
            stickered(
              Uint8List.fromList(bytes.codeUnits),
              kind: kind,
              time: _at(0),
            ),
          ],
        );
        expect(sticker, findsNothing);
        expect(find.text('This picture cannot be shown here.'), findsOneWidget);
      });
    }

    for (final (what, name) in [
      ('long', 'W' * 200),
      ('Hebrew', '\u05D0' * 200),
      ('towering', 'T${'\u0301' * 190}'),
    ]) {
      test('with a $what name stays small', (tester) async {
        await open(
          tester,
          () async => [
            stickered(
              await paintedSticker(Figure.fox),
              name: name,
              time: _at(0),
            ),
          ],
          prepare: (c) => c.files.isWithStrangers = true,
        );
        expect(tester.takeException(), isNull);
        final note = tester.getSize(find.byType(AppStickerNote));
        expect(note.width, lessThanOrEqualTo(AppStickerNote.width));
        expect(note.height, lessThan(200));
      });
    }

    test('that came in the clear says so below, and aloud', (tester) async {
      await open(
        tester,
        () async => [
          stickered(await paintedSticker(Figure.cup), time: _at(1)),
          stickered(
            await paintedSticker(Figure.fox),
            time: _at(0),
            cameUnencrypted: true,
          ),
        ],
      );
      expect(find.textContaining('File came unencrypted'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(
        find.bySemanticsLabel(RegExp('waving fox.*File came unencrypted')),
        findsWidgets,
      );
      semantics.dispose();
      final rows = timelineRows(chat_.timeline.state.messages);
      expect(rows.last.isLast, isTrue);
    });

    test('that was not sent says why', (tester) async {
      await open(
        tester,
        () async => [
          stickered(
            await paintedSticker(Figure.fox),
            sender: anna,
            time: _at(0),
            delivery: Delivery.failed,
            states: {
              AttachmentPart.full: AttachmentStatus(
                file: FakeFile(
                  await paintedSticker(Figure.fox),
                  kind: AttachmentKind.picture,
                ),
                problem: AttachmentProblem.unreachable,
              ),
            },
          ),
        ],
      );
      expect(find.textContaining('Not sent: no connection'), findsOneWidget);
      expect(find.text('Send again'), findsOneWidget);
    });
  });

  group('a sticker that moves', () {
    AppSticker now(WidgetTester tester) => tester.widget<AppSticker>(sticker);

    test('plays a few rounds, rests, and plays again when asked', (
      tester,
    ) async {
      final app = await open(tester, moving);
      await shown(app);
      expect(now(tester).isResting, isFalse);
      final first = now(tester).image;
      await _decode(app, until: () => now(tester).image != first);
      await _decode(app, until: () => now(tester).isResting);
      final last = now(tester).image;
      await _decode(app);
      expect(now(tester).image, same(last));
      await tester.tap(sticker);
      await _decode(app, until: () => now(tester).image != last);
      expect(now(tester).isResting, isFalse);
      // And a press stops it.
      await tester.tap(sticker);
      await app.settle();
      expect(now(tester).isResting, isTrue);
    });

    test('stands still with reduced motion, until it is asked', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await open(tester, moving);
      await shown(app);
      final still = now(tester).image;
      expect(now(tester).isResting, isTrue);
      await _decode(app);
      expect(now(tester).image, same(still));
      await tester.tap(sticker);
      await _decode(app, until: () => now(tester).image != still);
      await _decode(app, until: () => now(tester).isResting);
    });

    test('stops while the app is hidden', (tester) async {
      final app = await open(tester, moving);
      await shown(app);
      final first = now(tester).image;
      await _decode(app, until: () => now(tester).image != first);
      void go(List<AppLifecycleState> states) =>
          states.forEach(tester.binding.handleAppLifecycleStateChanged);
      go([AppLifecycleState.inactive, AppLifecycleState.hidden]);
      final held = now(tester).image;
      // Long enough for all its rounds.
      for (var i = 0; i < 12; i++) {
        await _decode(app);
      }
      go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump();
      expect(now(tester).isResting, isFalse, reason: 'its rounds are left');
      await _decode(app, until: () => now(tester).image != held);
    });

    test('stops where nobody sees it', (tester) async {
      final app = await open(
        tester,
        () async => [
          for (var i = 0; i < 24; i++)
            (
              message: message('line $i', time: _at(-i)),
              files: const <AttachmentPart, AttachmentFile>{},
              states: const <AttachmentPart, AttachmentStatus>{},
            ),
          stickered(
            await movingSticker(Figure.cloud, frames: 40),
            time: _at(-60),
          ),
        ],
      );
      final list = find.byType(CustomScrollView);
      final all = find.byType(AppSticker, skipOffstage: false);
      for (var i = 0; i < 20 && all.evaluate().isEmpty; i++) {
        await tester.drag(list, const Offset(0, 100));
        await tester.pump();
      }
      ui.Image? image() => tester.widget<AppSticker>(all).image;
      Rect place() => tester.getRect(all);
      final view = tester.getRect(list);
      for (var i = 0; i < 40 && !place().overlaps(view); i++) {
        await tester.drag(list, const Offset(0, 40));
        await tester.pump();
      }
      await _decode(app, until: () => image() != null);
      final first = image();
      await _decode(app, until: () => image() != first);
      while (place().overlaps(view)) {
        await tester.drag(list, const Offset(0, -40));
        await tester.pump();
      }
      expect(all, findsOneWidget, reason: 'it is still built');
      await _decode(app);
      final held = image();
      await _decode(app);
      expect(image(), same(held));
      while (!place().overlaps(view)) {
        await tester.drag(list, const Offset(0, 40));
        await tester.pump();
      }
      await _decode(app, until: () => image() != held);
    });

    test('waits while four others play, and plays at once when asked', (
      tester,
    ) async {
      final app = await open(tester, () async {
        final film = await movingSticker(Figure.cloud, side: 64);
        return [
          for (var i = 0; i < 7; i++)
            stickered(film, width: 64, height: 64, time: _at(-i)),
        ];
      }, size: const Size(1280, 1600));
      List<AppSticker> all() => tester.widgetList<AppSticker>(sticker).toList();
      Set<int> resting() => {
        for (final (i, s) in all().indexed)
          if (s.isResting) i,
      };
      await _decode(app, until: () => all().every((s) => s.image != null));
      expect(all(), hasLength(7));
      await _decode(app, until: () => resting().length == 3);
      final waiting = resting();
      final stills = [for (final s in all()) s.image];
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 60));
        for (final each in waiting) {
          expect(all()[each].image, same(stills[each]));
        }
      }
      // A press does not wait, and stops nobody.
      final one = waiting.first;
      expect(all()[one].label, 'Play sticker');
      await tester.tap(sticker.at(one));
      await _decode(app, until: () => all()[one].image != stills[one]);
      // The others follow by themselves, and then all rest.
      final moved = <int>{};
      for (var i = 0; i < 400 && moved.length < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 40));
        for (final each in waiting) {
          if (all()[each].image != stills[each]) moved.add(each);
        }
      }
      expect(moved, waiting);
      await _decode(app, until: () => resting().length == 7);
    });

    test('whose file breaks off comes to rest', (tester) async {
      final app = await open(tester, () async {
        final film = await movingSticker(Figure.cloud, frames: 8);
        // The first frames are whole.
        return [
          stickered(
            Uint8List.sublistView(film, 0, film.length ~/ 2),
            time: _at(0),
          ),
        ];
      });
      await _decode(
        app,
        until: () =>
            find.byType(AppStickerNote).evaluate().isNotEmpty ||
            now(tester).isResting,
      );
      expect(tester.takeException(), isNull);
    });

    test('with a frame that stands for a minute rests after 16 s', (
      tester,
    ) async {
      final film = movingGif(side: 64);
      // The time of the first frame, in hundredths of a second.
      final at = film.indexOf(0xF9) + 3;
      film
        ..[at] = 6000 & 0xFF
        ..[at + 1] = 6000 >> 8;
      final app = await open(
        tester,
        () async => [stickered(film, type: 'image/gif', time: _at(0))],
      );
      await shown(app);
      await tester.pump(const Duration(seconds: 17));
      await _decode(app);
      expect(now(tester).isResting, isTrue);
    });

    test('is played from its menu too', (tester) async {
      final app = await open(tester, moving);
      await _decode(app, until: () => now(tester).isResting);
      final last = now(tester).image;
      await openMenu(app);
      await app.tap(find.text('Play sticker'));
      await _decode(app, until: () => now(tester).image != last);
      await openMenu(app);
      expect(find.text('Stop sticker'), findsOneWidget);
    });
  });

  group('forwarded', () {
    final dialog = find.byType(ForwardDialog);
    final field = find.descendant(
      of: dialog,
      matching: find.byType(EditableText),
    );
    Finder row(String name) =>
        find.descendant(of: dialog, matching: find.textContaining(name));
    bool canSend(WidgetTester tester) =>
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, 'Send'))
            .onPressed !=
        null;

    Future<void> openDialog(AppTester app) async {
      await openMenu(app);
      await app.tap(find.text('Forward'));
      expect(dialog, findsOneWidget);
    }

    Future<void> send(AppTester app, FakeTimeline to) async {
      await app.tester.tap(find.widgetWithText(AppButton, 'Send'));
      await _decode(app, until: () => to.sentNew.isNotEmpty);
    }

    test('it goes to the chosen chat only, and says nothing more', (
      tester,
    ) async {
      final app = await open(tester, one);
      await shown(app);
      await tester.enterText(find.byType(EditableText).last, 'a draft');
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      expect(find.textContaining('can see the sticker'), findsNothing);
      expect(find.textContaining('as a new sticker from you'), findsOneWidget);
      // Nothing was sent by choosing.
      expect(other.sentNew, isEmpty);
      await send(app, other);
      final sent = other.sentNew.single as NewSticker;
      expect(sent.name, 'A waving fox');
      expect(sent.picture.isCleaned, isTrue);
      expect(
        (sent.picture.name, sent.picture.caption, sent.picture.preview),
        ('', '', null),
      );
      expect((sent.picture.width, sent.picture.height), (320, 320));
      // In its own lane and as an answer to nothing.
      expect(other.calls.where((c) => c.startsWith('send')), [
        'sendNew NewSticker',
      ]);
      expect(chat_.timeline.sentNew, isEmpty);
      await app.settle();
      expect(dialog, findsNothing);
      expect(find.text('a draft'), findsOneWidget);
      expect(find.textContaining('Sticker goes to'), findsOneWidget);
      await app.tap(find.text('Show'));
      expect(find.text('elsewhere'), findsWidgets);
    });

    test('it says plainly when the chat is not encrypted', (tester) async {
      final app = await open(tester, one);
      await openDialog(app);
      expect(row('Not encrypted'), findsOneWidget);
      await app.tap(row('Town square'));
      expect(
        find.textContaining('The server and everyone on the way can see the'),
        findsOneWidget,
      );
      await send(app, plain);
      expect(plain.sentNew, hasLength(1));
    });

    test('Enter leads on and never sends', (tester) async {
      final app = await open(tester, one);
      await openDialog(app);
      await tester.enterText(field, 'brandt');
      await app.settle();
      expect(row('Town square'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(find.textContaining('as a new sticker from you'), findsOneWidget);
      await key(app, LogicalKeyboardKey.enter);
      expect(other.sentNew, isEmpty);
      expect(dialog, findsOneWidget);
    });

    test('a chat that does not match is not chosen by Enter', (tester) async {
      final app = await open(tester, one);
      await openDialog(app);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(find.textContaining('as a new sticker'), findsNothing);
      await tester.enterText(field, 'nobody at all');
      await app.settle();
      expect(find.text('No chat matches.'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(find.textContaining('as a new sticker'), findsNothing);
    });

    test('the keyboard alone does all of it', (tester) async {
      final app = await open(tester, one);
      await key(
        app,
        LogicalKeyboardKey.keyK,
        held: [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.altLeft],
      );
      await key(
        app,
        LogicalKeyboardKey.keyF,
        held: [
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.altLeft,
          LogicalKeyboardKey.shiftLeft,
        ],
      );
      expect(dialog, findsOneWidget);
      // Somebody in the two others is called so too.
      await tester.enterText(field, 'ben');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      for (var i = 0; i < 12; i++) {
        final focused = FocusManager.instance.primaryFocus?.context;
        final button = focused?.findAncestorWidgetOfExactType<AppButton>();
        if (button?.label == 'Send') break;
        await key(app, LogicalKeyboardKey.tab);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _decode(app, until: () => other.sentNew.isNotEmpty);
    });

    for (final (why, prepare, words) in <(String, void Function(), String)>[
      (
        'where nobody may write',
        () => other.rights = const ChatRights(),
        'You cannot send stickers',
      ),
      (
        'where only stickers are forbidden',
        () => other.rights = const ChatRights(canSend: true),
        'You cannot send stickers',
      ),
      (
        'while an identity has changed',
        () => other.issues = [
          const RecipientIssue(ben, RecipientProblem.identityChanged),
        ],
        'identity',
      ),
    ]) {
      test('it does not go $why', (tester) async {
        final app = await open(tester, one, prepare: (_) => prepare());
        await openDialog(app);
        await app.tap(row('Ben Brandt'));
        expect(find.textContaining(words), findsWidgets);
        expect(canSend(tester), isFalse);
      });
    }

    test('it does not go in the clear if that changed since the choice', (
      tester,
    ) async {
      final app = await open(tester, one);
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      chat_.account.changeChat('b', isEncrypted: false);
      await tester.tap(find.widgetWithText(AppButton, 'Send'));
      await _decode(
        app,
        until: () => find.textContaining('changed just').evaluate().isNotEmpty,
      );
      expect(other.sentNew, isEmpty);
      expect(find.textContaining('can see the sticker'), findsOneWidget);
      // Now it is known.
      await send(app, other);
      expect(other.sentNew, hasLength(1));
    });

    test('it does not go if anything changes while it is made ready', (
      tester,
    ) async {
      final app = await open(tester, one);
      for (final change in <void Function()>[
        () => chat_.account.changeChat('b', isEncrypted: false),
        () => other.rights = const ChatRights(canSend: true),
        () => chat_.account.chats = [
          for (final c in chat_.account.chats)
            if (c.id != 'b') c,
        ],
      ]) {
        await openDialog(app);
        await app.tap(row('Ben Brandt'));
        // Without a frame in between: the button is still as it was.
        await tester.tap(find.widgetWithText(AppButton, 'Send'));
        change();
        await _decode(app);
        expect(other.sentNew, isEmpty);
        expect(dialog, findsOneWidget);
        await key(app, LogicalKeyboardKey.escape);
        await key(app, LogicalKeyboardKey.escape);
        expect(dialog, findsNothing);
        chat_.account.changeChat('b', isEncrypted: true);
        other.rights = FakeTimeline.everything;
      }
    });

    test('two presses send one', (tester) async {
      final app = await open(tester, one);
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      final button = find.widgetWithText(AppButton, 'Send');
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      await tester.tap(button, warnIfMissed: false);
      await _decode(app, until: () => dialog.evaluate().isEmpty);
      await _decode(app);
      expect(other.sentNew, hasLength(1));
    });

    test('it promises only what is true, and shows the name that goes', (
      tester,
    ) async {
      final app = await open(
        tester,
        () async => [
          stickered(
            await paintedSticker(Figure.fox),
            name: 'Fox \u05D0 7f3a',
            time: _at(0),
          ),
        ],
      );
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      expect(row('7f3a'), findsOneWidget);
      expect(row('Who sent it to you is not added'), findsOneWidget);
      expect(row('Nobody'), findsNothing);
    });

    test('a failure is said in the dialog, and it can be tried again', (
      tester,
    ) async {
      final app = await open(tester, one);
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      other.failure = AccountFailure.unexpected;
      await tester.tap(find.widgetWithText(AppButton, 'Send'));
      await _decode(
        app,
        until: () => dialog.evaluate().isNotEmpty && canSend(tester),
      );
      expect(other.sentNew, isEmpty);
      expect(find.byType(AppNotice), findsWidgets);
      await send(app, other);
      expect(other.sentStickers.single, isNotEmpty);
    });

    test('what is not here is said, also offline', (tester) async {
      final app = await open(
        tester,
        one,
        prepare: (c) => c.files.problem = AttachmentProblem.unreachable,
      );
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      await tester.tap(find.widgetWithText(AppButton, 'Send'));
      await _decode(app);
      expect(find.textContaining('could not be loaded'), findsOneWidget);
      expect(other.sentNew, isEmpty);
    });

    test('one that cannot be cleaned stays here', (tester) async {
      final app = await open(tester, moving);
      await shown(app);
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      await tester.tap(find.widgetWithText(AppButton, 'Send'));
      await _decode(
        app,
        until: () =>
            find.textContaining('cannot be forwarded').evaluate().isNotEmpty,
      );
      expect(other.sentNew, isEmpty);
    });

    test('a moving one goes on moving', (tester) async {
      final app = await open(
        tester,
        () async => [
          stickered(movingGif(side: 64), type: 'image/gif', time: _at(0)),
        ],
      );
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      await send(app, other);
      expect(String.fromCharCodes(other.sentStickers.single.take(3)), 'GIF');
    });

    test('one that is deleted meanwhile does not go', (tester) async {
      final app = await open(tester, one);
      await openDialog(app);
      await app.tap(row('Ben Brandt'));
      chat_.timeline.messages = [
        message('', content: const RedactedContent(), time: _at(0)),
      ];
      await app.settle();
      expect(find.text('The sticker was deleted.'), findsOneWidget);
      expect(canSend(tester), isFalse);
    });

    test('into the same chat it stands there at once', (tester) async {
      final app = await open(tester, one);
      await openDialog(app);
      await app.tap(row('Harz in January'));
      await send(app, chat_.timeline);
      await _decode(app);
      expect(dialog, findsNothing);
      expect(find.byType(StickerView), findsNWidgets(2));
    });

    test('chats of the same name are told apart', (tester) async {
      final app = await open(
        tester,
        one,
        prepare: (c) => c.account.addChat(
          chat('b2', name: 'Ben Brandt', contactId: '@other:example.net'),
        ),
      );
      await openDialog(app);
      expect(row('@other:example.net'), findsOneWidget);
      await app.tap(row('@other:example.net'));
      expect(row('@other:example.net'), findsWidgets);
    });

    test('nothing of it stays behind a lock', (tester) async {
      final app = await open(tester, one);
      await openDialog(app);
      await app.lock();
      expect(dialog, findsNothing);
      expect(sticker, findsNothing);
      // Nor is anything of a picture in the files of the app.
      final fox = (await tester.runAsync(() => paintedSticker(Figure.fox)))!;
      final needle = String.fromCharCodes(fox.sublist(60, 90));
      for (final file in app.root.listSync(recursive: true).whereType<File>()) {
        expect(
          String.fromCharCodes(file.readAsBytesSync()),
          isNot(contains(needle)),
        );
      }
    });
  });
}

Future<void> _decode(AppTester app, {bool Function()? until}) async {
  for (var i = 0; i < 12; i++) {
    await app.tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await app.tester.pump(const Duration(milliseconds: 20));
  }
  until == null ? await app.settle() : await app.until(until);
}
