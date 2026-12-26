// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Previews of links in the conversation, and the two switches.
import 'dart:io';

import 'package:app/src/home/link_dialog.dart';
import 'package:app/src/media/moving_picture.dart';
import 'package:app/src/messages/link_previews.dart';
import 'package:app/src/messages/link_view.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/profile_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_links.dart';
import 'support/sample_pictures.dart';

const _link = 'https://example.org/garden';
final _time = DateTime(2026, 5, 1, 12);
final _onMac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _onLinux = TargetPlatformVariant.only(TargetPlatform.linux);
final _onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  late FakeTimeline timeline;

  Future<AppTester> open(
    WidgetTester tester,
    List<Message> talk, {
    bool isEncrypted = false,
    Size size = desktop,
    DeviceProfile? profile,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault(
      fill: profile == null
          ? null
          : (main) => ProfileStore.write(main, profile),
    );
    app.newAccount = () {
      timeline = FakeTimeline(talk);
      return FakeAccount(
        chats: [
          chat(
            'a',
            name: 'Ben Brandt',
            last: talk.first,
            isEncrypted: isEncrypted,
          ),
        ],
      )..timelines['a'] = timeline;
    };
    await app.start(size: size);
    await app.unlock();
    await app.tap(find.text('Ben Brandt'));
    return app;
  }

  Future<void> openSwitches(AppTester app) async {
    await app.tap(find.bySemanticsLabel('Account'));
    await app.tap(find.text('Link previews'));
  }

  Finder row(String label) => find.widgetWithText(AppSwitchRow, label);
  Iterable<String> loads() =>
      timeline.attachments.calls.where((call) => call.startsWith('load'));

  group('the switches', () {
    testWidgets('begin with none in encrypted chats', (tester) async {
      final app = await open(tester, [
        linked('', _link, time: _time, picture: linkPicture()),
      ], isEncrypted: true);
      expect(find.byType(AppLinkCard), findsNothing);
      expect(find.text(_link, findRichText: true), findsWidgets);
      expect(find.textContaining('A garden'), findsNothing);
      expect(timeline.attachments.calls, isEmpty);

      await openSwitches(app);
      AppSwitchRow switchOf(String label) => tester.widget(row(label));
      expect(switchOf('In encrypted chats').value, isFalse);
      expect(switchOf('In other chats').value, isTrue);
      // It shows at once behind the dialog.
      await app.tap(row('In encrypted chats'));
      expect(find.byType(AppLinkCard), findsOneWidget);
      expect(switchOf('In other chats').value, isTrue);
      await app.tap(row('In encrypted chats'));
      expect(find.byType(AppLinkCard), findsNothing);
    });

    testWidgets('stay after a lock, and the account takes them along', (
      tester,
    ) async {
      final app = await open(tester, [linked('', _link, time: _time)]);
      expect(find.byType(AppLinkCard), findsOneWidget);
      await openSwitches(app);
      await app.tap(row('In other chats'));
      await app.tap(row('In encrypted chats'));
      expect(find.byType(AppLinkCard), findsNothing);
      await app.lock();
      await app.unlock();
      LinkPreviews now() =>
          (app.phase as Unlocked).content.read(linkPreviewsProvider);
      expect((now().inEncrypted, now().inOthers), (true, false));
      // Another account signs in, and nobody opens the vault in between.
      app.account
        ..state = AccountState.signedOut
        ..userId = '@next:example.org'
        ..state = AccountState.online;
      await app.settle();
      expect((now().inEncrypted, now().inOthers), (false, true));
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('are not on a workplace device', (tester) async {
      final app = await open(tester, [
        linked('', _link, time: _time),
      ], profile: const WorkplaceProfile(KeptDays.seven));
      await app.tap(find.bySemanticsLabel('Account'));
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Link previews'), findsNothing);
    });

    testWidgets('end what is loading', (tester) async {
      final message = linked(
        '',
        _link,
        time: _time,
        picture: linkPicture(width: 1200, height: 630),
      );
      final app = await open(tester, [message]);
      timeline.attachments.stuckAt = const AttachmentProgress(5, 5000);
      expect(loads(), ['load linkPicture']);
      (app.phase as Unlocked).content
          .read(linkPreviewsProvider.notifier)
          .set(inOthers: false);
      await app.settle();
      expect(find.byType(LinkView), findsNothing);
      expect(timeline.attachments.calls.last, 'cancel linkPicture');
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('a card', () {
    testWidgets('leads to its link, and only after the question', (
      tester,
    ) async {
      final app = await open(tester, [
        linked('Look: ', _link, title: 'Your bank', time: _time),
      ]);
      await app.tap(find.byType(AppLinkCard));
      final dialog = tester.widget<LinkDialog>(find.byType(LinkDialog));
      expect(dialog.address, Uri.parse(_link));
      expect(app.opened, isEmpty);
      await app.press('Open');
      expect(app.opened, [Uri.parse(_link)]);
    });

    testWidgets('is a part of one sentence', variant: _onPhone, (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await open(tester, [
        linked(
          'Look: ',
          _link,
          description: 'All year',
          picture: linkPicture(),
          time: _time,
        ),
      ], size: phone);
      final node = tester.getSemantics(find.bySemanticsLabel(RegExp('Look: ')));
      expect(
        node.label.replaceAll(RegExp('[\u2068\u2069]'), ''),
        endsWith("The sender's preview of example.org: A garden. All year"),
      );
      expect(node.childrenCount, 0);
      expect(find.bySemanticsLabel(RegExp('^A garden')), findsNothing);
      final actions = {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ??
                const <int>[])
          CustomSemanticsAction.getAction(id)?.label ?? '': id,
      };
      final action = actions.entries.singleWhere(
        (e) => e.key.contains('example.org'),
      );
      tester.binding.performSemanticsAction(
        SemanticsActionEvent(
          type: SemanticsAction.customAction,
          nodeId: node.id,
          viewId: tester.view.viewId,
          arguments: action.value,
        ),
      );
      await app.settle();
      expect(find.byType(LinkDialog), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('is not copied with the text', variant: _onMac, (tester) async {
      final copied = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text']);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final app = await open(tester, [linked('Look: ', _link, time: _time)]);
      await tester.tap(find.byType(AppBubbleLook), buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text('Copy text').last);
      expect(copied, ['Look: $_link']);
    });

    testWidgets('of a late link opens by keyboard', variant: _onLinux, (
      tester,
    ) async {
      final others = [for (var i = 0; i < 6; i++) 'https://site$i.example/']
          .join(' ');
      final app = await open(tester, [
        linked('$others $others ', _link, time: _time),
      ]);
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await app.settle();
      }

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await key(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await key(LogicalKeyboardKey.enter);
      Finder entry(String site) => find.descendant(
        of: find.byType(AppMenuEntries),
        matching: find.textContaining(RegExp('^Open .?$site')),
      );
      // Each once, however often it stands there.
      for (var i = 0; i < 6; i++) {
        expect(entry('site$i.example'), findsOneWidget);
      }
      bool isThere() =>
          Focus.of(tester.element(entry('example.org'))).hasPrimaryFocus;
      for (var i = 0; i < 30 && !isThere(); i++) {
        await key(LogicalKeyboardKey.tab);
      }
      expect(isThere(), isTrue);
      await key(LogicalKeyboardKey.enter);
      final dialog = tester.widget<LinkDialog>(find.byType(LinkDialog));
      expect(dialog.address, Uri.parse(_link));
    });

    testWidgets('goes with a deleted message', (tester) async {
      await open(tester, [
        message('', sender: ben, time: _time, content: const RedactedContent()),
      ]);
      expect(find.byType(AppLinkCard), findsNothing);
    });
  });

  group('the picture', () {
    testWidgets('moves nothing when it comes', (tester) async {
      final sampled = (await tester.runAsync(
        () => sample(Scene.lake, 1200, 630),
      ))!;
      final talk = [
        linked('', _link, picture: linkPicture(), time: _time),
        linked(
          '',
          _link,
          picture: linkPicture(width: 1200, height: 630),
          time: _time,
        ),
      ];
      final app = await open(tester, talk);
      final before = tester.getRect(find.byType(AppLinkCard).first);
      final other = tester.getRect(find.byType(AppLinkCard).last);
      expect(
        find.descendant(
          of: find.byType(LinkView),
          matching: find.byType(RawImage),
        ),
        findsNothing,
      );
      for (final message in talk) {
        timeline.attachments
          ..addLinkPicture(previewOf(message), pictureFile(sampled.full))
          ..loadUnasked(
            previewOf(message).source,
            AttachmentPart.linkPicture,
          ).ignore();
      }
      bool isThere() => tester
          .widgetList<AppPicture>(
            find.descendant(
              of: find.byType(LinkView),
              matching: find.byType(AppPicture),
            ),
          )
          .every((picture) => picture.image != null);
      await app.until(isThere);
      expect(tester.getRect(find.byType(AppLinkCard).first), before);
      expect(tester.getRect(find.byType(AppLinkCard).last), other);
      expect(find.byType(MovingPicture), findsNothing);
    });

    testWidgets('is loaded only while the card is in sight', (tester) async {
      final app = await open(tester, [
        for (var i = 0; i < 80; i++)
          linked('', '$_link/$i', picture: linkPicture(), time: _time),
      ]);
      int visible() {
        final list = tester.getRect(find.byType(CustomScrollView));
        return find
            .byType(LinkView, skipOffstage: false)
            .evaluate()
            .where(
              (e) => tester
                  .getRect(find.byWidget(e.widget, skipOffstage: false))
                  .overlaps(list),
            )
            .length;
      }

      final built = find
          .byType(LinkView, skipOffstage: false)
          .evaluate()
          .length;
      expect(visible(), lessThan(built));
      expect(loads().length, inInclusiveRange(1, visible()));
      final before = loads().length;
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 900));
      await app.settle();
      expect(loads().length, greaterThan(before));
      expect(loads().length, lessThan(40));
    });

    for (final isLarger in [true, false]) {
      final why = isLarger ? 'in a larger window' : 'below others that go';
      testWidgets('comes when the card gets into sight $why', (tester) async {
        final talk = [
          for (var i = 0; i < 40; i++)
            linked('', '$_link/$i', picture: linkPicture(), time: _time),
        ];
        final app = await open(tester, talk, size: const Size(1100, 560));
        final before = loads().length;
        if (isLarger) {
          tester.view.physicalSize = const Size(1100, 740) * 2;
        } else {
          timeline.messages = talk.sublist(2);
        }
        await app.settle();
        final list = tester.getRect(find.byType(CustomScrollView));
        final inSight = find
            .byType(LinkView)
            .evaluate()
            .where(
              (e) => tester.getRect(find.byWidget(e.widget)).overlaps(list),
            )
            .length;
        expect(before, greaterThan(0));
        expect(loads().length, inInclusiveRange(before + 1, before + 3));
        if (isLarger) expect(loads().length, inSight);
        expect(inSight, greaterThan(isLarger ? before : 0));
      });
    }

    testWidgets('comes when the card is scrolled into sight', (tester) async {
      final sampled = (await tester.runAsync(
        () => sample(Scene.lake, 300, 300),
      ))!;
      final last = linked(
        '',
        '$_link/last',
        picture: linkPicture(),
        time: _time,
      );
      final app = await open(tester, [
        for (var i = 0; i < 12; i++)
          linked('', '$_link/$i', picture: linkPicture(), time: _time),
        last,
      ]);
      timeline.attachments.addLinkPicture(
        previewOf(last),
        pictureFile(sampled.full),
      );
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 2000));
      await app.settle();
      final card = find.ancestor(
        of: find.text('$_link/last', findRichText: true),
        matching: find.byType(AppBubbleLook),
      );
      await app.until(
        () => tester
            .widgetList<AppPicture>(
              find.descendant(of: card, matching: find.byType(AppPicture)),
            )
            .any((picture) => picture.image != null),
      );
    });

    testWidgets('has no room where nothing comes by itself', (tester) async {
      final talk = [linked('', _link, picture: linkPicture(), time: _time)];
      final app = await open(tester, talk);
      app.newAccount = () {
        timeline = FakeTimeline(talk)..attachments.isWithStrangers = true;
        return FakeAccount(
          chats: [chat('a', name: 'Ben Brandt', isEncrypted: false)],
        )..timelines['a'] = timeline;
      };
      await app.lock();
      await app.unlock();
      if (find.byType(LinkView).evaluate().isEmpty) {
        await app.tap(find.text('Ben Brandt'));
      }
      expect(find.byType(AppLinkCard), findsOneWidget);
      expect(find.byType(AppPicture), findsNothing);
      expect(loads(), isEmpty);
    });

    testWidgets('has no room while the account allows none', (tester) async {
      final message = linked('', _link, picture: linkPicture(), time: _time);
      final app = await open(tester, [message]);
      expect(find.byType(AppPicture), findsOneWidget);
      timeline.attachments
        ..addLinkPicture(previewOf(message), pictureFile(Uint8List(500)))
        ..allow(previews: false);
      await app.settle();
      expect(find.byType(AppLinkCard), findsOneWidget);
      expect(find.byType(AppPicture), findsNothing);
      final before = loads().length;
      timeline.attachments.allow(previews: true);
      await app.settle();
      expect(find.byType(AppPicture), findsOneWidget);
      expect(loads().length, greaterThan(before));
    });

    testWidgets('has no room if it is too large', (tester) async {
      await open(tester, [
        linked('', _link, picture: linkPicture(size: 5000001), time: _time),
        linked('', _link, picture: linkPicture(size: null), time: _time),
      ]);
      expect(find.byType(AppLinkCard), findsNWidgets(2));
      expect(find.byType(AppPicture), findsNothing);
      expect(loads(), isEmpty);
    });

    testWidgets('that is none leaves its place quiet', (tester) async {
      final talk = [
        linked('', _link, picture: linkPicture(), time: _time),
        linked('', '$_link/2', picture: linkPicture(), time: _time),
      ];
      final app = await open(tester, talk);
      timeline.attachments
        ..addLinkPicture(
          previewOf(talk.first),
          pictureFile(Uint8List.fromList(List.filled(500, 7))),
        )
        ..loadUnasked(
          previewOf(talk.first).source,
          AttachmentPart.linkPicture,
        ).ignore();
      await app.settle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AppPicture), findsNWidgets(2));
      await app.tap(find.byType(AppLinkCard).first);
      expect(find.byType(LinkDialog), findsOneWidget);
    });
  });

  testWidgets('500 links ask nobody', (tester) async {
    await HttpOverrides.runZoned(() async {
      final app = await open(tester, [
        for (var i = 0; i < 500; i++)
          linked('See ', 'https://example.org/$i', time: _time),
      ]);
      expect(find.byType(AppLinkCard), findsWidgets);
      for (var i = 0; i < 60; i++) {
        await tester.fling(
          find.byType(AppTimelineView),
          const Offset(0, 600),
          4000,
        );
        await app.settle();
      }
      expect(find.textContaining('/499', findRichText: true), findsWidgets);
      expect(app.opened, isEmpty);
      expect(timeline.attachments.calls, isEmpty);
    }, createHttpClient: (_) => throw StateError('a request'));
  });
}
