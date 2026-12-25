// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show MatrixException;

import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const mallory = '@mallory:example.test';

/// Others in the chat, or the server, send relations that do not fit.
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

  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    List<Map<String, Object?>> state = const [],
  }) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(server, timeline, state: state);
    return account!.openTimeline(roomId);
  }

  Message find(ChatTimeline timeline, Object? id) =>
      timeline.state.messages.firstWhere((m) => m.id == id);

  test('nobody changes the message of somebody else', () async {
    final own = text('mine');
    final id = own['event_id'];
    final timeline = await chat([
      own,
      edit(id, 'forged', sender: mallory),
      redaction(r'$unknown', sender: mallory),
    ]);
    final message = find(timeline, id);
    expect(message.content, const TextContent('mine'));
    expect(message.edit, isNull);
    expect(timeline.versionsOf(message.id), hasLength(1));
    // Nor in the chat list, where the SDK shows it.
    final chats = await until(
      account!.chatUpdates,
      () => account!.chats,
      (chats) => chats.single.lastMessage != null,
    );
    expect(chats.single.lastMessage!.content, const TextContent('mine'));
  });

  test('odd edits change nothing', () async {
    final first = text('first', sender: bob);
    final id = first['event_id'];
    final other = text('other', sender: bob);
    final change = edit(id, 'changed', sender: bob);
    Map<String, Object?> odd(Object? content) => event('m.room.message', {
      'msgtype': 'm.text',
      'body': 'odd',
      'm.new_content': ?content,
      'm.relates_to': {'rel_type': 'm.replace', 'event_id': id},
    }, sender: bob);
    final timeline = await chat([
      first,
      other,
      change,
      // Of an edit, of nothing, of itself, and without a new text.
      edit(change['event_id'], 'edited edit', sender: bob),
      edit(5, 'x', sender: bob),
      edit(r'$unknown', 'x', sender: bob),
      odd(null),
      odd('text'),
    ]);
    expect(find(timeline, id).content, const TextContent('changed'));
    // Those that are no edits are messages: nothing gets lost.
    expect(
      timeline.state.messages.where(
        (m) => m.content == const TextContent('odd'),
      ),
      hasLength(2),
    );
  });

  test('messages that answer each other in a circle end', () async {
    final a = text('a', sender: bob);
    final b = reply(a['event_id'], 'b', sender: bob);
    a['content'] = reply(b['event_id'], 'a')['content'];
    final self = text('self', sender: bob);
    self['content'] = reply(self['event_id'], 'self')['content'];
    final timeline = await chat([a, b, self]);
    final first = find(timeline, a['event_id']);
    expect(first.replyTo!.message!.id, b['event_id']);
    expect(first.replyTo!.message!.replyTo, isNull);
    expect(find(timeline, self['event_id']).replyTo, isNull);
    // Edited all the same, both take it over.
    server.pushRoom(timeline: [edit(a['event_id'], 'A', sender: bob)]);
    await timeline.shows(
      (s) => s.messages.any(
        (m) => m.replyTo?.message?.content == const TextContent('A'),
      ),
    );
  });

  test('ends of polls that name each other in a circle end', () async {
    const type = 'org.matrix.msc3381.poll.end';

    /// So many ends, each about the next one, the last about the first.
    List<Map<String, Object?>> circle(int count) {
      final ends = [
        for (var i = 0; i < count; i++) event(type, const {}, sender: bob),
      ];
      for (final (i, end) in ends.indexed) {
        end['content'] = {
          type: const <String, Object?>{},
          'm.relates_to': {
            'rel_type': 'm.reference',
            'event_id': ends[(i + 1) % count]['event_id'],
          },
        };
      }
      return ends;
    }

    final (early, late) = (circle(2), circle(3));
    var timeline = await chat([text('begin', sender: bob), ...early]);
    server.pushRoom(
      timeline: [
        ...late,
        text('after', sender: bob),
      ],
      unread: 1,
    );
    await timeline.message('after');
    Future<void> check() async {
      for (final ends in [early, late]) {
        for (final (i, end) in ends.indexed) {
          expect(
            find(timeline, end['event_id']).content,
            PollEndedContent(
              pollId: '${ends[(i + 1) % ends.length]['event_id']}',
            ),
          );
        }
      }
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) =>
            chats.isNotEmpty &&
            chats.single.lastMessage?.content == const TextContent('after') &&
            chats.single.unread == 1,
      );
    }

    await check();
    await account!.close();
    account = await storage.openAccount(httpClient: server);
    timeline = await account!.openTimeline(roomId);
    await check();
  });

  test('thousands of reactions are counted, few symbols shown', () async {
    final own = text('mine');
    final id = own['event_id'];
    final timeline = await chat([own]);
    server.pushRoom(
      timeline: [
        for (var i = 0; i < 3000; i++)
          reaction(id, '👍', sender: '@bot$i:example.test'),
        for (var i = 0; i < 500; i++)
          reaction(id, String.fromCharCode(0x4E00 + i), sender: bob),
      ],
    );
    final state = await timeline.shows(
      (s) => s.messages.single.reactions.length == 50,
    );
    final reactions = state.messages.single.reactions;
    expect(reactions.first.count, 3000);
    // Some more, of which none is shown.
    server.pushRoom(
      timeline: [
        for (var i = 0; i < 100; i++)
          reaction(id, String.fromCharCode(0x5E00 + i), sender: bob),
        text('later', sender: bob),
      ],
    );
    await timeline.message('later');
    expect(timeline.state.messages.last.reactions, hasLength(50));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('odd reactions are left out', () async {
    final own = text('mine');
    final id = own['event_id'];
    final timeline = await chat([
      own,
      for (final symbol in [
        5,
        null,
        '',
        '  ',
        'x' * 65,
        'a\nb',
        '\u202Eevil',
        '\u200B',
      ])
        reaction(id, symbol, sender: bob),
      reaction(r'$unknown', '👍', sender: bob),
      reaction(id, 'yes', sender: bob),
    ]);
    expect(timeline.state.messages.single.reactions.map((r) => r.symbol), [
      'yes',
    ]);
  });

  test('odd receipts, pins and marks do not stop the chat', () async {
    final own = text('mine');
    final timeline = await chat([own]);
    server
      ..pushEphemeral('m.receipt', {
        own['event_id']! as String: {
          'm.read': {
            bob: {'ts': 1000},
          },
        },
        r'$unknown': {
          'm.read': {
            mallory: {'ts': 9000},
          },
        },
      })
      ..pushRoom(
        state: [
          event('m.room.pinned_events', {
            'pinned': [
              5,
              'no event',
              own['event_id'],
              own['event_id'],
              r'$' + 'x' * 300,
              for (var i = 0; i < 1000; i++) '\$pin$i',
            ],
          }, stateKey: ''),
        ],
        timeline: [text('later', sender: bob)],
      );
    await timeline.message('later');
    final state = await timeline.shows(
      (s) => s.pins.lastOrNull?.message.state == ReferenceState.missing,
    );
    expect(state.pins, hasLength(100));
    expect(server.calls.where((c) => c.path.contains('/event/')), hasLength(1));
    expect(state.messages.first.readBy.single.person.id, bob);
    server.pushRoom(
      state: [
        event('m.room.pinned_events', {'pinned': 'odd'}, stateKey: ''),
      ],
    );
    await timeline.shows((s) => s.pins.isEmpty);
  });

  test('names and reasons cannot turn or fill the line', () async {
    final evil = member(
      mallory,
      name: '\u202EBob\u202C\u200B\n\n(admin)\u0000 ${'x' * 5000}',
    );
    final only = member(bob, name: '\u200B\u202E ');
    final message = text('hello', sender: mallory);
    final deleted = text('gone', sender: mallory);
    final other = text('from Bob', sender: bob);
    final turned = text('gone too', sender: mallory);
    final timeline = await chat(
      [
        message,
        other,
        deleted,
        redaction(deleted['event_id'], sender: mallory, reason: 'r' * 5000),
        turned,
        redaction(
          turned['event_id'],
          sender: mallory,
          reason: 'by\u202E you\u2066\nand\r\nmore\u0000',
        ),
      ],
      state: [
        evil,
        only,
        event('m.room.name', {'name': '\u202Eevil\nname'}, stateKey: ''),
      ],
    );
    final name = find(timeline, message['event_id']).senderName;
    expect(name, startsWith('Bob (admin) xxx'));
    expect(name.length, 101); // and three dots
    expect(find(timeline, other['event_id']).senderName, 'bob');
    final content =
        find(timeline, deleted['event_id']).content as RedactedContent;
    expect(content.reason, hasLength(500));
    expect(
      (find(timeline, turned['event_id']).content as RedactedContent).reason,
      'by you and more',
    );
    expect(account!.chats.single.name, 'evil name');
  });

  test('a huge or oddly quoted text does not hold up the chat', () async {
    final watch = Stopwatch()..start();
    final timeline = await chat([
      text('x' * 200000, sender: bob),
      reply(r'$a', '> <$bob> ${'\r\n> ' * 20000}x', sender: bob),
      reply(r'$a', '> <$bob> ${'> ' * 30000}', sender: bob),
      event('m.room.message', {'msgtype': 5, 'body': 5}, sender: bob),
      event('m.room.message', {
        'msgtype': 'm.text',
        'body': 'odd',
        'm.relates_to': 'odd',
        'm.mentions': {'user_ids': 5},
      }, sender: bob),
    ]);
    expect(timeline.state.messages, hasLength(5));
    expect(
      (timeline.state.messages.last.content as TextContent).text.length,
      65536,
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
  });

  test('the server cannot replace a message by a transaction', () async {
    final own = text('mine');
    final timeline = await chat([own]);
    server.pushRoom(
      timeline: [
        event(
          'm.room.message',
          {'msgtype': 'm.text', 'body': 'forged'},
          unsigned: {'transaction_id': own['event_id']},
          sender: bob,
        ),
      ],
    );
    await timeline.message('forged');
    expect(timeline.state.messages, hasLength(2));
    await timeline.message('mine', Delivery.sent);
  });

  test('two messages never share a row', () async {
    Map<String, Object?> own(String body) => event(
      'm.room.message',
      {'msgtype': 'm.text', 'body': body},
      unsigned: {'transaction_id': 'same'},
    );
    final timeline = await chat([own('a'), own('b')]);
    void check(int count) {
      final keys = timeline.state.messages.map((m) => m.key).toSet();
      expect(keys, hasLength(count));
      expect(keys, contains('same'));
    }

    check(2);
    String holder() =>
        timeline.state.messages.firstWhere((m) => m.key == 'same').id;
    final first = holder();
    // Looked at again, it stays with the same one.
    for (final message in [...timeline.state.messages]) {
      server.pushRoom(timeline: [redaction(message.id)]);
      await timeline.shows(
        (s) => s.messages.any(
          (m) => m.id == message.id && m.content is RedactedContent,
        ),
      );
      expect(holder(), first);
    }
    server.pushRoom(timeline: [text('later', sender: bob)]);
    await timeline.message('later');
    check(3);
  });

  test('an edit is of the same kind as the message', () async {
    final first = text('first', sender: bob);
    final poll = event('m.poll.start', {'body': 'poll'}, sender: bob);
    final timeline = await chat([
      first,
      poll,
      {...edit(first['event_id'], 'x', sender: bob), 'type': 'm.poll.start'},
      edit(poll['event_id'], 'a text', sender: bob),
    ]);
    expect(find(timeline, first['event_id']).content, first.text);
    expect(find(timeline, poll['event_id']).content, isA<UnsupportedContent>());
  });

  test('the edits of one chat are found through the index', () async {
    await chat([text('mine')]);
    await account!.close();
    account = null;
    await storage.inspect('matrix', (db) async {
      final plan = await db.rawQuery(
        'EXPLAIN QUERY PLAN SELECT v FROM box_events '
        'WHERE ${MatrixStore.inChat}',
        ['a', 'b'],
      );
      expect('$plan', contains('SEARCH box_events USING'));
    });
  });

  test('nothing but a bare reaction leaves in plain text', () async {
    final own = text('first', sender: bob);
    final id = own['event_id']! as String;
    final timeline = await chat([own], state: [encryption()]);
    final room = account!.sdkClient!.rooms.single;
    Future<Object?> send(Map<String, Object?> content) =>
        room.client.sendMessage(room.id, 'm.reaction', 'x', content);
    const relation = {'rel_type': 'm.annotation', 'event_id': r'$x'};
    for (final content in <Map<String, Object?>>[
      {'body': 'hidden'},
      {
        'm.relates_to': {...relation, 'key': 'hidden'},
      },
      {
        'm.relates_to': {...relation, 'key': '👍', 'more': 'hidden'},
      },
      {
        'm.relates_to': {...relation, 'key': '👍'},
        'body': 'hidden',
      },
    ]) {
      await expectLater(send(content), throwsA(isA<MatrixException>()));
    }
    await timeline.react(id, '👍');
    await timeline.shows(
      (s) =>
          s.messages.single.reactions.isNotEmpty &&
          s.messages.single.pending.isEmpty,
    );
    final sent = server.calls.where((c) => c.path.contains('/send/'));
    expect(sent.single.body, {
      'm.relates_to': {'rel_type': 'm.annotation', 'event_id': id, 'key': '👍'},
    });
    // An edit and an answer are encrypted except for what they belong to.
    await timeline.send('hidden answer', target: SendTarget(replyTo: id));
    final answer = await timeline.message('hidden answer', Delivery.sent);
    await timeline.edit(answer.id, 'hidden change');
    await timeline.shows(
      (s) => s.messages.first.edit != null && s.messages.first.pending.isEmpty,
    );
    expect('${server.calls}', isNot(contains('hidden')));
  });

  test('a change in a long chat touches one message', () async {
    const count = 5000;
    final timeline = await chat([
      for (var i = 0; i < count; i++) text('$i', sender: bob),
    ]);
    while (timeline.state.messages.length < count) {
      await timeline.loadOlder();
    }
    final before = timeline.state;
    final target = before.messages[2500];
    final states = <TimelineState>[];
    final watching = timeline.states.listen(states.add);
    final watch = Stopwatch()..start();
    server.pushRoom(timeline: [reaction(target.id, '👍', sender: bob)]);
    final after = await timeline.shows(
      (s) => s.messages[2500].reactions.isNotEmpty,
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(after.changes, const [MessageUpdated(2500)]);
    var untouched = 0;
    for (var i = 0; i < count; i++) {
      if (identical(before.messages[i], after.messages[i])) untouched++;
    }
    expect(untouched, count - 1);

    // Looked at again, but nothing has come of it.
    server.pushRoom(timeline: [edit(target.id, 'forged', sender: mallory)]);
    server.pushRoom(timeline: [text('later', sender: bob)]);
    final later = await timeline.shows((s) => s.messages.length > count);
    expect(later.changes, const [MessagesInserted(0, 1)]);
    expect(later.messages[2501], same(after.messages[2500]));

    // Who writes is not a change of the list.
    server.pushEphemeral('m.typing', {
      'user_ids': [bob],
    });
    final typing = await timeline.shows((s) => s.typing.isNotEmpty);
    expect(typing.messages, same(later.messages));
    expect(states.where((s) => s.changes.isNotEmpty), hasLength(2));
    await watching.cancel();
  }, timeout: const Timeout(Duration(minutes: 2)));
}

extension on Map<String, Object?> {
  TextContent get text =>
      TextContent((this['content']! as Map)['body']! as String);
}
