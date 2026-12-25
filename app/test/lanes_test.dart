// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Where a text goes: the tabs above the field, threads, and that nothing but the
// user changes it.
import 'dart:async';
import 'dart:math' as math;

import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/place/place_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _phone = TargetPlatformVariant.only(TargetPlatform.android);
final _computers = const TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.linux,
});

const _all = ChatRights(
  canSend: true,
  canReact: true,
  canDeleteOwn: true,
  canPin: true,
  canStartThread: true,
  sendsThreads: true,
);
const _noThreads = ChatRights(canSend: true, canReact: true);

const _main = 'Message in the conversation';
String _in(String name) => 'Reply in the thread: \u2068$name\u2069';
String _tab(String name) => 'Thread: \u2068$name\u2069';

void main() {
  late FakeTimeline timeline;
  late FakeAccount account;
  late List<Message> history;
  var minute = 0;
  final start = DateTime.now().subtract(const Duration(hours: 9));

  Message say(String text, {String sender = ben, String? thread}) => message(
    text,
    sender: sender,
    threadId: thread,
    time: start.add(Duration(minutes: 6 * minute++)),
  );

  /// A question with [answers] in its thread.
  Message thread(String question, int answers) {
    final root = say(question);
    history.add(root);
    for (var i = 1; i <= answers; i++) {
      history.add(say('$question, answer $i', thread: root.id, sender: mira));
    }
    return root;
  }

  setUp(() {
    minute = 0;
    history = [];
  });

  Future<AppTester> open(
    WidgetTester tester, {
    Size size = desktop,
    ChatRights rights = _all,
    double textScale = 1,
  }) async {
    timeline = FakeTimeline(history.reversed.toList())..rights = rights;
    final app = await AppTester.create(tester);
    await app.createVault();
    app.sound = FakeSound(tester);
    final chats = [
      chat('a', name: 'Hut in January', isDirect: false),
      chat('z', name: 'Somewhere else', people: ['Mira']),
    ];
    final notes = <String, Map<LaneId, LaneNote>>{};
    app.newAccount = () {
      final messages = timeline.state.messages;
      // Each opening of the vault opens the chat anew, from what is stored.
      final rights = timeline.state.rights;
      timeline = FakeTimeline(messages)..rights = rights;
      return account = FakeAccount(chats: chats)
        ..timelines['a'] = timeline
        ..storedLaneNotes = notes;
    };
    await app.start(size: size, textScale: textScale);
    await app.unlock();
    await app.tap(find.text('Hut in January'));
    return app;
  }

  ProviderContainer content(AppTester app) => (app.phase as Unlocked).content;
  Drafts drafts(AppTester app) => content(app).read(draftsProvider);
  Finder field() => find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  String label(WidgetTester tester) =>
      tester.widget<AppComposer>(find.byType(AppComposer)).label;
  Finder tab(String label) =>
      find.byWidgetPredicate((w) => w is AppPressable && w.label == label);
  List<String> tabs(WidgetTester tester) => [
    for (final tab in tester.widget<AppLaneTabs>(find.byType(AppLaneTabs)).tabs)
      tab.label,
  ];
  String? selected(WidgetTester tester) {
    final row = tester.widget<AppLaneTabs>(find.byType(AppLaneTabs));
    return row.tabs.where((t) => t.id == row.selected).firstOrNull?.label;
  }

  Future<void> type(AppTester app, String text) async {
    await app.tester.enterText(field(), text);
    await app.settle();
  }

  Future<void> send(AppTester app, [String? text]) async {
    if (text != null) await type(app, text);
    await app.tap(
      tab(app.tester.widget<AppComposer>(find.byType(AppComposer)).sendLabel),
    );
  }

  Future<void> menu(AppTester app, String text, String entry) async {
    await app.tester.longPress(find.text(text).first);
    await app.settle();
    await app.tap(find.text(entry).last);
  }

  /// The menu of a message, on a computer with the other button.
  Future<void> choose(AppTester app, String text, String entry) async {
    // A tab can have the same words, and stands below.
    await app.tester.tap(find.text(text).first, buttons: kSecondaryButton);
    await app.settle();
    await app.tap(find.text(entry).last);
  }

  Future<void> key(
    AppTester app,
    LogicalKeyboardKey key, {
    List<LogicalKeyboardKey> held = const [],
  }) async {
    for (final modifier in held) {
      await app.tester.sendKeyDownEvent(modifier);
    }
    await app.tester.sendKeyEvent(key);
    for (final modifier in held.reversed) {
      await app.tester.sendKeyUpEvent(modifier);
    }
    await app.settle();
  }

  /// What a screen reader is told from now on.
  List<String> announcements(WidgetTester tester) {
    final said = <String>[];
    void handle(Future<Object?> Function(Object?)? handler) => tester
        .binding
        .defaultBinaryMessenger
        .setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          handler,
        );
    handle((message) async {
      if (message case {
        'type': 'announce',
        'data': {'message': final String text},
      }) {
        said.add(text);
      }
      return null;
    });
    addTearDown(() => handle(null));
    return said;
  }

  group('a chat without threads', () {
    testWidgets('looks and speaks as before', variant: _mac, (tester) async {
      history.addAll([say('one'), say('two')]);
      final app = await open(tester);
      expect(tester.getSize(find.byType(AppLaneTabs)).height, 0);
      expect(label(tester), 'Message');
      expect(find.byType(AppPressable).evaluate(), isNotEmpty);
      await type(app, 'three');
      expect(tab('Send'), findsOneWidget);
      await send(app, 'three');
      expect(timeline.calls.last, 'send three');
      for (final id in [
        AppAction.nextLane,
        AppAction.previousLane,
        AppAction.laneMenu,
        AppAction.finishLane,
      ]) {
        final registry = ActionScope.registryOf(tester.element(field()));
        expect(registry.canRun(id), isFalse, reason: id.name);
      }
    });
  });

  group('a message of a thread', () {
    testWidgets('says so above itself, and the way to the first one', (
      tester,
    ) async {
      thread('Who brings the raclette?', 1);
      history.add(say('something else'));
      await open(tester);
      // One answer is no lane.
      expect(tabs(tester), isEmpty);
      final caption = find.text(_tab('Who brings the raclette?'));
      expect(caption, findsOneWidget);
      expect(label(tester), 'Message');
      expect(
        find.bySemanticsLabel(
          RegExp(
            '${RegExp.escape(_tab('Who brings the raclette?'))}.*answer 1',
            dotAll: true,
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(caption);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Who brings the raclette?'), findsOneWidget);
    }, variant: _mac);

    testWidgets('begins a block, so that every lane is said', (tester) async {
      final root = say('question');
      history.addAll([
        root,
        message(
          'in the main lane',
          time: root.time.add(const Duration(seconds: 1)),
        ),
        message(
          'in the thread',
          threadId: root.id,
          time: root.time.add(const Duration(seconds: 2)),
        ),
        message(
          'also there',
          threadId: root.id,
          time: root.time.add(const Duration(seconds: 3)),
        ),
      ]);
      await open(tester);
      expect(find.text(_tab('question')), findsOneWidget);
    }, variant: _mac);

    testWidgets('says only that it is in a thread if its first message is not '
        'here, or says nothing', (tester) async {
      history.addAll([
        message('', content: const RedactedContent()),
        say('main'),
      ]);
      history.add(
        message(
          '',
          content: const UndecryptableContent(),
          threadId: history.first.id,
        ),
      );
      await open(tester);
      expect(find.text('In a thread'), findsOneWidget);
    }, variant: _mac);
  });

  group('the tabs', () {
    testWidgets('come with the second answer, and the main one stays chosen', (
      tester,
    ) async {
      final root = thread('Who brings the raclette?', 1);
      final app = await open(tester);
      expect(tabs(tester), isEmpty);
      timeline.receive(say('Me', thread: root.id));
      await app.settle();
      expect(tabs(tester), ['Conversation', _tab('Who brings the raclette?')]);
      expect(selected(tester), 'Conversation');
      expect(label(tester), _main);
      await send(app, 'to all');
      expect(timeline.calls.last, 'send to all');
    }, variant: _mac);

    testWidgets('say where a text goes, and it goes there', (tester) async {
      final root = thread('Who brings the raclette?', 2);
      final app = await open(tester);
      await type(app, 'I do');
      await app.tap(tab(_tab('Who brings the raclette?')));
      expect(label(tester), _in('Who brings the raclette?'));
      expect(tester.widget<EditableText>(field()).controller.text, 'I do');
      expect(tab('Send to the thread'), findsOneWidget);
      await send(app);
      expect(timeline.calls.last, 'send I do in ${root.id}');
      // It stays there for the next one.
      expect(selected(tester), _tab('Who brings the raclette?'));
      await send(app, 'and wine');
      expect(timeline.calls.last, 'send and wine in ${root.id}');
      await app.tap(tab('Conversation'));
      expect(label(tester), _main);
      await send(app, 'to all');
      expect(timeline.calls.last, 'send to all');
    }, variant: _mac);

    testWidgets('count what is unread, and all of it together', (tester) async {
      final a = thread('A thread', 2);
      thread('Another one', 2);
      final app = await open(tester);
      timeline.unreadOf = {a.id: 2};
      await app.settle();
      expect(tabs(tester), [
        'Conversation',
        '${_tab('A thread')}, 2 unread messages',
        _tab('Another one'),
      ]);
    }, variant: _mac);

    testWidgets('are called by the oldest answer if the question is gone, and '
        'quote nothing that was deleted', (tester) async {
      final root = message('', content: const RedactedContent());
      history = [
        root,
        say('First answer', thread: root.id),
        say('Second', thread: root.id),
      ];
      final app = await open(tester);
      expect(tabs(tester).last, _tab('First answer'));
      timeline.messages = history = [
        for (final m in history.reversed) FakeTimeline.deletedForTest(m),
      ];
      await app.settle();
      expect(find.textContaining('First answer'), findsNothing);
    }, variant: _mac);

    testWidgets('give up a name whose message is deleted, also without the '
        'first one', (tester) async {
      history.addAll([
        for (final text in ['First answer', 'Second'])
          say(text, thread: 'far away'),
      ]);
      final app = await open(tester);
      expect(tabs(tester).last, _tab('First answer'));
      timeline.messages = [
        for (final m in history.reversed) FakeTimeline.deletedForTest(m),
      ];
      timeline.unreadOf = {'far away': 1};
      await app.settle();
      expect(find.textContaining('First answer'), findsNothing);
    }, variant: _mac);

    testWidgets('that share one place are behind one button', (tester) async {
      final roots = [for (var i = 0; i < 5; i++) thread('Thread $i', 2)];
      final app = await open(tester, size: phone);
      timeline.unreadOf = {roots.last.id: 1};
      await app.settle();
      final row = tester.widget<AppLaneTabs>(find.byType(AppLaneTabs));
      expect(row.tabs, hasLength(3));
      expect(row.rest!.text, '+3');
      final before = {for (final tab in row.tabs) tab.label};
      await app.tap(tab(row.rest!.label));
      final hidden = [
        for (var i = 0; i < 5; i++)
          if (!before.contains(_tab('Thread $i'))) i,
      ];
      expect(hidden, hasLength(3));
      await app.tap(find.text(_tab('Thread ${hidden.first}')));
      expect(selected(tester), _tab('Thread ${hidden.first}'));
      final after = tester.widget<AppLaneTabs>(find.byType(AppLaneTabs));
      expect(after.tabs, hasLength(4));
      expect(after.rest!.text, '+2');
      await send(app, 'x');
      expect(timeline.calls.last, 'send x in ${roots[hidden.first].id}');
    }, variant: _phone);
  });

  group('names', () {
    testWidgets('that are the same are told apart by who and when', (
      tester,
    ) async {
      final a = thread('Hello', 2);
      history.add(say('Hello', sender: mira));
      for (var i = 0; i < 2; i++) {
        history.add(
          say('again', thread: history.last.threadId ?? history.last.id),
        );
      }
      final app = await open(tester);
      final labels = tabs(tester).skip(1).toList();
      expect(labels.toSet(), hasLength(2));
      expect(labels[0], startsWith('${_tab('Hello')}, \u2068Ben\u2069, '));
      expect(labels[1], startsWith('${_tab('Hello')}, \u2068Mira\u2069, '));
      await app.tap(tab(labels[0]));
      await send(app, 'x');
      expect(timeline.calls.last, 'send x in ${a.id}');
    }, variant: _mac);

    testWidgets('that are odd or from no text do no harm', (tester) async {
      final roots = <(MessageContent, String)>[
        (const TextContent('\u202Eabc\u2066 def'), 'abc def'),
        (const TextContent('ß is a letter'), 'ß is a letter'),
        (const TextContent('\u200B\u2060 \n'), 'question, answer'),
        (TextContent('👩‍👩‍👧' * 40), ''),
        (TextContent('W' * 5000), 'W' * 80),
      ];
      final names = <String>[];
      for (final (content, name) in roots) {
        final root = message('', content: content, time: say('').time);
        history.add(root);
        for (var i = 0; i < 2; i++) {
          history.add(say('question, answer', thread: root.id));
        }
        names.add(name);
      }
      final app = await open(tester, size: phone, textScale: 2);
      expect(tester.takeException(), isNull);
      final row = tester.widget<AppLaneTabs>(find.byType(AppLaneTabs));
      expect(row.tabs[1].name, 'abc def');
      expect(row.tabs[1].letter, 'A');
      expect(row.tabs[2].letter, 'ß');
      await app.tap(tab(row.rest!.label));
      expect(tester.takeException(), isNull);
      expect(find.text(_tab('question, answer')), findsOneWidget);
      expect(find.text(_tab('${'W' * 80}…')), findsOneWidget);
    }, variant: _phone);

    testWidgets('three hundred threads: what is new is first behind the '
        'button, and all can be reached', (tester) async {
      final roots = [for (var i = 0; i < 300; i++) thread('Topic $i', 2)];
      final app = await open(tester, size: phone);
      timeline.unreadOf = {roots[150].id: 120, roots[299].id: 3};
      await app.settle();
      final rest = tester.widget<AppLaneTabs>(find.byType(AppLaneTabs)).rest!;
      expect(rest.text, '+298');
      expect(rest.count, 123);
      await app.tap(tab(rest.label));
      final entries = tester
          .widget<AppMenuEntries>(find.byType(AppMenuEntries))
          .entries;
      expect(entries, hasLength(298));
      expect(entries[0].label, contains('Topic 299'));
      expect(entries[1].label, contains('Topic 150'));
      expect(entries[1].label, contains('120 unread'));
      expect(entries[2].label, contains('Topic 298'));
      await app.tap(find.textContaining('Topic 2\u2069'));
      expect(selected(tester), _tab('Topic 2'));
      await send(app, 'x');
      expect(timeline.calls.last, 'send x in ${roots[2].id}');
    }, variant: _phone);
  });

  group('Reply in thread', () {
    testWidgets('begins one, with a way back at once', (tester) async {
      history.addAll([say('Who drives?'), say('Hello')]);
      final app = await open(tester);
      await type(app, 'I can');
      await choose(app, 'Who drives?', 'Reply in thread');
      expect(tabs(tester), ['Conversation', _tab('Who drives?')]);
      expect(selected(tester), _tab('Who drives?'));
      expect(label(tester), _in('Who drives?'));
      await send(app);
      expect(timeline.calls.last, 'send I can in ${history.first.id}');
      expect(selected(tester), _tab('Who drives?'));
      await app.tap(tab('Conversation'));
      expect(label(tester), 'Message', reason: 'one answer is no lane');
      expect(tabs(tester), isEmpty);
      await send(app, 'to all');
      expect(timeline.calls.last, 'send to all');
    }, variant: _mac);

    testWidgets('leads to the thread that is there', (tester) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await choose(app, 'Who drives?', 'Reply in thread');
      expect(tabs(tester), hasLength(2));
      await send(app, 'I');
      expect(timeline.calls.last, 'send I in ${root.id}');
    }, variant: _mac);

    testWidgets('is not offered inside a thread, or without the right', (
      tester,
    ) async {
      thread('Who drives?', 1);
      final app = await open(tester);
      await tester.tap(
        find.text('Who drives?, answer 1'),
        buttons: kSecondaryButton,
      );
      await app.settle();
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Reply in thread'), findsNothing);
      await key(app, LogicalKeyboardKey.escape);
      timeline.rights = _noThreads;
      await app.settle();
      await tester.tap(find.text('Who drives?'), buttons: kSecondaryButton);
      await app.settle();
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Reply in thread'), findsNothing);
    }, variant: _mac);

    testWidgets('works with a finger', (tester) async {
      history.add(say('Who drives?'));
      final app = await open(tester, size: phone);
      await menu(app, 'Who drives?', 'Reply in thread');
      expect(label(tester), _in('Who drives?'));
      await app.picture('thread on a phone');
    }, variant: _phone);
  });

  group('an answer to one message', () {
    testWidgets('goes to the lane of that message, with the text', (
      tester,
    ) async {
      final root = thread('Who drives?', 2);
      history.add(say('Something else'));
      final app = await open(tester);
      await type(app, 'I can');
      await choose(app, 'Who drives?, answer 1', 'Reply');
      expect(selected(tester), _tab('Who drives?'));
      expect(label(tester), _in('Who drives?'));
      final answer = history[1].id;
      await send(app);
      expect(timeline.calls.last, 'send I can > $answer in ${root.id}');
      // And back: the message of the main lane is answered there.
      await choose(app, 'Something else', 'Reply');
      expect(selected(tester), 'Conversation');
      await send(app, 'yes');
      expect(timeline.calls.last, 'send yes > ${history.last.id}');
    }, variant: _mac);

    testWidgets('is let go of by another tab, unless it stands there', (
      tester,
    ) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await choose(app, 'Who drives?, answer 1', 'Reply');
      expect(find.byType(AppReplyBar), findsOneWidget);
      await app.tap(tab('Conversation'));
      expect(find.byType(AppReplyBar), findsNothing);
      await send(app, 'all');
      expect(timeline.calls.last, 'send all');
      // The first message stands in both.
      await choose(app, 'Who drives?', 'Reply');
      await app.tap(tab(_tab('Who drives?')));
      expect(find.byType(AppReplyBar), findsOneWidget);
      await send(app, 'you');
      expect(timeline.calls.last, 'send you > ${root.id} in ${root.id}');
    }, variant: _mac);

    testWidgets('without it the lane stays', (tester) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await choose(app, 'Who drives?, answer 1', 'Reply');
      await key(app, LogicalKeyboardKey.escape);
      expect(find.byType(AppReplyBar), findsNothing);
      expect(selected(tester), _tab('Who drives?'));
      await send(app, 'x');
      expect(timeline.calls.last, 'send x in ${root.id}');
    }, variant: _mac);
  });

  group('an edit', () {
    testWidgets('says that it is one and stays with its message; what waited '
        'keeps its lane', (tester) async {
      final root = thread('Who drives?', 2);
      final own = say('My car is small', sender: anna);
      history.add(own);
      final app = await open(tester);
      await app.tap(tab(_tab('Who drives?')));
      await type(app, 'half a thought');
      await choose(app, 'My car is small', 'Edit');
      expect(label(tester), 'Edit message');
      expect(tab('Save change'), findsOneWidget);
      await send(app, 'My car is large');
      expect(timeline.calls.last, 'edit ${own.id} My car is large');
      expect(
        tester.widget<EditableText>(field()).controller.text,
        'half a thought',
      );
      expect(label(tester), _in('Who drives?'));
      await send(app);
      expect(timeline.calls.last, 'send half a thought in ${root.id}');
    }, variant: _mac);

    testWidgets('ends when a tab is chosen, and can be brought back', (
      tester,
    ) async {
      thread('Who drives?', 2);
      final own = say('My car is small', sender: anna);
      history.add(own);
      final app = await open(tester);
      await type(app, 'waiting');
      await choose(app, 'My car is small', 'Edit');
      await type(app, 'My car is red');
      await app.tap(tab(_tab('Who drives?')));
      expect(tester.widget<EditableText>(field()).controller.text, 'waiting');
      expect(label(tester), _in('Who drives?'));
      expect(timeline.calls.where((c) => c.startsWith('edit')), isEmpty);
      await app.tap(find.text('Undo'));
      expect(label(tester), 'Edit message');
      expect(
        tester.widget<EditableText>(field()).controller.text,
        'My car is red',
      );
    }, variant: _mac);
  });

  group('everything else', () {
    ChosenFile file() =>
        ChosenFile.ofBytes('plan.txt', Uint8List.fromList([1, 2, 3]));

    testWidgets('a file goes to the thread that the preview names', (
      tester,
    ) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      app.files.chosen = PickedFiles([file()]);
      await app.tap(tab(_tab('Who drives?')));
      content(app)
          .read(waitingFilesProvider)
          .put(content(app).read(userIdProvider)!, 'a', PickedFiles([file()]));
      await app.settle();
      expect(
        find.text('To Hut in January · ${_tab('Who drives?')}'),
        findsOneWidget,
      );
      // It follows, also while it is open.
      drafts(app).setThread('a', null);
      await app.settle();
      expect(find.text('To Hut in January · Conversation'), findsOneWidget);
      drafts(app).setThread('a', root.id);
      await app.settle();
      await app.press('Send');
      await app.until(() => timeline.attachments.sent.isNotEmpty);
      expect(timeline.attachments.calls.last, 'send 1 in ${root.id}');
    }, variant: _mac);

    testWidgets('a place goes to the thread that its dialog names', (
      tester,
    ) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await app.tap(tab(_tab('Who drives?')));
      await key(
        app,
        LogicalKeyboardKey.keyO,
        held: [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.shiftLeft],
      );
      expect(find.byType(PlaceDialog), findsOneWidget);
      expect(
        find.text('To Hut in January · ${_tab('Who drives?')}'),
        findsOneWidget,
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(PlaceDialog),
          matching: find.byType(EditableText),
        ),
        '52.51628, 13.37770',
      );
      await app.settle();
      await app.tap(find.text('Exact place'));
      await app.press('Send');
      expect(timeline.calls.last, 'sendNew NewPlace in ${root.id}');
    }, variant: _mac);

    testWidgets('a recording goes where the tabs say when it is sent', (
      tester,
    ) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await app.tap(find.bySemanticsLabel('Record a voice message'));
      final sound = app.sound!;
      await app.until(() => sound.microphone.isOn);
      sound.microphone.speak(const Duration(seconds: 3));
      await app.settle();
      await app.tap(tab(_tab('Who drives?')));
      final sendVoice = find.bySemanticsLabel(
        RegExp('^Send.*${RegExp.escape(_tab('Who drives?'))}'),
      );
      expect(sendVoice, findsOneWidget);
      await app.tap(sendVoice);
      await app.until(() => timeline.attachments.sent.isNotEmpty);
      expect(timeline.attachments.calls.last, 'send 1 in ${root.id}');
    }, variant: _mac);
  });

  group('at the worst moment', () {
    testWidgets('a recording goes where it was sent to, although the tab is '
        'changed while it is finished', (tester) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await app.tap(tab(_tab('Who drives?')));
      await app.tap(find.bySemanticsLabel('Record a voice message'));
      await app.until(() => app.sound!.microphone.isOn);
      app.sound!.microphone.speak(const Duration(seconds: 3));
      await app.settle();
      await tester.tap(find.bySemanticsLabel(RegExp('^Send.*Who drives')));
      await tester.tap(tab('Conversation'));
      await app.until(() => timeline.attachments.sent.isNotEmpty);
      expect(timeline.attachments.calls.last, 'send 1 in ${root.id}');
    }, variant: _mac);

    testWidgets('nothing is sent before the field says where to', (
      tester,
    ) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await app.tap(tab(_tab('Who drives?')));
      await type(app, 'I');
      await app.lock();
      final waits = Completer<void>();
      final before = app.newAccount!;
      app.newAccount = () {
        final next = before();
        return next..readingLaneNotes = waits.future;
      };
      await app.unlock();
      final composer = tester.widget<AppComposer>(find.byType(AppComposer));
      expect(composer.label, isNot('Message'));
      if (composer.onSend case final send?) {
        send();
        await app.settle();
        expect(timeline.calls.last, 'send I in ${root.id}');
      }
      waits.complete();
      await app.settle();
      expect(label(tester), _in('Who drives?'));
    }, variant: _mac);

    testWidgets('a thread is not called after somebody who is ignored now', (
      tester,
    ) async {
      thread('Who drives?', 2);
      final app = await open(tester);
      unawaited(account.ignore(ben));
      await app.settle();
      expect(find.textContaining('Who drives?\u2069'), findsNothing);
      expect(tabs(tester).last, _tab('Who drives?, answer 1'));
    }, variant: _mac);

    testWidgets('the end of a poll begins no thread', (tester) async {
      history.add(
        message(
          '',
          content: const PollEndedContent(
            pollId: 'p',
            question: 'Which day?',
            isConfirmed: true,
          ),
        ),
      );
      final app = await open(tester);
      await tester.tap(
        find.textContaining('Which day?').first,
        buttons: kSecondaryButton,
      );
      await app.settle();
      expect(find.text('Reply'), findsOneWidget);
      expect(find.text('Reply in thread'), findsNothing);
    }, variant: _mac);

    testWidgets('a text that was sent does not come back with an undone edit', (
      tester,
    ) async {
      thread('Who drives?', 2);
      final own = say('My car is small', sender: anna);
      history.add(own);
      final app = await open(tester);
      await type(app, 'waiting');
      await choose(app, 'My car is small', 'Edit');
      await type(app, 'My car is red');
      await app.tap(tab(_tab('Who drives?')));
      await send(app);
      expect(timeline.calls.last, startsWith('send waiting in '));
      if (find.text('Undo').evaluate().isNotEmpty) {
        await app.tap(find.text('Undo'));
      }
      expect(drafts(app).all, isNot(contains('waiting')));
    }, variant: _mac);

    testWidgets('a thread is said once when its first message gets an ID', (
      tester,
    ) async {
      history.add(say('Hello'));
      final app = await open(tester);
      final said = announcements(tester);
      timeline.answer = FakeAnswer.waits;
      await send(app, 'Who drives?');
      await choose(app, 'Who drives?', 'Reply in thread');
      await type(app, 'I');
      timeline.answer = FakeAnswer.accepts;
      await app.settle();
      expect(said, [_in('Who drives?')]);
      await app.tap(tab('Conversation'));
      await app.settle();
      expect(said, [_in('Who drives?'), 'Message in the conversation']);
    }, variant: _mac);
  });

  group('the chosen lane comes back', () {
    testWidgets('after a lock, also with an empty field and a new thread', (
      tester,
    ) async {
      history.addAll([say('Who drives?'), say('Hello')]);
      final app = await open(tester);
      await choose(app, 'Who drives?', 'Reply in thread');
      await app.lock();
      await app.unlock();
      expect(label(tester), _in('Who drives?'));
      expect(tabs(tester), ['Conversation', _tab('Who drives?')]);
      await send(app, 'I');
      expect(timeline.calls.last, 'send I in ${history.first.id}');
      // And the main one is remembered as well.
      await app.tap(tab('Conversation'));
      await app.lock();
      await app.unlock();
      expect(label(tester), 'Message');
      await send(app, 'all');
      expect(timeline.calls.last, 'send all');
    }, variant: _mac);

    testWidgets('after another chat with its text, and without one only while '
        'the thread goes on', (tester) async {
      thread('Who drives?', 2);
      final alone = say('Who cooks?');
      history.add(alone);
      final app = await open(tester);
      Future<void> goAndComeBack() async {
        await app.tap(find.text('Somewhere else'));
        await app.tap(find.text('Hut in January'));
      }

      await app.tap(tab(_tab('Who drives?')));
      await goAndComeBack();
      expect(label(tester), _in('Who drives?'));

      await choose(app, 'Who cooks?', 'Reply in thread');
      await type(app, 'I do');
      await goAndComeBack();
      expect(label(tester), _in('Who cooks?'));
      await send(app);
      expect(timeline.calls.last, 'send I do in ${alone.id}');

      // Nothing was written, and there is no such lane.
      await goAndComeBack();
      expect(label(tester), _main);
    }, variant: _mac);

    testWidgets('although its first message is not loaded', (tester) async {
      history.add(say('Hello'));
      final app = await open(tester);
      timeline.elsewhere['far'] = message('far away');
      drafts(app)
        ..setThread('a', 'far')
        ..keep('a', 'half a thought');
      await app.lock();
      await app.unlock();
      expect(label(tester), 'Reply in the thread');
      expect(selected(tester), 'Thread');
      await send(app);
      expect(timeline.calls.last, 'send half a thought in far');
    }, variant: _mac);
  });

  group('a first message that is not sent yet', () {
    testWidgets('takes the field along when it gets its final ID', (
      tester,
    ) async {
      history.add(say('Hello'));
      final app = await open(tester);
      timeline.answer = FakeAnswer.waits;
      await send(app, 'Who drives?');
      await choose(app, 'Who drives?', 'Reply in thread');
      final before = drafts(app).threadOf('a');
      await type(app, 'I');
      timeline.answer = FakeAnswer.accepts;
      await app.settle();
      final after = timeline.state.messages.first.id;
      expect(after, isNot(before));
      expect(drafts(app).threadOf('a'), after);
      expect(selected(tester), _tab('Who drives?'));
      expect(tabs(tester), hasLength(2));
      await send(app);
      expect(timeline.calls.last, 'send I in $after');
    }, variant: _mac);

    testWidgets('and is taken back leaves the text where it is, and nothing is '
        'sent until somebody decides', (tester) async {
      history.add(say('Hello'));
      final app = await open(tester);
      timeline.answer = FakeAnswer.refuses;
      await send(app, 'Who drives?');
      await choose(app, 'Who drives?', 'Reply in thread');
      await type(app, 'I');
      await choose(app, 'Who drives?', 'Take back');
      expect(selected(tester), _tab('Who drives?'));
      expect(label(tester), _in('Who drives?'));
      expect(find.textContaining('was taken back'), findsOneWidget);
      final composer = tester.widget<AppComposer>(find.byType(AppComposer));
      expect(composer.onSend, isNull);
      expect(composer.onAttach, isNull);
      final calls = timeline.calls.length;
      await key(app, LogicalKeyboardKey.enter);
      expect(timeline.calls, hasLength(calls));
      await app.press('Write to the conversation');
      expect(label(tester), 'Message');
      expect(tester.widget<EditableText>(field()).controller.text, 'I');
      await send(app);
      expect(timeline.calls.last, 'send I');
    }, variant: _mac);

    testWidgets('and is taken back leads an empty field to the main lane, and '
        'says so', (tester) async {
      history.add(say('Hello'));
      final app = await open(tester);
      timeline.answer = FakeAnswer.refuses;
      await send(app, 'Who drives?');
      await choose(app, 'Who drives?', 'Reply in thread');
      await choose(app, 'Who drives?', 'Take back');
      expect(find.textContaining('writes to the conversation'), findsOneWidget);
      expect(label(tester), 'Message');
      expect(tabs(tester), isEmpty);
    }, variant: _mac);
  });

  group('a chat that cannot send into threads', () {
    testWidgets('answers in the main lane and says so', (tester) async {
      thread('Who drives?', 2);
      final app = await open(tester, rights: _noThreads);
      await type(app, 'I');
      await app.tap(tab(_tab('Who drives?')));
      expect(
        find.textContaining('can be sent into threads here'),
        findsOneWidget,
      );
      expect(selected(tester), 'Conversation');
      expect(find.byType(AppReplyBar), findsOneWidget);
      await send(app);
      expect(timeline.calls.last, 'send I > ${history.last.id}');
      await choose(app, 'Who drives?, answer 1', 'Reply');
      expect(
        find.textContaining('can be sent into threads here'),
        findsOneWidget,
      );
      await send(app, 'you');
      expect(timeline.calls.last, 'send you > ${history[1].id}');
    }, variant: _mac);

    testWidgets('since a moment ago, sends nothing until somebody decides', (
      tester,
    ) async {
      thread('Who drives?', 2);
      final app = await open(tester);
      await app.tap(tab(_tab('Who drives?')));
      await type(app, 'I');
      timeline.rights = _noThreads;
      await app.settle();
      expect(selected(tester), _tab('Who drives?'));
      expect(
        tester.widget<AppComposer>(find.byType(AppComposer)).onSend,
        isNull,
      );
      expect(find.text('Nothing can be sent to the thread'), findsOneWidget);
      await app.press('Answer in the conversation');
      expect(selected(tester), 'Conversation');
      await send(app);
      expect(timeline.calls.last, 'send I > ${history.last.id}');
    }, variant: _mac);
  });

  group('finishing a thread', () {
    Future<void> finish(AppTester app, String name) async {
      await app.tester.tap(tab(_tab(name)), buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text('Finish thread'));
    }

    testWidgets('closes its tab here, until something new comes', (
      tester,
    ) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await app.tap(tab(_tab('Who drives?')));
      await finish(app, 'Who drives?');
      expect(find.textContaining('finished on this device'), findsOneWidget);
      expect(label(tester), 'Message');
      expect(tabs(tester), isEmpty);
      await app.lock();
      await app.unlock();
      expect(tabs(tester), isEmpty);
      timeline.receive(say('Wait', thread: root.id));
      await app.settle();
      expect(tabs(tester), hasLength(2));
      expect(selected(tester), 'Conversation');
    }, variant: _mac);

    testWidgets('waits for what is unread, and refuses while the field has '
        'something for it', (tester) async {
      final root = thread('Who drives?', 2);
      final app = await open(tester);
      await app.tap(tab(_tab('Who drives?')));
      await type(app, 'half a thought');
      await finish(app, 'Who drives?');
      expect(
        find.textContaining('still something in the field'),
        findsOneWidget,
      );
      expect(selected(tester), _tab('Who drives?'));
      await type(app, '');
      await app.tap(tab('Conversation'));
      timeline.unreadOf = {root.id: 1};
      await app.settle();
      await app.tester.tap(
        tab('${_tab('Who drives?')}, 1 unread message'),
        buttons: kSecondaryButton,
      );
      await app.settle();
      await app.tap(find.text('Finish thread'));
      expect(find.textContaining('closes once'), findsOneWidget);
      expect(tabs(tester), hasLength(2));
      timeline.unreadOf = {};
      await app.settle();
      expect(tabs(tester), isEmpty);
    }, variant: _mac);
  });

  testWidgets('everything can be done by keys alone', variant: _computers, (
    tester,
  ) async {
    final isMac = debugDefaultTargetPlatformOverride == TargetPlatform.macOS;
    final alt = [
      if (isMac) LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.altLeft,
    ];
    final a = thread('Who drives?', 2);
    final b = thread('Who cooks?', 2);
    final other = say('What about wine?');
    history.add(other);
    final app = await open(tester);
    tester.testTextInput.enterText('one');
    await app.settle();
    await key(app, LogicalKeyboardKey.arrowRight, held: alt);
    expect(selected(tester), _tab('Who drives?'));
    await key(app, LogicalKeyboardKey.enter);
    expect(timeline.calls.last, 'send one in ${a.id}');
    await key(app, LogicalKeyboardKey.arrowRight, held: alt);
    tester.testTextInput.enterText('two');
    await app.settle();
    await key(app, LogicalKeyboardKey.enter);
    expect(timeline.calls.last, 'send two in ${b.id}');
    // No further: the first one does not come after the last.
    await key(app, LogicalKeyboardKey.arrowRight, held: alt);
    expect(selected(tester), _tab('Who cooks?'));

    // The menu of the tab, and an entry of it.
    await key(
      app,
      isMac ? LogicalKeyboardKey.keyY : LogicalKeyboardKey.keyL,
      held: alt,
    );
    expect(find.text('Go to the first message'), findsOneWidget);
    await key(app, LogicalKeyboardKey.escape);

    // Finished, and the main lane is chosen.
    await key(
      app,
      LogicalKeyboardKey.enter,
      held: [LogicalKeyboardKey.altLeft],
    );
    expect(tabs(tester), hasLength(2));
    expect(selected(tester), 'Conversation');

    // The same keys again have nothing to finish, and send nothing.
    tester.testTextInput.enterText('three');
    await app.settle();
    final calls = timeline.calls.length;
    await key(
      app,
      LogicalKeyboardKey.enter,
      held: [LogicalKeyboardKey.altLeft],
    );
    expect(timeline.calls, hasLength(calls));

    // A new thread, from the message that the keyboard is at.
    await key(app, LogicalKeyboardKey.keyK, held: alt);
    await key(app, LogicalKeyboardKey.keyK, held: alt);
    await key(app, LogicalKeyboardKey.keyK, held: alt);
    await key(
      app,
      LogicalKeyboardKey.keyA,
      held: [...alt, LogicalKeyboardKey.shiftLeft],
    );
    expect(label(tester), startsWith('Reply in the thread'));
  });

  testWidgets('a screen reader hears it when the lane changes', (tester) async {
    final said = announcements(tester);
    final root = thread('Who drives?', 1);
    final app = await open(tester);
    // Tabs that come change nothing for the field.
    timeline.receive(say('Me', thread: root.id));
    await app.settle();
    expect(tabs(tester), hasLength(2));
    expect(said, isEmpty);
    await app.tap(tab(_tab('Who drives?')));
    expect(said, [_in('Who drives?')]);
    await app.tap(tab('Conversation'));
    expect(said.last, _main);
  }, variant: _mac);

  group('nobody but the user changes the lane', () {
    testWidgets('in 1,000 random sequences of messages, jumps and notices', (
      tester,
    ) async {
      history.add(say('Hello'));
      final app = await open(tester);
      final box = content(app);
      var changes = 0, sent = 0, choices = 0;
      for (var seed = 0; seed < 1000; seed++) {
        final random = math.Random(seed);
        final id = 'r$seed';
        var clock = start;
        final roots = <String>[];
        Message next({bool isOwn = false}) {
          clock = clock.add(Duration(seconds: random.nextInt(900)));
          final inThread = roots.isNotEmpty && random.nextInt(3) > 0;
          return message(
            'm',
            sender: isOwn ? anna : ben,
            time: clock,
            threadId: inThread ? roots[random.nextInt(roots.length)] : null,
          );
        }

        final first = <Message>[];
        for (var i = 0; i < 8; i++) {
          final message = next();
          if (message.threadId == null) roots.add(message.id);
          first.add(message);
        }
        final older = first.take(random.nextInt(4)).toList();
        final line = FakeTimeline(
          first.skip(older.length).toList().reversed.toList(),
          older: older.reversed.toList(),
        )..rights = _all;
        account.timelines[id] = line;
        final watch = box.listen(lanesProvider(id), (_, _) {});
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump(const Duration(milliseconds: 1));
        expect(box.read(timelineProvider(id)).isOpen, isTrue);
        final controller = box.read(timelineProvider(id).notifier);
        final lanes = box.read(lanesProvider(id).notifier);
        final texts = box.read(draftsProvider);

        // What the user has chosen, by the stable key of the first message.
        String? wanted;
        String? keyOf(String? thread) => thread == null
            ? null
            : line.state.messages
                      .where((m) => m.id == thread || m.key == thread)
                      .firstOrNull
                      ?.key ??
                  thread;
        void choose() {
          final tabs = box.read(lanesProvider(id)).tabs;
          String? to;
          if (random.nextBool() && tabs.isNotEmpty) {
            to = tabs[random.nextInt(tabs.length)].threadId;
          } else {
            final any =
                line.state.messages[random.nextInt(line.state.messages.length)];
            // Also of a thread whose first message is not loaded.
            to = any.threadId ?? any.id;
          }
          lanes.choose(to);
          wanted = keyOf(to);
          choices++;
        }

        choose();
        for (var step = 0; step < 14; step++) {
          switch (random.nextInt(11)) {
            case 0 || 1 || 2:
              line.receive(next());
            case 3:
              await controller.loadOlder();
            case 4:
              // Another chat asks for this one, at a message.
              box
                  .read(jumpProvider.notifier)
                  .open(
                    id,
                    messageId: line
                        .state
                        .messages[random.nextInt(line.state.messages.length)]
                        .id,
                  );
            case 5:
              account.tell('a', [next()]);
            case 6:
              line.unreadOf = {
                for (final root in roots)
                  if (random.nextBool()) root: 1 + random.nextInt(4),
              };
            case 7:
              line.answer =
                  FakeAnswer.values[random.nextInt(FakeAnswer.values.length)];
              await line.send('own', target: controller.sendTarget);
            case 8:
              // A gap: only the newest are left.
              final all = line.state.messages;
              if (all.length > 3 && all.every((m) => !m.isMine)) {
                line.messages = all.take(3).toList();
              }
            case 9:
              texts.keep(id, random.nextBool() ? 'text' : '');
            case 10:
              final all = line.state.messages;
              final gone = all[random.nextInt(all.length)];
              if (!gone.isMine) {
                line.messages = [
                  for (final m in all)
                    if (m.id == gone.id) FakeTimeline.deletedForTest(m) else m,
                ];
              }
          }
          await tester.pump(const Duration(milliseconds: 1));
          final now = box.read(lanesProvider(id));
          final chosen = texts.threadOf(id);
          if (keyOf(chosen) != wanted) changes++;
          // The tab says the same as what every sender asks.
          expect(now.selected?.threadId, chosen, reason: 'seed $seed, $step');
          expect(controller.sendTarget.threadId, chosen);
          if (random.nextInt(6) == 0) choose();
        }
        line.answer = FakeAnswer.accepts;
        await tester.pump();
        await controller.send('at last');
        final to = texts.threadOf(id);
        expect(
          line.calls.last,
          to == null ? startsWith('send at last') : endsWith(' in $to'),
          reason: 'seed $seed: ${texts.failureOf(id)}',
        );
        sent++;
        watch.close();
        await tester.pump();
      }
      expect(changes, 0);
      expect(sent, 1000);
      expect(choices, greaterThan(2000));
    }, variant: _mac);
  });
}
