// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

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

  /// A chat in which [timeline] is new and the server counts [unread].
  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    int? unread,
    List<Map<String, Object?>> state = const [],
  }) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(
      server,
      const [],
      state: [
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        ...state,
      ],
    );
    server.pushRoom(timeline: timeline, unread: unread ?? timeline.length);
    final opened = await account!.openTimeline(roomId);
    await opened.shows((s) => s.messages.length == timeline.length);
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
  });
}
