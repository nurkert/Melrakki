// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';
const root = r'$root';

/// A chat with one thread, oldest first. What begins with a `t` is in it.
const talk = ['root', 'm1', 't1', 'm2', 't2', 'm3', 't3', 'm4'];

String idOf(String name) => '\$$name';

/// The message [name]. In the thread if it begins with a `t`.
Map<String, Object?> say(String name, {String sender = bob, String? thread}) {
  final of = thread ?? (name.startsWith('t') ? root : null);
  return {
    ...event('m.room.message', {
      'msgtype': 'm.text',
      'body': name,
      if (of != null)
        'm.relates_to': {
          'rel_type': 'm.thread',
          'event_id': of,
          'is_falling_back': true,
          'm.in_reply_to': {'event_id': of},
        },
    }, sender: sender),
    'event_id': idOf(name),
  };
}

/// That [user] has read up to the message [name], in one lane or in all.
Map<String, Object?> receipt(
  String name, {
  String user = userId,
  String type = 'm.read.private',
  String? thread,
  int time = 1000,
}) => {
  idOf(name): {
    type: {
      user: {'ts': time, 'thread_id': ?thread},
    },
  },
};

/// How far each lane of a chat is read, here and for the others.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<ChatTimeline> open() async {
    account = await storage.openAccount(httpClient: server);
    return account!.openTimeline(roomId);
  }

  /// A chat in which [timeline] is new and the server counts [unread]. What was
  /// said before is read.
  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    int? unread,
    List<Map<String, Object?>> state = const [],
  }) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(
      server,
      [say('before')],
      state: [
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        ...state,
      ],
    );
    server
      ..pushEphemeral('m.receipt', receipt('before'))
      ..pushRoom(timeline: timeline, unread: unread ?? timeline.length);
    final opened = await account!.openTimeline(roomId);
    final last = timeline.lastWhere((event) {
      final relation = (event['content']! as Map)['m.relates_to'] as Map?;
      return const {
        null,
        'm.thread',
        'm.reference',
      }.contains(relation?['rel_type']);
    })['event_id'];
    await opened.shows((s) => s.messages.any((m) => m.id == last));
    return opened;
  }

  /// Waits until the list counts [unread] messages, and says what it counts if
  /// it never does.
  Future<void> counts(int unread) async {
    await until(
      account!.chatUpdates,
      () => account!.chats,
      (chats) => chats.single.unread == unread,
      timeout: const Duration(seconds: 3),
    ).onError<TimeoutException>((_, _) => account!.chats);
    expect(account!.chats.single.unread, unread);
  }

  /// Who has read up to which message, as it is shown.
  Map<String, List<String>> marks(TimelineState state) => {
    for (final m in state.messages.reversed)
      if (m.readBy.isNotEmpty)
        (m.content as TextContent).text: [
          for (final r in m.readBy) r.person.name,
        ],
  };

  group('read elsewhere', () {
    test('the main lane alone leaves the thread unread', () async {
      await chat([for (final name in talk) say(name)]);
      await counts(8);
      server.pushEphemeral('m.receipt', receipt('m4', thread: 'main'));
      await counts(3);
    });

    test('the thread alone leaves the main lane unread', () async {
      await chat([for (final name in talk) say(name)]);
      await counts(8);
      server.pushEphemeral('m.receipt', receipt('t2', thread: root));
      await counts(6);
    });

    test('an own message in one lane leaves the others unread', () async {
      await chat([
        for (final name in talk) say(name),
        say('t-own', sender: userId),
      ], unread: 8);
      await counts(5);
    });
  });

  group('read by others', () {
    test('the main lane alone says nothing about the thread', () async {
      final timeline = await chat([
        for (final name in talk) say(name, sender: userId),
      ]);
      server.pushEphemeral(
        'm.receipt',
        receipt('m4', user: bob, type: 'm.read', thread: 'main'),
      );
      await timeline.shows((s) => marks(s).isNotEmpty);
      // The newest one of the main lane, and none of the thread.
      expect(marks(timeline.state), {
        'm4': ['Bob'],
      });
      server.pushEphemeral(
        'm.receipt',
        receipt('t1', user: bob, type: 'm.read', thread: root),
      );
      await timeline
          .shows((s) => marks(s).length == 2)
          .timeout(const Duration(seconds: 3))
          .onError<TimeoutException>((_, _) => timeline.state);
      expect(marks(timeline.state), {
        't1': ['Bob'],
        'm4': ['Bob'],
      });
    });

    test('the thread alone says nothing about the main lane', () async {
      final timeline = await chat([
        for (final name in talk) say(name, sender: userId),
      ]);
      server.pushEphemeral('m.receipt', {
        ...receipt('m1', user: bob, type: 'm.read', thread: 'main'),
        ...receipt('t3', user: bob, type: 'm.read', thread: root),
      });
      await timeline.shows((s) => marks(s).containsKey('t3'));
      expect(marks(timeline.state), {
        'm1': ['Bob'],
        't3': ['Bob'],
      });
    });

    test('everything and then one lane further', () async {
      final timeline = await chat([
        for (final name in talk) say(name, sender: userId),
      ]);
      Future<void> stands(Map<String, List<String>> wanted) async {
        await timeline
            .shows((s) => '${marks(s)}' == '$wanted')
            .timeout(const Duration(seconds: 3))
            .onError<TimeoutException>((_, _) => timeline.state);
        expect(marks(timeline.state), wanted);
      }

      void push(String name, [String? thread]) => server.pushEphemeral(
        'm.receipt',
        receipt(name, user: bob, type: 'm.read', thread: thread),
      );
      push('t2');
      await stands({
        't2': ['Bob'],
      });
      // Older than what was read of all: it says nothing new.
      push('m1', 'main');
      push('t1', root);
      push('m3', 'main');
      await stands({
        't2': ['Bob'],
        'm3': ['Bob'],
      });
      push('t3', root);
      await stands({
        'm3': ['Bob'],
        't3': ['Bob'],
      });
      push('m4');
      await stands({
        'm4': ['Bob'],
      });
      // Whoever writes in a lane has read what is above in it.
      server.pushRoom(timeline: [say('t-bob')]);
      await stands({
        'm4': ['Bob'],
        't-bob': ['Bob'],
      });
      server.pushEphemeral(
        'm.receipt',
        receipt('t1', user: carol, type: 'm.read', thread: root),
      );
      await stands({
        't1': ['Carol'],
        'm4': ['Bob'],
        't-bob': ['Bob'],
      });
    });
  });

  Future<void> eventually(bool Function() test) => until<void>(
    Stream<void>.periodic(const Duration(milliseconds: 10)),
    () {},
    (_) => test(),
  );

  /// Long enough for whatever should not be sent.
  Future<void> pause() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

  /// What the server was told about reading, in its order: the last read event,
  /// its lane, and which receipt it was.
  List<(String, String?, String)> told() => [
    for (final Call(:path, :body) in server.calls)
      if (path.endsWith('/read_markers'))
        for (final MapEntry(:key, :value) in body.entries) ('$value', null, key)
      else if (path.split('/') case [_, _, _, 'receipt', final type, final id])
        (
          Uri.decodeComponent(id),
          body['thread_id'] as String?,
          Uri.decodeComponent(type),
        ),
  ];
  const private = 'm.read.private';

  Future<void> read(Map<String?, String> lanes, {bool tellOthers = false}) =>
      account!.markRead(
        roomId,
        lanes: {
          for (final MapEntry(:key, :value) in lanes.entries) key: idOf(value),
        },
        tellOthers: tellOthers,
      );

  Future<void> readAll([String? name]) => account!.markRead(
    roomId,
    messageId: name == null ? null : idOf(name),
    tellOthers: false,
  );

  test('every mix of the signs of reading counts right', () async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    const signs = ['all', 'main', 'thread', 'fully read', 'own'];
    // Each sign is the furthest one in some of the mixes.
    const places = [
      {'all': 'm1', 'main': 'm2', 'thread': 't2', 'fully read': 'm3'},
      {'all': 't3', 'main': 'm1', 'thread': 't1', 'fully read': 'm2'},
      {'all': 'm2', 'main': 'm4', 'thread': 't3', 'fully read': 'm1'},
    ];
    final wanted = <String, Map<String?, int>>{};
    final chats = <String, Object?>{};
    for (final (p, at) in places.indexed) {
      for (final own in ['m-own', 't-own']) {
        for (var mix = 0; mix < 32; mix++) {
          final there = {
            for (final (i, sign) in signs.indexed)
              if (mix & 1 << i != 0) sign,
          };
          final chat = '!$p-$own-$mix:example.test';
          String name(String message) => '$message/$chat';
          final messages = [
            for (final message in talk) ...[
              message,
              // Below the third one of either lane.
              if (message == 'm2' && there.contains('own')) own,
            ],
          ];
          // The rule in its plainest form.
          bool isRead(String message) {
            final isMain = !message.startsWith('t');
            final here = messages.indexOf(message);
            return [
              if (there.contains('all')) at['all']!,
              if (there.contains('main') && isMain) at['main']!,
              if (there.contains('fully read') && isMain) at['fully read']!,
              if (there.contains('thread') && !isMain) at['thread']!,
              if (there.contains('own') && isMain == (own == 'm-own')) own,
            ].any((end) => messages.indexOf(end) >= here);
          }

          final unread = <String?, int>{};
          for (final message in talk) {
            if (isRead(message)) continue;
            final lane = message.startsWith('t') ? idOf(name('root')) : null;
            unread.update(lane, (n) => n + 1, ifAbsent: () => 1);
          }
          wanted[chat] = unread;
          chats[chat] = {
            'unread_notifications': {'notification_count': 20},
            'state': {
              'events': [
                event('m.room.create', {}, stateKey: ''),
                member(userId),
              ],
            },
            'timeline': {
              'events': [
                for (final message in messages)
                  say(
                    name(message),
                    sender: message == own ? userId : bob,
                    thread: message.startsWith('t') ? idOf(name('root')) : null,
                  ),
              ],
            },
            'ephemeral': {
              'events': [
                for (final (sign, thread) in [
                  ('all', null),
                  ('main', 'main'),
                  ('thread', idOf(name('root'))),
                ])
                  if (there.contains(sign))
                    {
                      'type': 'm.receipt',
                      'content': receipt(name(at[sign]!), thread: thread),
                    },
              ],
            },
            'account_data': {
              'events': [
                if (there.contains('fully read'))
                  {
                    'type': 'm.fully_read',
                    'content': {'event_id': idOf(name(at['fully read']!))},
                  },
              ],
            },
          };
        }
      }
    }
    server.push({
      'rooms': {'join': chats},
    });
    int sum(Map<String?, int> counts) => counts.values.fold(0, (a, b) => a + b);
    final list = await until(
      account!.chatUpdates,
      () => account!.chats,
      (list) =>
          list.length == wanted.length &&
          list.every((c) => c.unread == sum(wanted[c.id]!)),
      timeout: const Duration(seconds: 10),
    ).onError<TimeoutException>((_, _) => account!.chats);
    expect(
      {for (final chat in list) chat.id: chat.unread},
      {for (final chat in wanted.keys) chat: sum(wanted[chat]!)},
    );
    final found = <String, Map<String?, int>>{};
    for (final chat in wanted.keys) {
      final timeline = await account!.openTimeline(chat);
      found[chat] = timeline.state.unreadOf;
      await timeline.close();
    }
    expect(found, wanted);
    // Not all of them the same, or the test would show nothing.
    expect(
      {for (final counts in wanted.values) sum(counts)},
      {for (var i = 0; i <= 8; i++) i},
    );
  });

  group('reading single lanes', () {
    test('tells the server each of them, and nothing of the others', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      await counts(8);
      expect(timeline.state.unreadOf, {null: 5, root: 3});
      await read({root: 't2'});
      await timeline.shows((s) => s.unreadOf[root] == 1);
      expect(timeline.state.unreadOf, {null: 5, root: 1});
      expect(timeline.state.readUpToOf, {root: idOf('t2')});
      expect(timeline.state.readUpTo, idOf('before'));
      await counts(6);
      await eventually(() => told().isNotEmpty);
      await read({null: 'm4'});
      await timeline.shows((s) => s.unreadOf[null] == null);
      expect(timeline.state.unreadOf, {root: 1});
      expect(timeline.state.readUpToOf, {root: idOf('t2'), null: idOf('m4')});
      // Up to the one before the unread message.
      expect(timeline.state.readUpTo, idOf('m3'));
      await counts(1);
      await eventually(() => told().length > 1);
      await read({null: 'm4', root: 't3'});
      await timeline.shows((s) => s.unreadOf.isEmpty);
      expect(timeline.state.readUpTo, idOf('m4'));
      await counts(0);
      await eventually(() => told().length > 2);
      // Again, and back to an older one: nothing is told.
      await read({null: 'm2', root: 't1'});
      await pause();
      expect(told(), [
        (idOf('t2'), root, private),
        (idOf('m4'), 'main', private),
        (idOf('t3'), root, private),
      ]);
    });

    test('tells the others only by choice', () async {
      await chat([for (final name in talk) say(name)]);
      await read({root: 't1'}, tellOthers: true);
      await eventually(() => told().length == 2);
      await read({root: 't2'});
      await eventually(() => told().length == 3);
      expect(told(), [
        (idOf('t1'), root, private),
        (idOf('t1'), root, 'm.read'),
        (idOf('t2'), root, private),
      ]);
    });

    test('names what follows in the lane, but nothing of another', () async {
      Map<String, Object?> named(String name, Map<String, Object?> event) => {
        ...event,
        'event_id': idOf(name),
      };
      await chat([
        for (final name in talk) say(name),
        named('edit of t3', edit(idOf('t3'), 'changed', sender: bob)),
        named('like of m4', reaction(idOf('m4'), '👍', sender: bob)),
        named('like of t1', reaction(idOf('t1'), '👍', sender: bob)),
        named('like of unknown', reaction(r'$far-away', '👍', sender: bob)),
      ], unread: 8);
      await read({root: 't3', null: 'm3'});
      await eventually(() => told().length == 2);
      expect(told(), [
        (idOf('like of t1'), root, private),
        (idOf('m3'), 'main', private),
      ]);
      await read({null: 'm4'});
      await eventually(() => told().length == 3);
      expect(told().last, (idOf('like of m4'), 'main', private));
    });

    test('names no deleted message', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      server.pushRoom(timeline: [redaction(idOf('t3'), sender: bob)]);
      await timeline.shows(
        (s) => s.messages.any((m) => m.content is RedactedContent),
      );
      await read({root: 't3'});
      await timeline.shows((s) => s.unreadOf[root] == null);
      await eventually(() => told().isNotEmpty);
      expect(told(), [(idOf('t2'), root, private)]);
    });

    test('is refused for a message of another lane', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      for (final lanes in [
        {null: 't1'},
        {root: 'm1'},
        {root: 'root'},
        {null: 'm4', root: 'm2'},
        {r'$another': 't1'},
      ]) {
        await expectLater(read(lanes), failsWith(AccountFailure.refused));
      }
      await read({});
      await pause();
      expect(told(), isEmpty);
      expect(timeline.state.unreadOf, {null: 5, root: 3});
    });

    test('keeps the order offline and over a restart', () async {
      await chat([for (final name in talk) say(name)]);
      server.goOffline();
      await read({root: 't2'});
      await read({null: 'm3', root: 't3'});
      await account!.close();
      final timeline = await open();
      expect(timeline.state.unreadOf, {null: 1});
      await counts(1);
      server.isOnline = true;
      await eventually(() => told().length == 2);
      await pause();
      // What was read further since took the place of the first one.
      expect(told(), [
        (idOf('m3'), 'main', private),
        (idOf('t3'), root, private),
      ]);
    });

    test('names no message that is only here', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      server.goOffline();
      await timeline.send('own');
      final own = await timeline.message('own', Delivery.sending);
      expect(own.id, isNot(startsWith(r'$')));
      // Nor is a thread told that begins with it.
      await account!.markRead(
        roomId,
        lanes: {null: own.id, own.id: own.id},
        tellOthers: false,
      );
      expect(timeline.state.unreadOf, {root: 3});
      server.isOnline = true;
      await eventually(() => told().isNotEmpty);
      await timeline.message('own', Delivery.sent);
      await pause();
      expect(told(), [(idOf('m4'), 'main', private)]);
    });

    test('ends the mark for an unread chat', () async {
      await chat([for (final name in talk) say(name)]);
      Iterable<Object?> marked() => server.calls
          .where((c) => c.path.endsWith('/m.marked_unread'))
          .map((c) => c.body['unread']);
      await account!.markUnread(roomId);
      await eventually(() => marked().length == 1);
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/receipt/'] = (
        _,
      ) => (400, {'errcode': 'M_INVALID_PARAM'});
      // Even if the server refuses the receipt.
      await read({root: 't1'});
      await eventually(() => marked().length == 2);
      expect(marked(), [true, false]);
      expect(account!.chats.single.isMarkedUnread, isFalse);
      // With nothing new to read only the mark goes. Another device can still
      // set it, although the refused receipt is kept here.
      server.pushAccountData('m.marked_unread', {'unread': true});
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.single.isMarkedUnread,
      );
      final before = told().length;
      await read({root: 't1'});
      await eventually(() => marked().length == 3);
      expect(told(), hasLength(before));
    });
  });

  group('a receipt that the server refuses', () {
    test('is never sent without its thread, and stays here', () async {
      var timeline = await chat([for (final name in talk) say(name)]);
      final path = '/rooms/${Uri.encodeComponent(roomId)}/receipt/';
      server.overrides[path] = (_) => (400, {'errcode': 'M_INVALID_PARAM'});
      await read({root: 't2', null: 'm1'});
      await eventually(() => told().length == 2);
      expect(timeline.state.unreadOf, {null: 3, root: 1});
      await pause();
      // After a restart it is still read here, and still not told.
      for (var i = 0; i < 2; i++) {
        await account!.close();
        timeline = await open();
        await account!.reaches(AccountState.online);
        expect(timeline.state.unreadOf, {null: 3, root: 1});
        await counts(4);
        await pause();
      }
      expect(told(), [
        (idOf('t2'), root, private),
        (idOf('m1'), 'main', private),
      ]);
      // The next message of the lane is told with its thread again.
      server.overrides.remove(path);
      await read({root: 't3'});
      await eventually(() => told().length == 3);
      expect(told().last, (idOf('t3'), root, private));
      // And when everything is read, that is told as always.
      await readAll();
      await eventually(() => told().length == 5);
      expect(told().skip(3), [
        (idOf('m4'), null, 'm.fully_read'),
        (idOf('m4'), null, private),
      ]);
      await account!.close();
      account = null;
      expect(
        await storage.inspect('matrix_work', (db) => db.query('actions')),
        isEmpty,
      );
    });

    test('does not pile up, and holds nothing back', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      final path = '/rooms/${Uri.encodeComponent(roomId)}/receipt/';
      server.overrides[path] = (_) => (400, {'errcode': 'M_INVALID_PARAM'});
      for (final (name, tellOthers) in [
        ('t1', true),
        ('t2', false),
        ('t3', false),
      ]) {
        final before = told().length;
        await read({root: name}, tellOthers: tellOthers);
        await eventually(() => told().length > before);
      }
      // What else waits in this chat goes out.
      await timeline.pin(idOf('m1'));
      await eventually(
        () => server.calls.any(
          (c) => c.method == 'PUT' && c.path.contains('m.room.pinned_events'),
        ),
      );
      await readAll('m2');
      await eventually(() => told().any((t) => t.$3 == 'm.fully_read'));
      expect(timeline.state.unreadOf, {null: 2});
      await account!.close();
      account = null;
      final left = await storage.inspect(
        'matrix_work',
        (db) => db.query('actions'),
      );
      // Only what nobody else knows: the thread was read further than the rest.
      expect(left.map((row) => (row['target'], row['has_failed'])), [
        (idOf('t3'), 1),
      ]);
    });

    test('is sent again only if nobody answered', () async {
      await chat([for (final name in talk) say(name)]);
      var tries = 0;
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/receipt/'] = (_) {
        if (tries++ == 0) throw const SocketException('lost');
        return (200, <String, Object?>{});
      };
      await read({root: 't2'});
      await eventually(() {
        // The next try waits for a sync.
        if (tries < 2) server.push({});
        return tries > 1;
      });
      expect({...told()}, {(idOf('t2'), root, private)});
    });
  });

  for (final versions in [
    ['r0.6.1', 'v1.1', 'v1.2', 'v1.3'],
    <String>[],
    ['v0.9', 'odd', 'v1', 'v1.4x'],
  ]) {
    test('a server with $versions is told nothing until all is read', () async {
      server.overrides['/_matrix/client/versions'] = (_) =>
          (200, {'versions': versions});
      final timeline = await chat([for (final name in talk) say(name)]);
      await read({root: 't3', null: 'm4'});
      await timeline.shows((s) => s.unreadOf.isEmpty);
      await counts(0);
      await pause();
      expect(told(), isEmpty);
      // The control: all lanes are shown again.
      await readAll('m4');
      await eventually(() => told().isNotEmpty);
      expect(told(), [
        (idOf('m4'), null, 'm.fully_read'),
        (idOf('m4'), null, private),
      ]);
    });
  }

  group('reading everything', () {
    test('replaces what single lanes were to tell, up to there', () async {
      await chat([for (final name in talk) say(name)]);
      server.goOffline();
      await read({root: 't1', null: 'm4'});
      await readAll('m2');
      server.isOnline = true;
      await eventually(() => told().length >= 3);
      await pause();
      expect(told(), [
        // Further than what all lanes were read to, so it is not lost.
        (idOf('m4'), 'main', private),
        (idOf('m2'), null, 'm.fully_read'),
        (idOf('m2'), null, private),
      ]);
      await counts(2);
    });

    test('never moves the mark of another app back', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      server.pushAccountData('m.fully_read', {'event_id': idOf('m4')});
      await timeline.shows((s) => s.unreadOf[null] == null);
      await readAll('t2');
      await eventually(() => told().isNotEmpty);
      await pause();
      expect(told(), [(idOf('t2'), null, private)]);
      await counts(1);
    });

    test('also reads threads after the main lane was read elsewhere', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      server.pushEphemeral('m.receipt', receipt('m4', thread: 'main'));
      await counts(3);
      await readAll();
      await timeline.shows((s) => s.unreadOf.isEmpty);
      await eventually(() => told().isNotEmpty);
      expect(told(), [
        (idOf('m4'), null, 'm.fully_read'),
        (idOf('m4'), null, private),
      ]);
    });
  });

  group('an own message', () {
    for (final isFromHere in [true, false]) {
      test('from ${isFromHere ? 'here' : 'another device'} '
          '${isFromHere ? 'tells' : 'leaves it to that one to tell'} '
          'the server what was read', () async {
        final timeline = await chat([for (final name in talk) say(name)]);
        await counts(8);
        if (isFromHere) {
          await timeline.send(
            't-own',
            target: const SendTarget(threadId: root),
          );
          await timeline.message('t-own', Delivery.sent);
        } else {
          server.pushRoom(timeline: [say('t-own', sender: userId)], unread: 8);
        }
        await timeline.shows((s) => s.unreadOf[root] == null);
        expect(timeline.state.unreadOf, {null: 5});
        await counts(5);
        await pause();
        expect(told(), [if (isFromHere) (idOf('t3'), root, private)]);
      });
    }

    for (final (what, event) in [
      ('reaction', reaction(idOf('m1'), '👍')),
      ('change of an older message', edit(idOf('own'), 'better')),
      ('deletion', redaction(idOf('own'))),
      // Another device answered in the thread and deleted that. Nobody can
      // tell any more in which lane it was.
      (
        'deleted message',
        {
          ...text(''),
          'content': <String, Object?>{},
          'unsigned': {
            'redacted_because': {
              'type': 'm.room.redaction',
              'sender': userId,
              'content': <String, Object?>{},
            },
          },
        },
      ),
      // The server sent it when its time came, whoever was there.
      (
        'scheduled message',
        {
          ...text('later'),
          'unsigned': {'org.matrix.msc4140.delay_id': 'delay'},
        },
      ),
    ]) {
      test('does not read what is above it by a $what', () async {
        final timeline = await chat([
          say('own', sender: userId),
          for (final name in talk) say(name),
        ], unread: 8);
        await counts(8);
        server
          ..pushRoom(timeline: [event], unread: 8)
          ..pushRoom(timeline: [say('last')], unread: 9);
        await timeline.shows((s) => s.messages.first.id == idOf('last'));
        expect(timeline.state.unreadOf, {null: 6, root: 3});
        await counts(9);
        await pause();
        expect(told(), isEmpty);
      });
    }

    test('leaves the mark for an unread chat to the user', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      await account!.markUnread(roomId);
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.single.isMarkedUnread,
      );
      server.pushRoom(
        timeline: [
          {
            ...say('own', sender: userId),
            'unsigned': {'transaction_id': 'sent from here'},
          },
        ],
        unread: 8,
      );
      await timeline.shows((s) => s.unreadOf[null] == null);
      await counts(3);
      await pause();
      expect(account!.chats.single.isMarkedUnread, isTrue);
      // It is told once the user has come back.
      await read({root: 't3'});
      await eventually(() => told().length == 2);
      await eventually(() => !account!.chats.single.isMarkedUnread);
    });

    test('that is only stored has read nothing yet', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      server.goOffline();
      await timeline.send('own');
      await timeline.message('own', Delivery.sending);
      expect(timeline.state.unreadOf, {null: 5, root: 3});
    });
  });

  test('reading up to somebody who is ignored now still counts', () async {
    const all = ['m1', 't1', 'm2', 't2', 'm3', 't3', 'm4'];
    final timeline = await chat([
      say('root'),
      for (final name in all)
        say(name, sender: name == 'm4' || name == 't2' ? carol : bob),
    ]);
    server.pushEphemeral('m.receipt', receipt('t2', thread: root));
    await timeline.shows((s) => s.unreadOf[root] == 1);
    Future<void> ignore(Set<String> people) async {
      server.pushAccountDataOfAll('m.ignored_user_list', {
        'ignored_users': {for (final id in people) id: <String, Object?>{}},
      });
      await until(
        account!.ignoredUpdates,
        () => account!.ignoredPeople,
        (now) => now.length == people.length,
      );
    }

    await ignore({carol});
    await timeline.shows((s) => s.messages.every((m) => m.senderId != carol));
    expect(timeline.state.unreadOf, {null: 4, root: 1});
    server
      ..pushEphemeral('m.receipt', receipt('m4', user: bob, type: 'm.read'))
      ..pushEphemeral('m.receipt', receipt('m4'));
    await timeline.shows((s) => s.unreadOf.isEmpty);
    expect(timeline.state.readUpTo, idOf('t3'));
    server.pushRoom(timeline: [say('own', sender: userId)]);
    await timeline.shows((s) => s.messages.first.id == idOf('own'));
    expect(marks(timeline.state), {
      't3': ['Bob'],
    });
  });

  group('unread messages further up', () {
    test('of a thread are found below what the main lane has read', () async {
      final first = await chat([
        say('root'),
        say('t1'),
        say('t2'),
        say('t3', sender: userId, thread: r'$root'),
        say('t4'),
        for (var i = 0; i < 250; i++) say('m$i'),
      ], unread: 255);
      await first.close();
      server
        ..pushEphemeral('m.receipt', receipt('m249', thread: 'main'))
        ..pushRoom(timeline: [say('last')], unread: 5);
      final timeline = await account!.openTimeline(roomId);
      expect(timeline.state.messages.length, lessThan(200));
      await timeline.shows(
        (s) => s.unreadOf[root] == 1 && s.unreadOf[null] == 1,
      );
      expect(timeline.state.unreadOf, {root: 1, null: 1});
      await counts(2);
      // The same once they are loaded.
      while (timeline.state.messages.every((m) => m.id != root)) {
        await timeline.loadOlder();
        expect(timeline.state.unreadOf, {root: 1, null: 1});
      }
      // Below the main lane the thread is read on its own.
      await read({root: 't4'});
      await timeline.shows((s) => s.unreadOf[root] == null);
      await eventually(() => told().isNotEmpty);
      expect(told(), [(idOf('t4'), root, private)]);
    });

    test('are the server\'s to tell where the history has a gap', () async {
      account = await storage.openAccount(httpClient: server);
      await account!.signInTo(server);
      await account!.receiveChat(server, const []);
      // What else is unread is before the gap.
      server
        ..pushRoom(
          timeline: [say('m1'), say('m2')],
          unread: 4,
          gapFrom: 'before',
        )
        ..pushEphemeral('m.receipt', receipt('m1', thread: 'main'));
      await counts(4);
      // Nothing is guessed about the lanes.
      final timeline = await account!.openTimeline(roomId);
      await timeline.shows((s) => s.unreadOf[null] == 1);
      expect(timeline.state.unreadOf, {null: 1});
      await pause();
      await counts(4);
    });

    test('of a thread end where that was read, also by a reaction', () async {
      final first = await chat([
        say('root'),
        say('t1'),
        {...reaction(idOf('t1'), '👍', sender: bob), 'event_id': idOf('like')},
        say('t2'),
        say('t3'),
        for (var i = 0; i < 150; i++) say('m$i'),
      ], unread: 154);
      await first.close();
      server
        ..pushEphemeral('m.receipt', receipt('like', thread: root))
        ..pushEphemeral('m.receipt', receipt('m149', thread: 'main'))
        ..pushRoom(unread: 2);
      await counts(2);
      final timeline = await account!.openTimeline(roomId);
      await timeline.shows((s) => s.unreadOf[root] == 2);
      expect(timeline.state.unreadOf, {root: 2});
    });

    // Not all are looked at, wherever the end of the main lane comes from.
    for (final isTold in [true, false]) {
      test('are counted by the server if there are very many, '
          '${isTold ? 'after a receipt' : 'after an answer'}', () async {
        final first = await chat([
          say('root'),
          for (var i = 0; i < 130; i++) say('t$i'),
          for (var i = 0; i < 110; i++) say('m$i'),
          if (!isTold) say('mine', sender: userId),
        ], unread: 241);
        await first.close();
        if (isTold) {
          server.pushEphemeral('m.receipt', receipt('m109', thread: 'main'));
        }
        server.pushRoom(unread: 130);
        await counts(130);
        await pause();
        await counts(130);
      });
    }

    test('from before a gap are not taken for another lane', () async {
      final timeline = await chat([for (final name in talk) say(name)]);
      server
        ..pushRoom(timeline: [redaction(idOf('m3'), sender: bob)])
        ..pushRoom(timeline: [say('late')], gapFrom: 'gap');
      await timeline.shows((s) => s.messages.length == 1);
      await expectLater(read({null: 't1'}), failsWith(AccountFailure.refused));
      await expectLater(read({root: 'm1'}), failsWith(AccountFailure.refused));
      // The server refuses a deleted one.
      await read({null: 'm3'});
      await pause();
      expect(told(), isEmpty);
      await read({root: 't2'});
      await eventually(() => told().isNotEmpty);
      expect(told(), [(idOf('t2'), root, private)]);
    });
  });

  test('one notice for a message in a thread, until that is read', () async {
    final timeline = await chat([say('root')]);
    await timeline.close();
    // Before anybody listens.
    await counts(1);
    final said = <String>[];
    final keeper = NoticeKeeper(
      show: (notice, _) => said.add('${(notice as ChatNotice).count}'),
      withdraw: (_) => said.add('gone'),
    )..level = NoticeLevel.full;
    final listening = account!.news.listen(keeper.take);
    addTearDown(() async {
      keeper.close();
      await listening.cancel();
    });
    server.pushRoom(timeline: [say('t1')], unread: 2);
    await eventually(() => said.isNotEmpty);
    // The main lane is read elsewhere, which says nothing about the thread.
    server
      ..pushEphemeral('m.receipt', receipt('root', thread: 'main'))
      ..pushRoom(unread: 1);
    await counts(1);
    await Future<void>.delayed(NoticeKeeper.pause);
    expect(said, ['1']);
    server.pushEphemeral('m.receipt', receipt('t1', thread: root));
    await eventually(() => said.length > 1);
    expect(said, ['1', 'gone']);
    await counts(0);
  });

  test('the mark for everything read says nothing to the server', () async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(server, const []);
    // Another app has read the thread and moved the mark to the same event.
    // The main lane is read up to there, but the server still counts it.
    server
      ..pushRoom(
        timeline: [for (final name in talk) say(name)],
        unread: 5,
        gapFrom: 'before',
      )
      ..pushEphemeral('m.receipt', receipt('t3', thread: root))
      ..pushAccountData('m.fully_read', {'event_id': idOf('t3')});
    final timeline = await account!.openTimeline(roomId);
    await timeline.shows((s) => s.unreadOf[null] == 1);
    expect(timeline.state.unreadOf, {null: 1});
    await counts(1);
  });

  test('a workplace device tells only of chats chosen there', () async {
    const other = '!other:example.test';
    account = await storage.openAccount(
      httpClient: server,
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {roomId},
    );
    await account!.signInTo(server);
    Map<String, Object?> chatWith(String id) => {
      'unread_notifications': {'notification_count': 2},
      'state': {
        'events': [event('m.room.create', {}, stateKey: ''), member(userId)],
      },
      'timeline': {
        'events': [
          for (final (name, sender) in [
            ('root', bob),
            ('t1', bob),
            ('t-own', userId),
          ])
            {
              ...say(
                '$name/$id',
                sender: sender,
                thread: name == 'root' ? null : idOf('root/$id'),
              ),
              if (sender == userId)
                'unsigned': {'transaction_id': 'sent from here $id'},
            },
        ],
      },
    };
    server.push({
      'rooms': {
        'join': {roomId: chatWith(roomId), other: chatWith(other)},
      },
    });
    await eventually(() => told().isNotEmpty);
    await expectLater(
      account!.markRead(
        other,
        lanes: {null: idOf('root/$other')},
        tellOthers: false,
      ),
      failsWith(AccountFailure.refused),
    );
    await pause();
    // The control: the same in the chosen one.
    expect(told(), [(idOf('t1/$roomId'), idOf('root/$roomId'), private)]);
    expect(
      server.calls.where(
        (c) => '${c.url}${c.body}'.contains(RegExp('other(:|%3A)example')),
      ),
      isEmpty,
    );
  });

  test('the end of a poll stands in the lane of the poll', () async {
    final poll = {
      ...event('m.poll.start', {
        'm.text': [
          {'body': 'Lunch?'},
        ],
        'm.poll': {
          'question': {
            'm.text': [
              {'body': 'Lunch?'},
            ],
          },
          'answers': [
            for (final answer in ['yes', 'no'])
              {
                'm.id': answer,
                'm.text': [
                  {'body': answer},
                ],
              },
          ],
        },
        'm.relates_to': {'rel_type': 'm.thread', 'event_id': root},
      }, sender: bob),
      'event_id': r'$poll',
    };
    final end = {
      ...event('m.poll.end', {
        'm.text': [
          {'body': 'over'},
        ],
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': r'$poll'},
      }, sender: bob),
      'event_id': r'$end',
    };
    final timeline = await chat([say('root'), poll, say('m1'), end]);
    final shown = timeline.state.messages.firstWhere((m) => m.id == r'$end');
    expect(shown.content, isA<PollEndedContent>());
    expect(shown.threadId, root);
    // The server would refuse it for the main lane.
    await read({null: 'm1'});
    await eventually(() => told().isNotEmpty);
    await account!.markRead(roomId, lanes: {root: r'$end'}, tellOthers: false);
    await eventually(() => told().length == 2);
    expect(told(), [(idOf('m1'), 'main', private), (r'$end', root, private)]);
    await timeline.send(
      'answer',
      target: const SendTarget(replyTo: r'$end', threadId: root),
    );
    final answer = await timeline.message('answer', Delivery.sent);
    expect(answer.threadId, root);
    await expectLater(
      timeline.send('x', target: const SendTarget(threadId: r'$end')),
      failsWith(AccountFailure.refused),
    );
  });

  test('odd receipts and relations change nothing', () async {
    final timeline = await chat([
      for (final name in talk) say(name),
      {...reaction(r'$circle-b', '👍', sender: bob), 'event_id': r'$circle-a'},
      {...reaction(r'$circle-a', '👍', sender: bob), 'event_id': r'$circle-b'},
      {...reaction(r'$itself', '👍', sender: bob), 'event_id': r'$itself'},
    ], unread: 8);
    server.pushEphemeral('m.receipt', {
      idOf('m4'): {
        'm.read.private': {
          userId: {'ts': 1, 'thread_id': 'no thread'},
        },
        'm.read': {
          carol: {'ts': 1, 'thread_id': ''},
        },
      },
      idOf('m3'): {
        'm.read': {
          carol: {'ts': 1, 'thread_id': r'$circle-a'},
          // A message of the main lane, named for the thread.
          userId: {'ts': 1, 'thread_id': root},
        },
      },
    });
    await timeline.shows((s) => s.unreadOf[root] == 1);
    expect(timeline.state.unreadOf, {null: 5, root: 1});
    expect(marks(timeline.state), isEmpty);
    await counts(6);
  });
}
