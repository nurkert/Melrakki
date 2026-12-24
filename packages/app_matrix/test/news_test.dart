// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

/// What the account tells about messages as they come, for notices.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;
  final heard = <AccountNews>[];
  // Cancelled when the account closes.
  // ignore: cancel_subscriptions
  StreamSubscription<void>? listening;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    heard.clear();
  });
  tearDown(() async {
    await listening?.cancel();
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open() async {
    final opened = account = await storage.openAccount(httpClient: server);
    await listening?.cancel();
    listening = opened.news.listen(heard.add);
    return opened;
  }

  /// The news about the chat with what [event] brought.
  Future<(Arrival, ChatNews)> newsOf(Map<String, Object?> event) async {
    final id = event['event_id'];
    (Arrival, ChatNews)? find() => [
      for (final news in heard)
        for (final chat in news.chats)
          if (chat.arrived.contains(id)) (news.arrival, chat),
    ].firstOrNull;
    return (await until<(Arrival, ChatNews)?>(
      Stream<void>.periodic(const Duration(milliseconds: 10))
          .map((_) => find()),
      find,
      (found) => found != null,
    ))!;
  }

  Future<MatrixAccount> signedIn() async {
    final account = await open();
    await account.signInTo(server);
    await account.receiveChat(
      server,
      [text('mine')],
      state: [
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
      ],
    );
    return account;
  }

  List<String> texts(ChatNews news) => [
    for (final message in news.unread)
      if (message.content case TextContent(:final text)) text,
  ];

  test('a message is news once the list shows it', () async {
    final account = await signedIn();
    final event = text('hello', sender: bob);
    server.pushRoom(timeline: [event], unread: 1);
    final (arrival, news) = await newsOf(event);
    expect(arrival, Arrival.live);
    expect(texts(news), ['hello']);
    expect(news.chat.unread, 1);
    expect(account.chats.single.unread, 1);
  });

  test('what waited on the server is told apart from what happens', () async {
    var account = await signedIn();
    await account.close();
    final missed = text('missed', sender: bob);
    server.pushRoom(timeline: [missed], unread: 1);
    account = await open();
    final (first, news) = await newsOf(missed);
    expect(first, Arrival.first);
    expect(texts(news), ['missed']);

    server.goOffline();
    await account.reaches(AccountState.offline);
    final during = text('during', sender: bob);
    server
      ..pushRoom(timeline: [during], unread: 2)
      ..isOnline = true;
    expect((await newsOf(during)).$1, Arrival.late);

    final after = text('after', sender: bob);
    server.pushRoom(timeline: [after], unread: 3);
    final (live, all) = await newsOf(after);
    expect(live, Arrival.live);
    expect(texts(all), ['after', 'during', 'missed']);
  });

  test('reactions, edits and own messages are no unread messages', () async {
    await signedIn();
    final first = text('first', sender: bob);
    final change = edit(first['event_id'], 'changed', sender: bob);
    final heart = reaction(first['event_id'], '👍', sender: carol);
    server.pushRoom(timeline: [first, change, heart], unread: 2);
    expect(texts((await newsOf(heart)).$2), ['changed']);

    final own = text('from another device');
    server.pushRoom(timeline: [own], unread: 0);
    expect((await newsOf(own)).$2.unread, isEmpty);
  });

  test('deleted, read and ignored messages are gone', () async {
    final account = await signedIn();
    final one = text('one', sender: bob);
    final two = text('two', sender: carol);
    final three = text('three', sender: bob);
    server.pushRoom(timeline: [one, two, three], unread: 3);
    expect(texts((await newsOf(three)).$2), ['three', 'two', 'one']);

    final deletion = redaction(three['event_id'], sender: bob);
    server.pushRoom(timeline: [deletion], unread: 3);
    expect(texts((await newsOf(deletion)).$2), ['two', 'one']);

    heard.clear();
    server.push({
      'account_data': {
        'events': [
          {
            'type': 'm.ignored_user_list',
            'content': {
              'ignored_users': {carol: <String, Object?>{}},
            },
          },
        ],
      },
    });
    Future<void> left(List<String> expected) => until(
      Stream<void>.periodic(const Duration(milliseconds: 10)),
      () {},
      (_) =>
          heard.expand((n) => n.chats).any((c) => '${texts(c)}' == '$expected'),
    );
    await left(['one']);

    heard.clear();
    // On another device of the user.
    server.pushEphemeral('m.receipt', {
      three['event_id']! as String: {
        'm.read': {
          userId: {'ts': 1},
        },
      },
    });
    await left([]);
    expect(account.ignoredPeople, {carol});
  });

  test('what was written before the user came in is not new', () async {
    final account = await open();
    await account.signInTo(server);
    final before = text('long ago', sender: bob);
    final entry = member(userId, name: 'Alice');
    final after = text('welcome', sender: bob);
    server.pushRoom(
      state: [
        event('m.room.create', {}, stateKey: ''),
        member(bob),
      ],
      timeline: [before, entry, after],
      unread: 2,
    );
    final (_, news) = await newsOf(after);
    expect(news.arrived, {after['event_id']});

    // Another name is no entry.
    final last = text('one more', sender: bob);
    final renamed = {
      ...member(userId, name: 'Ally'),
      'unsigned': {
        'prev_content': {'membership': 'join'},
      },
    };
    server.pushRoom(timeline: [last, renamed], unread: 3);
    expect((await newsOf(last)).$2.arrived, hasLength(2));
  });

  test('an invitation is news once', () async {
    final account = await signedIn();
    server.pushInvite();
    await until(
      Stream<void>.periodic(const Duration(milliseconds: 10)),
      () {},
      (_) => heard.any((n) => n.invitations.isNotEmpty),
    );
    expect(heard.expand((n) => n.invitations), ['!invited:example.test']);
    expect(account.directory.entries.invitations, hasLength(1));
  });
}
