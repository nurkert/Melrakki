// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Places in the conversation and the dialog that sends one. The coordinates are
// those of public landmarks.
import 'dart:async';
import 'dart:io';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/home_screen.dart';
import 'package:app/src/home/link_dialog.dart';
import 'package:app/src/place/map_address.dart';
import 'package:app/src/place/place_dialog.dart';
import 'package:app/src/place/place_texts.dart';
import 'package:app/src/shared/chat_texts.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _gate = GeoPoint(52.51628, 13.3777);
const _numbers = '\u206652.51628, 13.37770\u2069';
const _areaNumbers = '\u206652.52, 13.38\u2069';

final _onMac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  late FakeTimeline timeline;

  Future<AppTester> open(
    WidgetTester tester,
    List<Message> talk, {
    Size size = desktop,
    Locale locale = const Locale('en'),
    bool isEncrypted = true,
    double textScale = 1,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    timeline = FakeTimeline(talk);
    app.account = FakeAccount(
      chats: [
        chat(
          'a',
          name: 'Ben Brandt',
          last: talk.firstOrNull,
          isEncrypted: isEncrypted,
        ),
      ],
    )..timelines['a'] = timeline;
    await app.start(size: size, locale: locale, textScale: textScale);
    await app.unlock();
    await app.tap(find.text('Ben Brandt'));
    return app;
  }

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

  Future<void> openDialog(AppTester app) => key(
    app,
    LogicalKeyboardKey.keyO,
    held: [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.shiftLeft],
  );

  final field = find.descendant(
    of: find.byType(PlaceDialog),
    matching: find.byType(EditableText),
  );
  bool canSend(WidgetTester tester) =>
      tester
          .widget<AppButton>(find.widgetWithText(AppButton, 'Send'))
          .onPressed !=
      null;
  AppTextField typedIn(WidgetTester tester) => tester.widget(
    find.descendant(
      of: find.byType(PlaceDialog),
      matching: find.byType(AppTextField),
    ),
  );

  group('a place in the conversation', () {
    final time = DateTime(2026, 5, 1, 12);
    Message place(PlaceContent content, {String sender = ben}) =>
        message('', sender: sender, time: time, content: content);

    testWidgets('asks nobody for anything', variant: _onMac, (tester) async {
      final requests = <String>[];
      await HttpOverrides.runZoned(
        () async {
          final app = await open(tester, [
            place(
              const PlaceContent(point: _gate, description: 'The gate'),
              sender: anna,
            ),
            place(const PlaceContent(point: _gate, isOwnPlace: true)),
          ]);
          expect(find.byType(AppPlaceCard), findsNWidgets(2));
          await app.settle();
          expect(app.opened, isEmpty);
        },
        createHttpClient: (_) {
          requests.add('a client');
          return _NoClient(requests);
        },
      );
      expect(requests, isEmpty);
      // A picture that Flutter fetches itself would not come by above.
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('has its numbers before the words of the sender', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester, [
        place(
          const PlaceContent(
            point: GeoPoint(52.51628, 13.3777, accuracy: 34.2),
            description: 'Somewhere else',
          ),
        ),
      ]);
      final card = tester.widget<AppPlaceCard>(find.byType(AppPlaceCard));
      expect(card.coordinates, _numbers);
      expect(card.text, 'Place · within 35\u00a0m');
      expect(card.name, 'Somewhere else');
      expect(
        tester.getTopLeft(find.text(_numbers)).dy,
        lessThan(tester.getTopLeft(find.text('Somewhere else')).dy),
      );
      expect(
        find.bySemanticsLabel(
          RegExp('$_numbers · within 35\u00a0m · .*Somewhere else'),
        ),
        findsOneWidget,
      );
      // The way to a map is a button of its own for a screen reader too.
      expect(
        tester.getSemantics(find.bySemanticsLabel('Open in maps')),
        matchesSemantics(
          label: 'Open in maps',
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      semantics.dispose();
    }, variant: _onMac);

    testWidgets('hides no number behind a hostile name', variant: _onMac, (
      tester,
    ) async {
      final names = [
        'T${'\u0301' * 199}',
        'W' * 200,
        '\u05D0' * 200,
        '${'\u{1F468}\u200D' * 60}x',
        'Location · within 5 m',
      ];
      await open(tester, [
        for (final name in names)
          place(
            PlaceContent(
              point: const GeoPoint(-22.95194, -143.21056, accuracy: 4e7),
              description: name,
            ),
          ),
      ], size: const Size(1280, 2600));
      expect(tester.takeException(), isNull);
      expect(find.byType(AppPlaceCard), findsNWidgets(names.length));
      for (final name in names) {
        final words = find.textContaining(name, findRichText: true);
        final card = find.ancestor(
          of: words.first,
          matching: find.byType(AppPlaceCard),
        );
        final numbers = find.descendant(
          of: card,
          matching: find.textContaining('-22.95194'),
        );
        expect(numbers, findsOneWidget);
        // It is cut where it would reach them.
        final clip = find.ancestor(
          of: words.first,
          matching: find.descendant(of: card, matching: find.byType(ClipRect)),
        );
        expect(
          tester.getTopLeft(clip.first).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(numbers).dy),
        );
      }
    });

    testWidgets('is paler until the server has it', variant: _onMac, (
      tester,
    ) async {
      final app = await open(tester, [message('hello')]);
      timeline.answer = FakeAnswer.waits;
      await timeline.sendNew(const NewPlace(_gate));
      await app.settle();
      double opacity() => tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byType(AppPlaceCard),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      expect(opacity(), lessThan(1));
      timeline.answer = FakeAnswer.accepts;
      await app.settle();
      expect(opacity(), 1);
    });

    testWidgets('opens in a map only after a second press', variant: _onMac, (
      tester,
    ) async {
      final app = await open(tester, [
        place(
          const PlaceContent(
            point: GeoPoint(52.516281234567, 13.377701234567),
            description: 'my secret words',
          ),
        ),
      ]);
      await app.tap(find.text('Open in maps'));
      expect(app.opened, isEmpty);
      expect(find.byType(LinkDialog), findsOneWidget);
      expect(find.textContaining('knows which place'), findsOneWidget);
      expect(find.text('maps.apple.com'), findsOneWidget);
      // All of it can be read before it is opened.
      const address =
          'https://maps.apple.com/?ll=52.51628,13.37770&q=52.51628,13.37770';
      expect(find.text(address), findsOneWidget);
      await key(app, LogicalKeyboardKey.escape);
      expect(app.opened, isEmpty);

      await app.tap(find.text('Open in maps'));
      await app.press('Open');
      expect(app.opened, [Uri.parse(address)]);
      expect(find.byType(LinkDialog), findsNothing);
    });

    testWidgets('can be used with the keyboard alone', variant: _onMac, (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      final app = await open(tester, [
        place(const PlaceContent(point: _gate, description: 'The gate')),
      ]);
      Future<void> focusMessage() => key(
        app,
        LogicalKeyboardKey.keyK,
        held: [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.altLeft],
      );
      await focusMessage();
      await key(
        app,
        LogicalKeyboardKey.keyC,
        held: [LogicalKeyboardKey.metaLeft],
      );
      expect(copied, ['52.51628, 13.37770']);
      await key(app, LogicalKeyboardKey.enter);
      await app.tap(find.text('Copy coordinates'));
      expect(copied, hasLength(2));
      expect(copied.toSet(), hasLength(1));
      await focusMessage();
      await key(app, LogicalKeyboardKey.enter);
      // One is on the card, one in the menu above it.
      await app.tap(find.text('Open in maps').last);
      expect(find.byType(LinkDialog), findsOneWidget);
      await key(app, LogicalKeyboardKey.enter);
      expect(app.opened, hasLength(1));
    });

    testWidgets('a key that is held opens no map', variant: _onMac, (
      tester,
    ) async {
      final app = await open(tester, [place(const PlaceContent(point: _gate))]);
      // To the button on the card, and Enter stays down.
      Focus.of(tester.element(find.text('Open in maps'))).requestFocus();
      await app.settle();
      for (final held in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
        await tester.sendKeyDownEvent(held);
        await app.settle();
        expect(find.byType(LinkDialog), findsOneWidget);
        for (var i = 0; i < 5; i++) {
          await tester.sendKeyRepeatEvent(held);
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.sendKeyUpEvent(held);
        await app.settle();
        expect(app.opened, isEmpty);
        await key(app, LogicalKeyboardKey.escape);
      }
    });

    testWidgets('marks what is searched in the words of the sender', (
      tester,
    ) async {
      final app = await open(tester, [
        place(const PlaceContent(point: _gate, description: 'The old gate')),
      ]);
      app.account.search.hits = [
        hit(
          'The old gate',
          chatId: 'a',
          messageId: timeline.state.messages.single.id,
        ),
      ];
      await key(
        app,
        LogicalKeyboardKey.keyF,
        held: [LogicalKeyboardKey.metaLeft],
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(AppFindBar),
          matching: find.byType(EditableText),
        ),
        'gate',
      );
      await app.settle();
      final card = tester.widget<AppPlaceCard>(find.byType(AppPlaceCard));
      expect(card.found.single.textInside(card.name!), 'gate');
    }, variant: _onMac);

    test('says when somebody was there only if that was before', () {
      PlaceContent at(Duration before, {bool isOwn = true}) => PlaceContent(
        point: _gate,
        isOwnPlace: isOwn,
        time: time.subtract(before),
      );
      for (final (content, isSaid) in [
        (at(const Duration(minutes: 4)), false),
        (at(const Duration(minutes: 5)), true),
        // From a clock that is wrong, or invented.
        (at(const Duration(days: -2)), false),
        (at(const Duration(days: 2), isOwn: false), false),
        (const PlaceContent(point: _gate, isOwnPlace: true), false),
      ]) {
        expect(
          timeOfPlace(place(content), content),
          isSaid ? content.time : isNull,
        );
      }
    });

    for (final (size, scale) in [(phone, 2.0), (const Size(320, 568), 1.3)]) {
      testWidgets('fits at ${size.width} and $scale', variant: _onPhone, (
        tester,
      ) async {
        await open(
          tester,
          [
            place(
              const PlaceContent(
                point: GeoPoint(-22.95194, -143.21056, accuracy: 12345678),
                isOwnPlace: true,
                description: 'A very long name of a place that never ends',
              ),
            ),
          ],
          size: size,
          textScale: scale,
          locale: const Locale('de'),
        );
        expect(tester.takeException(), isNull);
        final button = find.ancestor(
          of: find.text('In Karten öffnen'),
          matching: find.byType(AppPressable),
        );
        expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
      });
    }
  });

  group('the address for a map', () {
    test('has nothing but the two numbers that are shown', () {
      const long = GeoPoint(52.516281234567, -13.377701234567, accuracy: 35);
      final area = long.area;
      for (final (platform, exact, rough) in [
        for (final apple in [TargetPlatform.iOS, TargetPlatform.macOS])
          (
            apple,
            'https://maps.apple.com/?ll=52.51628,-13.37770&q=52.51628,-13.37770',
            'https://maps.apple.com/?ll=52.52,-13.38&q=52.52,-13.38',
          ),
        (
          TargetPlatform.android,
          'geo:52.51628,-13.37770?q=52.51628,-13.37770',
          'geo:52.52,-13.38?q=52.52,-13.38',
        ),
        for (final other in [TargetPlatform.linux, TargetPlatform.windows])
          (
            other,
            'https://www.openstreetmap.org/?mlat=52.51628&mlon=-13.37770'
                '#map=16/52.51628/-13.37770',
            'https://www.openstreetmap.org/?mlat=52.52&mlon=-13.38'
                '#map=13/52.52/-13.38',
          ),
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        expect('${mapOf(long).address}', exact, reason: '$platform');
        expect('${mapOf(area).address}', rough, reason: '$platform');
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
      'of an app for maps names no server',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final app = await open(tester, [
          message('', content: const PlaceContent(point: _gate)),
        ], size: phone);
        await app.tap(find.text('Open in maps'));
        expect(find.textContaining('Your app for maps'), findsOneWidget);
        expect(find.text('Server'), findsNothing);
        expect(find.textContaining('not encrypted'), findsNothing);
      },
    );
  });

  group('sending a place', () {
    final talk = [message('Where do we meet?')];

    testWidgets('has nothing chosen, and Enter sends nothing', (tester) async {
      final app = await open(tester, talk);
      await openDialog(app);
      expect(find.byType(PlaceDialog), findsOneWidget);
      expect(canSend(tester), isFalse);
      AppChoices<Object?> choices() => tester.widget(
        find.byWidgetPredicate((widget) => widget is AppChoices),
      );
      expect(choices().onChanged, isNull);
      await tester.enterText(field, '52,51628 13,37770');
      await app.settle();
      expect(choices().value, isNull);
      expect(canSend(tester), isFalse);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await app.settle();
      expect(choices().value, isNull);
      expect(timeline.sentNew, isEmpty);
      expect(find.byType(PlaceDialog), findsOneWidget);
    }, variant: _onMac);

    for (final (title, shown, uri) in [
      ('Exact place', _numbers, 'geo:52.51628,13.37770'),
      ('Approximate area', _areaNumbers, 'geo:52.52,13.38;u=1000'),
    ]) {
      testWidgets('sends what stands below "$title"', variant: _onMac, (
        tester,
      ) async {
        final app = await open(tester, talk);
        await openDialog(app);
        await tester.enterText(field, '52.51628, 13.37770');
        await app.settle();
        expect(find.textContaining(_numbers), findsOneWidget);
        expect(find.text('$_areaNumbers · within 1\u00a0km'), findsOneWidget);
        expect(find.textContaining(shown), findsOneWidget);
        await app.tap(find.text(title));
        await app.press('Send');
        expect(find.byType(PlaceDialog), findsNothing);
        final sent = timeline.sentNew.single as NewPlace;
        expect(sent.point.uri, uri);
        // It stands in the chat as it was shown.
        final card = tester.widget<AppPlaceCard>(find.byType(AppPlaceCard));
        expect(card.coordinates, shown);
        expect(app.opened, isEmpty);
      });
    }

    testWidgets('goes by keys alone', variant: _onMac, (tester) async {
      final app = await open(tester, talk);
      await openDialog(app);
      // The keyboard is in the field at once.
      tester.testTextInput.enterText('52.51628, 13.37770');
      await app.settle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await app.settle();
      await key(app, LogicalKeyboardKey.tab);
      await key(app, LogicalKeyboardKey.space);
      await key(app, LogicalKeyboardKey.tab);
      await key(app, LogicalKeyboardKey.enter);
      expect(
        (timeline.sentNew.single as NewPlace).point.uri,
        'geo:52.52,13.38;u=1000',
      );
    });

    testWidgets('answers what the field answers, and leaves its text', (
      tester,
    ) async {
      final app = await open(tester, talk);
      await key(
        app,
        LogicalKeyboardKey.keyA,
        held: [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.altLeft],
      );
      await tester.enterText(find.byType(EditableText).last, 'half a sen');
      await openDialog(app);
      await tester.enterText(field, '52.51628, 13.37770');
      await app.settle();
      await app.tap(find.text('Exact place'));
      await app.press('Send');
      expect(timeline.calls, contains('sendNew NewPlace > ${talk.single.id}'));
      expect(find.text('half a sen'), findsOneWidget);
      expect(find.byType(AppReplyBar), findsNothing);
    }, variant: _onMac);

    testWidgets('says why it did not work, and keeps what was typed', (
      tester,
    ) async {
      final app = await open(tester, talk);
      await openDialog(app);
      await tester.enterText(field, '52.51628, 13.37770');
      await app.settle();
      await app.tap(find.text('Exact place'));
      timeline.failure = AccountFailure.identityChanged;
      await app.press('Send');
      final texts = lookupAppLocalizations(const Locale('en'));
      expect(find.byType(PlaceDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PlaceDialog),
          matching: find.text(texts.failureIdentity),
        ),
        findsOneWidget,
      );
      expect(typedIn(tester).controller.text, '52.51628, 13.37770');
      await app.press('Send');
      expect(find.byType(PlaceDialog), findsNothing);
      expect(timeline.sentNew, hasLength(1));
    }, variant: _onMac);

    testWidgets('waits with what is wrong until somebody pauses', (
      tester,
    ) async {
      final app = await open(tester, talk);
      await openDialog(app);
      for (final text in ['5', '52', '52.', '52.5']) {
        tester.testTextInput.enterText(text);
        await tester.pump(const Duration(milliseconds: 300));
        expect(typedIn(tester).error, isNull, reason: text);
      }
      await tester.pump(AppDurations.linger);
      expect(typedIn(tester).error, contains('still missing'));
      // As soon as it is right again, nothing is said any more.
      tester.testTextInput.enterText('52.5 13.4');
      await tester.pump();
      expect(typedIn(tester).error, isNull);
      // Enter and pasting ask for an answer at once.
      tester.testTextInput.enterText('52.5 1');
      tester.testTextInput.enterText('52.5 ');
      await tester.pump();
      expect(typedIn(tester).error, isNull);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(typedIn(tester).error, contains('still missing'));
      tester.testTextInput.enterText('https://maps.example.test/abc');
      await tester.pump();
      expect(typedIn(tester).error, contains('Links are not opened'));
      expect(canSend(tester), isFalse);
      await app.settle();
    }, variant: _onMac);

    for (final isEncrypted in [true, false]) {
      testWidgets('says ${isEncrypted ? 'nothing' : 'who reads along'} in '
          '${isEncrypted ? 'an encrypted' : 'an open'} chat', (tester) async {
        final app = await open(tester, talk, isEncrypted: isEncrypted);
        await openDialog(app);
        expect(
          find.textContaining('can read the place'),
          isEncrypted ? findsNothing : findsOneWidget,
        );
      }, variant: _onMac);
    }

    testWidgets('leaves nothing of what was typed', variant: _onMac, (
      tester,
    ) async {
      final app = await open(tester, talk);
      await openDialog(app);
      await tester.enterText(field, '52.51628, 13.37770');
      await app.settle();
      await key(app, LogicalKeyboardKey.escape);
      expect(find.byType(PlaceDialog), findsNothing);
      expect(app.account.drafts, isEmpty);
      await openDialog(app);
      expect(typedIn(tester).controller.text, isEmpty);
      await tester.enterText(field, '52.51628, 13.37770');
      await app.lock();
      expect(find.textContaining('52.5'), findsNothing);
    });

    testWidgets('goes to its chat, also if another one is open by then', (
      tester,
    ) async {
      final app = await open(tester, talk);
      final other = FakeTimeline([message('elsewhere')]);
      app.account
        ..timelines['b'] = other
        ..addChat(chat('b', name: 'Mira'));
      await openDialog(app);
      await tester.enterText(field, '52.51628, 13.37770');
      await app.settle();
      await app.tap(find.text('Exact place'));
      ProviderScope.containerOf(tester.element(find.byType(HomeScreen)))
          .read(openChatProvider.notifier)
          .open('b');
      await app.settle();
      await app.press('Send');
      expect(tester.takeException(), isNull);
      expect(timeline.sentNew, hasLength(1));
      expect(other.sentNew, isEmpty);
      expect(find.byType(PlaceDialog), findsNothing);
    }, variant: _onMac);

    testWidgets('goes once, however often Send is pressed', variant: _onMac, (
      tester,
    ) async {
      final app = await open(tester, talk);
      await openDialog(app);
      await tester.enterText(field, '52.51628, 13.37770');
      await app.settle();
      await app.tap(find.text('Approximate area'));
      final stored = Completer<void>();
      timeline.storing = stored.future;
      final send = find.widgetWithText(AppButton, 'Send');
      await tester.tap(send);
      await tester.tap(send, warnIfMissed: false);
      await tester.pump();
      await tester.tap(send, warnIfMissed: false);
      // Neither beside it nor by Esc is it gone before it is known.
      await key(app, LogicalKeyboardKey.escape);
      expect(find.byType(PlaceDialog), findsOneWidget);
      stored.complete();
      await tester.pump();
      await tester.tap(send, warnIfMissed: false);
      await app.settle();
      expect(timeline.sentNew, hasLength(1));
      // The rounded point is given on, not one that is only shown rounded.
      expect((timeline.sentNew.single as NewPlace).point, _gate.area);
    });

    testWidgets('notices what changes in the chat meanwhile', (tester) async {
      final app = await open(tester, talk, isEncrypted: false);
      await openDialog(app);
      final warning = find.textContaining('can read the place');
      expect(warning, findsOneWidget);
      app.account.changeChat('a', isEncrypted: true);
      await app.settle();
      expect(warning, findsNothing);
      await tester.enterText(field, '52.51628, 13.37770');
      await app.settle();
      await app.tap(find.text('Exact place'));
      timeline.rights = const ChatRights();
      await app.settle();
      await app.press('Send');
      expect(timeline.sentNew, isEmpty);
      expect(find.byType(PlaceDialog), findsOneWidget);
      expect(typedIn(tester).controller.text, '52.51628, 13.37770');
    }, variant: _onMac);

    testWidgets('O is east in German', variant: _onMac, (tester) async {
      final app = await open(tester, talk, locale: const Locale('de'));
      await openDialog(app);
      await tester.enterText(field, '52,51628 N 13,37770 O');
      await app.settle();
      expect(typedIn(tester).error, isNull);
      expect(find.textContaining(_numbers), findsOneWidget);
    });

    testWidgets('stands below the files at the clip', variant: _onMac, (
      tester,
    ) async {
      final app = await open(tester, talk);
      await app.tap(find.bySemanticsLabel('Attach'));
      Iterable<String> picked() =>
          app.files.calls.where((call) => call.startsWith('pick'));
      expect(picked(), isEmpty);
      expect(find.text('Files'), findsOneWidget);
      await app.tap(find.text('Place'));
      expect(find.byType(PlaceDialog), findsOneWidget);
      await key(app, LogicalKeyboardKey.escape);
      // The key for files still chooses them at once.
      await key(
        app,
        LogicalKeyboardKey.keyO,
        held: [LogicalKeyboardKey.metaLeft],
      );
      expect(picked(), ['pick files']);
    });

    testWidgets('is not offered where nothing can be sent', variant: _onMac, (
      tester,
    ) async {
      final app = await open(tester, talk);
      timeline.rights = const ChatRights();
      await app.settle();
      await openDialog(app);
      expect(find.byType(PlaceDialog), findsNothing);
    });

    for (final (size, scale) in [(phone, 2.0), (const Size(360, 640), 1.3)]) {
      testWidgets('can be reached at ${size.width} and $scale', (tester) async {
        final app = await open(
          tester,
          talk,
          size: size,
          textScale: scale,
          locale: const Locale('de'),
          isEncrypted: false,
        );
        await app.tap(find.bySemanticsLabel('Anhängen'));
        await app.tap(find.text('Ort'));
        await tester.enterText(field, '52,51628 N 13,37770 O');
        await app.settle();
        await app.tap(find.text('Ungefähre Gegend'));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await app.press('Senden');
        expect(tester.takeException(), isNull);
        expect(timeline.sentNew, hasLength(1));
      }, variant: _onPhone);
    }
  });

  for (final locale in AppLocalizations.supportedLocales) {
    final texts = lookupAppLocalizations(locale);
    test('every problem has a sentence of its own in $locale', () {
      final sentences = {
        for (final problem in TypedPlaceProblem.values)
          texts.placeProblem(problem),
      };
      expect(sentences, hasLength(TypedPlaceProblem.values.length));
      // What they show as an example is understood here.
      final examples = RegExp('\u2066(.*?)\u2069')
          .allMatches(texts.placeProblem(TypedPlaceProblem.unclear))
          .map((match) => match[1]!);
      expect(examples, hasLength(2));
      for (final example in examples) {
        expect(
          readTypedPlace(example).point!.area,
          _gate.area,
          reason: example,
        );
      }
      expect(readTypedPlace(placeExample).point, _gate);
    });

    test('the distance is never smaller than it is in $locale', () {
      final mark = locale.languageCode == 'de' ? ',' : '.';
      final group = locale.languageCode == 'de' ? '.' : ',';
      for (final (metres, words) in [
        (0.4, '1\u00a0m'),
        (34.2, '35\u00a0m'),
        (999.0, '999\u00a0m'),
        (999.5, '1\u00a0km'),
        (1000.0, '1\u00a0km'),
        (1000.5, '1${mark}1\u00a0km'),
        (2500.0, '2${mark}5\u00a0km'),
        (40000000.0, '40${group}000\u00a0km'),
      ]) {
        expect(
          texts.placeAccuracy(GeoPoint(1, 1, accuracy: metres)),
          texts.placeWithin(words),
        );
      }
      expect(texts.placeAccuracy(const GeoPoint(1, 1)), isNull);
      expect(texts.placeAccuracy(const GeoPoint(1, 1, accuracy: 0)), isNull);
    });

    test('an area has no coordinates in any list in $locale', () {
      final content = PlaceContent(point: _gate.area);
      expect(texts.content(content), isNot(contains(RegExp(r'\d'))));
      expect(texts.contentInFull(content), contains(_areaNumbers));
    });
  }
}

/// Fails as soon as somebody uses it.
final class _NoClient implements HttpClient {
  _NoClient(this.requests);

  final List<String> requests;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    requests.add('${invocation.memberName}');
    throw const SocketException('no requests here');
  }
}
