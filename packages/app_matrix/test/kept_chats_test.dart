// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/chat_names.dart';
import 'package:app_matrix/src/file_store.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Visibility;

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/kept_vault.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

/// The chat that is added and taken out. In everything of it stands [mark].
const mark = 'marmot';
const added = '!$mark:example.test';

/// Is only there with it.
const dan = '@dan-$mark:example.test';

/// Everything a server says of a chat to somebody who is in it.
Map<String, Object?> chatOf({
  String? name,
  String? type,
  List<String> people = const [bob],
  List<Map<String, Object?>> timeline = const [],
}) => {
  'state': {
    'events': [
      event('m.room.create', {'type': ?type}, stateKey: ''),
      member(userId, name: 'Alice'),
      for (final id in people) member(id, name: id.split(':').first),
      if (name != null) event('m.room.name', {'name': name}, stateKey: ''),
    ],
  },
  'timeline': {'events': timeline, 'limited': true, 'prev_batch': 'before'},
};

void main() {
  late FakeServer server;
  late Storage storage;
  late List<String> asked;
  MatrixAccount? account;

  /// What the server has of each chat, for a request that starts anew.
  late Map<String, Map<String, Object?>> chats;
  late Map<String, Object?> direct;

  /// Such a request has its filter in the address. That of the session has a
  /// name there.
  Map<String, Object?>? filterOf(Call call) =>
      switch (call.url.queryParameters['filter']) {
        final String filter when filter.startsWith('{') =>
          jsonDecode(filter) as Map<String, Object?>,
        _ => null,
      };

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    asked = [];
    direct = {
      bob: [roomId],
      dan: [added],
    };
    chats = {
      roomId: chatOf(name: 'Stays', timeline: [text('badger one')]),
      added: chatOf(
        name: 'The $mark',
        people: [bob, dan],
        timeline: [
          text('$mark one', sender: dan),
          text('$mark two'),
        ],
      ),
    };
    server.overrides['/sync'] = (call) {
      final filter = filterOf(call);
      asked.add(filter == null ? 'news' : 'aside');
      if (filter == null) return null;
      final rooms = (filter['room']! as Map)['rooms'] as List?;
      return (
        200,
        {
          'next_batch': 'aside',
          'rooms': {
            'join': {
              for (final MapEntry(:key, :value) in chats.entries)
                if (rooms?.contains(key) ?? true) key: value,
            },
          },
          if (rooms == null)
            'account_data': {
              'events': [
                {'type': 'm.direct', 'content': direct},
              ],
            },
        },
      );
    };
    server.overrides['/user/${Uri.encodeComponent(userId)}/filter'] = (call) {
      final rooms = (call.body['room']! as Map)['rooms']! as List;
      asked.add('filter ${rooms.join(' ')}');
      return null;
    };
    server.overrides['/user/${Uri.encodeComponent(userId)}/account_data/'] =
        (call) => switch (call.path.split('/').last) {
          'm.direct' => (200, direct),
          'm.push_rules' => (
            200,
            {
              'global': {
                'room': [
                  for (final id in chats.keys)
                    {
                      'rule_id': id,
                      'default': false,
                      'enabled': true,
                      'actions': <Object?>[],
                    },
                ],
              },
            },
          ),
          _ => null,
        };
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open({Set<String>? chosen}) async =>
      account = await storage.openAccount(
        profile: const WorkplaceProfile(KeptDays.seven),
        chosenChats: chosen,
        httpClient: server,
      );

  Future<void> close() async {
    await account?.close();
    account = null;
  }

  MatrixClient client() => account!.sdkClient! as MatrixClient;
  KeptChats kept() => account!.keptChats!;
  List<String> shown() => [for (final chat in account!.chats) chat.id]..sort();

  Future<void> settled() => settle(server, client());

  Future<void> signIn() async {
    await open();
    await account!.signInTo(server);
  }

  test('a personal device has nothing to choose', () async {
    account = await storage.openAccount(httpClient: server);
    expect(account!.keptChats, isNull);
  });

  test('begins without a chat and says which there are', () async {
    chats['!space:example.test'] = chatOf(name: 'A space', type: 'm.space');
    chats['!nameless:example.test'] = chatOf(people: [bob, carol]);
    direct[carol] = ['!direct:example.test'];
    chats['!direct:example.test'] = chatOf(people: [carol]);
    await signIn();
    await settled();
    expect(kept().chosen, isEmpty);
    expect(kept().days, KeptDays.seven);
    expect(account!.chats, isEmpty);

    final names = {for (final chat in await kept().available()) chat.id: chat};
    expect(names.keys, {
      roomId,
      added,
      '!nameless:example.test',
      '!direct:example.test',
    });
    expect(names[added]!.name, 'The $mark');
    expect(names['!nameless:example.test']!.name, isNull);
    expect(names['!nameless:example.test']!.people, ['@bob', '@carol']);
    expect(names['!nameless:example.test']!.isDirect, isFalse);
    expect(names['!direct:example.test']!.isDirect, isTrue);
    expect(names['!direct:example.test']!.people, ['@carol']);

    // It asks for no messages, and nothing of the answer stays.
    final filter = filterOf(server.called('/sync').last)!;
    expect(filter['room'], containsPair('timeline', {'limit': 0}));
    expect(filter['account_data'], {
      'types': ['m.direct'],
    });
    expect(account!.chats, isEmpty);
    expect(client().rooms, isEmpty);
    expect(await storage.traces(mark), isEmpty);
    expect(await storage.traces('Stays'), isEmpty);
  });

  test('odd names in the answer harm nobody', () async {
    final names = await readChatNames(
      utf8.encode(
        jsonEncode({
          'account_data': {
            'events': [
              7,
              {
                'type': 'm.direct',
                'content': {'odd': 1, bob: 'odd'},
              },
            ],
          },
          'rooms': {
            'join': {
              'odd': <String, Object?>{},
              roomId: {
                'state': {
                  'events': [
                    null,
                    event('m.room.name', {'name': 7}, stateKey: ''),
                    event('m.room.member', {
                      'membership': 'join',
                      'displayname': ['odd'],
                    }, stateKey: bob),
                  ],
                },
              },
              added: {'state': 'odd', 'timeline': <Object?>[]},
            },
          },
        }),
      ),
      userId,
    );
    expect(names.map((c) => c.id), [roomId, added]);
    expect(names.first.name, isNull);
    expect(names.first.people, hasLength(1));
  });

  test('an added chat comes with what the server has of it', () async {
    await signIn();
    await settled();
    final changes = <Set<String>>[];
    final listening = kept().changes.listen(changes.add);
    addTearDown(listening.cancel);
    asked.clear();
    await kept().add(roomId);
    await kept().add(added);
    expect(shown(), [added, roomId]..sort());
    expect(kept().chosen, {roomId, added});
    expect(changes, [
      {roomId},
      {roomId, added},
    ]);
    // First the new filter and an answer under it, so that nothing between is
    // missed.
    final order = asked.where((a) => a != 'news').toList();
    expect(order, [
      'filter $roomId',
      'aside',
      'filter $roomId $added',
      'aside',
    ]);
    expect(
      asked.sublist(0, asked.indexOf('aside')),
      ['filter $roomId', 'news', 'news'].take(asked.indexOf('aside')),
    );

    final timeline = await account!.openTimeline(added);
    expect(
      timeline.state.messages.map((m) => (m.content as TextContent).text),
      ['$mark two', '$mark one'],
    );
    expect(client().accountData['m.direct']!.content, direct);
    expect('${client().accountData['m.push_rules']!.content}', contains(added));
    // What the other answer was about does not count for the session.
    expect(client().prevBatch, isNot('aside'));
    await close();

    server.calls.clear();
    await open();
    expect(shown(), [added, roomId]..sort());
    await account!.reaches(AccountState.online);
    await settled();
    expect(server.called('/sync').map(filterOf).nonNulls, isEmpty);
  });

  test('news that come while a chat is fetched are not lost', () async {
    await signIn();
    await settled();
    final usual = server.overrides['/sync']!;
    var isFirst = true;
    server.overrides['/sync'] = (call) async {
      if (filterOf(call) != null && isFirst) {
        isFirst = false;
        final answer = await usual(call);
        // Written after the server made its answer, and delivered before.
        final late = text('badger late', sender: bob);
        chats[roomId] = chatOf(
          name: 'Stays',
          timeline: [text('badger one'), late],
        );
        server.pushRoom(timeline: [late]);
        await until(
          account!.chatUpdates,
          () => account!.chats,
          (chats) => chats.isNotEmpty,
        );
        return answer;
      }
      return usual(call);
    };
    await kept().add(roomId);
    final timeline = await account!.openTimeline(roomId);
    expect(
      timeline.state.messages.map((m) => (m.content as TextContent).text),
      ['badger late', 'badger one'],
    );
  });

  test('a chat that the user is not in cannot be chosen', () async {
    await signIn();
    for (final id in [
      '!strange:example.test',
      '!a|b:example.test',
      'an odd ID',
    ]) {
      await expectLater(
        kept().add(id),
        throwsA(isA<AccountException>()),
        reason: id,
      );
      expect(kept().chosen, isEmpty);
      expect(await storage.traces(id), isEmpty);
    }
  });

  test('without a connection a chat is not chosen', () async {
    await signIn();
    server.goOffline();
    await account!.reaches(AccountState.offline);
    await expectLater(kept().add(added), failsWith(AccountFailure.unreachable));
    expect(kept().chosen, isEmpty);
    expect(await storage.traces(added), isEmpty);
    await expectLater(
      kept().available(),
      failsWith(AccountFailure.unreachable),
    );
  });

  test('a chat that was chosen before the end is fetched later', () async {
    await signIn();
    await close();
    await storage.inspect(
      'matrix_trust',
      (db) async =>
          (await TrustStore.open(db)).keepChat(added, isFetched: false),
    );
    await open();
    await until(account!.chatUpdates, shown, (shown) => shown.isNotEmpty);
    expect(kept().chosen, {added});
    // It is shown before it is written.
    while ((await storage.traces('$mark one')).isEmpty) {
      await settled();
    }
  });

  test('a chat that is created there is chosen and fetched', () async {
    await signIn();
    server.overrides['/createRoom'] = (_) => (200, {'room_id': added});
    chats[added] = {
      ...chatOf(name: 'The $mark', timeline: [text('$mark one')]),
    };
    ((chats[added]!['state']! as Map)['events']! as List).add(encryption());
    final id = await account!.createChat([bob], name: 'The $mark');
    expect(id, added);
    expect(kept().chosen, {added});
    await until(account!.chatUpdates, shown, (shown) => shown.isNotEmpty);
  });

  /// Both chats, with everything that can hang on one.
  Future<void> fill() async {
    await signIn();
    await kept().add(roomId);
    await kept().add(added);
    FakeDevice(dan, 'MARMOT').shareSession(server, chat: added);
    FakeDevice(bob, 'PHONE').shareSession(server);
    server
      ..pushOther('join', added, {
        'account_data': {
          'events': [
            {
              'type': 'm.tag',
              'content': {
                'tags': {'u.$mark': <String, Object?>{}},
              },
            },
          ],
        },
        'ephemeral': {
          'events': [
            {
              'type': 'm.receipt',
              'content': {
                r'$receipt': {
                  'm.read': {
                    dan: {'ts': 1},
                  },
                },
              },
            },
          ],
        },
      })
      ..push({
        'device_lists': {
          'changed': [dan, bob],
        },
      });
    await settled();
    await account!.saveDraft(added, const Draft('$mark draft'));
    await account!.saveDraft(roomId, const Draft('badger draft'));
    final files = await FileStore.open(
      await storage.open('matrix_files'),
      budget: FileStore.smallBudget,
    );
    files.accountOf = () => userId;
    for (final id in [added, roomId]) {
      await files.add((
        chatId: id,
        // One that is stored, or it would go with the next start.
        messageId:
            '${(((chats[id]!['timeline']! as Map)['events']! as List).first as Map)['event_id']}',
        part: AttachmentPart.full,
      ), Stream.value(utf8.encode('picture of $id')));
    }
    await files.close();
    await storage.isIndexed(account!);
  }

  const places = {
    'box_events',
    'box_rooms',
    'box_timeline_fragments',
    'box_room_members',
    'box_preload_room_states',
    'box_room_account_data',
    'box_inbound_group_session',
    'box_account_data',
    'box_read_receipts',
    'kept_chats',
    'kept_keys',
    'shared',
    'files',
    'pieces',
    'places',
    'texts_content',
  };

  test('a chat that is taken out is nowhere any more', () async {
    await fill();
    final traces = await storage.traces(mark);
    expect(traces.keys, containsAll(places));
    final timeline = await account!.openTimeline(added);
    final isClosed = timeline.states.drain<void>();
    final settings = await account!.openSettings(added);
    final before = await storage.traces('badger');
    final asked = server.calls.length;

    expect((await kept().unsentIn(added)).hasDraft, isTrue);
    await expectLater(
      kept().remove(added),
      failsWith(AccountFailure.unsentMessages),
    );
    expect(await storage.traces('$mark one'), isNotEmpty);
    await kept().remove(added, loseUnsent: true);

    // At once, not only after the next start.
    expect(await storage.traces(mark), isEmpty);
    expect(shown(), [roomId]);
    expect(kept().chosen, {roomId});
    await isClosed;
    await expectLater(settings.setName('x'), throwsA(anything));
    expect((await account!.search.find(SearchQuery(mark))).hits, isEmpty);
    // The other chat is as it was.
    expect(await storage.traces('badger'), before);
    expect(account!.draftOf(roomId)!.text, 'badger draft');
    expect(client().accountData['m.direct']!.content, {
      bob: [roomId],
    });
    // Nobody is told: the user stays in it.
    expect(
      server.calls
          .skip(asked)
          .where((c) => c.path.contains(Uri.encodeComponent(added))),
      isEmpty,
    );

    // Also what a server says of it all the same.
    FakeDevice(dan, 'OTHER').shareSession(server, chat: added);
    server.pushOther('join', added, chats[added]!);
    server.push({
      'account_data': {
        'events': [
          {'type': 'm.direct', 'content': direct},
        ],
      },
    });
    await settled();
    // A key that the SDK had in its memory comes with none of its rows.
    expect(await storage.traces(mark), isEmpty);
    await close();
    expect(await storage.traces(mark), isEmpty);
    await open();
    expect(shown(), [roomId]);
  });

  test('a chat can come back and has only what is fetched', () async {
    await fill();
    await kept().remove(added, loseUnsent: true);
    chats[added] = chatOf(
      name: 'The $mark',
      people: [dan],
      timeline: [text('$mark three', sender: dan)],
    );
    await kept().add(added);
    final timeline = await account!.openTimeline(added);
    expect(
      timeline.state.messages.map((m) => (m.content as TextContent).text),
      ['$mark three'],
    );
    expect(await storage.traces('$mark one'), isEmpty);
    expect(account!.draftOf(added), isNull);
  });

  test('what was cut off in between is finished by the next start', () async {
    await fill();
    await close();
    final filled = storage;
    for (final (name, table, event) in [
      ('matrix', 'box_events', 'DELETE'),
      ('matrix', 'box_inbound_group_session', 'DELETE'),
      ('matrix', 'box_account_data', 'INSERT'),
      ('matrix_trust', 'kept_keys', 'DELETE'),
      ('matrix_work', 'shared', 'DELETE'),
      ('matrix_files', 'files', 'DELETE'),
    ]) {
      storage = filled.snapshot();
      final free = await storage.jam(name, table, event: event);
      await open();
      await account!.reaches(AccountState.online);
      await expectLater(
        kept().remove(added, loseUnsent: true),
        throwsA(isA<AccountException>()),
        reason: table,
      );
      await close();
      expect(await storage.traces(mark), isNotEmpty, reason: table);
      await free();
      await open();
      expect(await storage.traces(mark), isEmpty, reason: table);
      expect(await storage.traces('badger one'), isNotEmpty);
      await close();
      storage.delete();
    }
    storage = filled;
  });

  test('a chat that ends is not chosen any more', () async {
    await fill();
    await account!.leave(added);
    expect(kept().chosen, {roomId});
    expect(await storage.traces(added), isEmpty);
    expect(
      server.calls.where(
        (c) => c.path == '/rooms/${Uri.encodeComponent(added)}/leave',
      ),
      hasLength(1),
    );
    // On another device.
    server.pushLeave();
    await until(kept().changes, () => kept().chosen, (c) => c.isEmpty);
    // Nobody waits for this one, so it goes a moment later.
    while ((await storage.traces('badger')).isNotEmpty) {
      await settled();
    }
  });

  /// Taken out, and nothing of it is anywhere, now and after a restart.
  Future<void> expectGone() async {
    expect(kept().chosen, isNot(contains(added)));
    expect(shown(), isNot(contains(added)));
    expect(await storage.traces(mark), isEmpty);
    await settled();
    expect(shown(), isNot(contains(added)));
    expect(client().getRoomById(const RoomId(added)), isNull);
    expect(await storage.traces(mark), isEmpty);
  }

  test('a removal that failed is not called done the next time', () async {
    await fill();
    await close();
    final filled = storage;
    for (final (name, table) in [
      ('matrix', 'box_events'),
      ('matrix', 'box_inbound_group_session'),
      ('matrix_trust', 'kept_keys'),
      ('matrix_work', 'shared'),
      ('matrix_files', 'files'),
    ]) {
      storage = filled.snapshot();
      final free = await storage.jam(name, table);
      await open();
      await account!.reaches(AccountState.online);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          kept().remove(added, loseUnsent: true),
          throwsA(isA<AccountException>()),
          reason: '$table, try $i',
        );
      }
      expect(await storage.traces(mark), isNotEmpty, reason: table);
      await free();
      await kept().remove(added, loseUnsent: true);
      expect(await storage.traces(mark), isEmpty, reason: table);
      expect(shown(), [roomId]);
      await close();
      storage.delete();
    }
    storage = filled;
  });

  test('a removal that failed goes on with the next answer', () async {
    await fill();
    await close();
    final free = await storage.jam('matrix_files', 'files');
    await open();
    await account!.reaches(AccountState.online);
    await expectLater(
      kept().remove(added, loseUnsent: true),
      throwsA(isA<AccountException>()),
    );
    expect(await storage.traces(mark), isNotEmpty);
    // It is decided all the same, and the chat does not come back.
    expect(kept().chosen, {roomId});
    expect(shown(), [roomId]);
    await free();
    server.pushOther('join', roomId, {
      'timeline': {
        'events': [text('badger next', sender: bob)],
        'limited': false,
      },
    });
    for (var i = 0; (await storage.traces(mark)).isNotEmpty; i++) {
      expect(i, lessThan(100), reason: 'nothing tries it again');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(kept().chosen, {roomId});
  });

  test('news on their way do not bring a chat back', () async {
    await fill();
    // Everything that writes waits for this.
    final hold = Completer<void>();
    final held = client().store.transaction(() => hold.future);
    final removing = kept().remove(added, loseUnsent: true);
    final arrived = client().onSyncStatus.stream.firstWhere(
      (s) => s.status == SyncStatus.processing,
    );
    server.pushOther('join', added, {
      'timeline': {
        'events': [text('$mark late', sender: dan)],
        'limited': false,
      },
    });
    await arrived;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    hold.complete();
    await held;
    await removing;
    await expectGone();
  });

  test('added and taken out in every order', () async {
    await signIn();
    await kept().add(roomId);
    Future<Object?> outcome(Future<void> work) => work
        .then<Object?>((_) => null, onError: (Object e) => e)
        .timeout(const Duration(seconds: 20));

    // Taken out while it is fetched: nobody is left waiting.
    final usual = server.overrides['/sync']!;
    final asks = Completer<void>();
    final answers = Completer<void>();
    server.overrides['/sync'] = (call) async {
      if (filterOf(call) != null && !asks.isCompleted) {
        asks.complete();
        await answers.future;
      }
      return usual(call);
    };
    final adding = outcome(kept().add(added));
    await asks.future;
    await kept().remove(added, loseUnsent: true);
    expect(await adding, isA<AccountException>());
    answers.complete();
    await expectGone();

    // Chosen again before the removal is over.
    await kept().add(added);
    final removing = kept().remove(added, loseUnsent: true);
    final again = outcome(kept().add(added));
    await removing;
    expect(await again, isNull);
    expect(kept().chosen, {roomId, added});
    expect(shown(), contains(added));
    expect(await storage.traces('$mark one'), isNotEmpty);

    // And all of it at once, ending with a removal.
    final all = [
      for (var i = 0; i < 5; i++) ...[
        outcome(kept().remove(added, loseUnsent: true)),
        outcome(kept().add(added)),
      ],
      outcome(kept().remove(added, loseUnsent: true)),
    ];
    await Future.wait(all);
    await expectGone();
    expect(shown(), [roomId]);
  });

  /// Messages of the user that do not get out.
  Future<ChatTimeline> holdBack() async {
    server.overrides['/rooms/${Uri.encodeComponent(added)}/send/'] = (_) =>
        throw const SocketException('invented');
    final timeline = await account!.openTimeline(added);
    await timeline.send('$mark unsent');
    await timeline.message('$mark unsent', Delivery.sending);
    return timeline;
  }

  test('what waits in a chat never goes out once it is taken out', () async {
    await fill();
    final timeline = await holdBack();
    await timeline.attachments.send([
      NewAttachment(
        kind: AttachmentKind.file,
        name: '$mark.txt',
        bytes: Stream.value(utf8.encode('$mark in the file')),
      ),
    ]);
    expect((await kept().unsentIn(added)).messages, 2);
    await kept().remove(added, loseUnsent: true);
    await expectGone();
    server.overrides.remove('/rooms/${Uri.encodeComponent(added)}/send/');
    server.calls.clear();
    // Nor when the chat comes back.
    await kept().add(added);
    expect((await kept().unsentIn(added)).isEmpty, isTrue);
    await Future<void>.delayed(const Duration(seconds: 3));
    await close();
    await open();
    await account!.reaches(AccountState.online);
    await settled();
    expect((await kept().unsentIn(added)).isEmpty, isTrue);
    expect(server.calls.where((c) => c.path.contains('/send/m.room')), isEmpty);
    expect(await storage.traces('$mark unsent'), isEmpty);
    expect(await storage.traces('$mark in the file'), isEmpty);
    // A new one is counted alone.
    server.goOffline();
    final next = await account!.openTimeline(added);
    await next.send('$mark new');
    expect((await kept().unsentIn(added)).messages, 1);
  });

  test('taken out while a file is on its way', () async {
    await fill();
    server.readsUploads = false;
    final timeline = await account!.openTimeline(added);
    await timeline.attachments.send([
      NewAttachment(
        kind: AttachmentKind.file,
        name: '$mark.txt',
        bytes: Stream.value(utf8.encode('$mark in the file' * 1000)),
      ),
    ]);
    // Another file is still being read.
    final slow = StreamController<List<int>>();
    addTearDown(slow.close);
    slow.add(utf8.encode('$mark slow' * 1000));
    final reading = timeline.attachments
        .send([
          NewAttachment(
            kind: AttachmentKind.file,
            name: '$mark slow.txt',
            bytes: slow.stream,
          ),
        ])
        .then((_) {}, onError: (_) {});
    await kept().remove(added, loseUnsent: true);
    slow.add(utf8.encode('$mark slower' * 100000));
    unawaited(slow.close());
    await reading.timeout(const Duration(seconds: 20));
    await expectGone();
    expect(server.calls.where((c) => c.path.contains('/send/')), isEmpty);
  });

  test('taken out while the search, an edit and older pages run', () async {
    await fill();
    final timeline = await account!.openTimeline(added);
    final late = Completer<void>();
    server.overrides['/rooms/${Uri.encodeComponent(added)}/messages'] =
        (_) async {
          await late.future;
          return (
            200,
            {
              'start': 'before',
              'end': 'further',
              'chunk': [text('$mark older', sender: dan)],
            },
          );
        };
    final older = timeline.loadOlder().then((_) {}, onError: (_) {});
    final search = account!.search
        .find(SearchQuery(mark))
        .then((_) {}, onError: (_) {});
    final removing = kept().remove(added, loseUnsent: true);
    late.complete();
    await Future.wait([older, search, removing]);
    await expectGone();
    expect((await account!.search.find(SearchQuery(mark))).hits, isEmpty);
  });

  test('locked at any moment of a removal', () async {
    await fill();
    await close();
    final filled = storage;
    final before = await storage.traces('badger');
    var gone = 0;
    for (final wait in [0, 1, 2, 4, 8, 12, 16, 24, 32, 64]) {
      storage = filled.snapshot();
      server.isOnline = true;
      await open();
      await account!.reaches(AccountState.online);
      unawaited(
        kept().remove(added, loseUnsent: true).then((_) {}, onError: (_) {}),
      );
      await Future<void>.delayed(Duration(milliseconds: wait));
      await close();
      server.isOnline = false;
      await open();
      if (kept().chosen.contains(added)) {
        expect(shown(), contains(added), reason: '$wait ms');
      } else {
        gone++;
        expect(await storage.traces(mark), isEmpty, reason: '$wait ms');
      }
      // The other one is as it was, also what is known of its people.
      expect(shown(), contains(roomId), reason: '$wait ms');
      expect(await storage.traces('badger'), before, reason: '$wait ms');
      await close();
      storage.delete();
    }
    expect(gone, greaterThan(0));
    storage = filled;
  });

  test('a lock waits for the removal that has begun', () async {
    await fill();
    final before = await storage.traces('badger');
    final chats = kept();
    // The removal gets stuck at the files. The lock has nothing to do there.
    final release = Completer<void>();
    final watch = chats.changes.listen((_) {
      unawaited(
        storage.opened['matrix_files']!.transaction((_) => release.future),
      );
    });
    var isDone = false;
    final removal =
        chats.remove(added, loseUnsent: true).whenComplete(() => isDone = true)
          ..ignore();
    await chats.changes.first;
    await watch.cancel();
    final closing = close();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final (wasDone, chosen) = (isDone, chats.chosen);
    release.complete();
    await closing;
    expect(wasDone, isFalse);
    expect(chosen, {roomId}, reason: 'still needed by the removal');
    // Not cut off in the middle.
    await removal;
    server.isOnline = false;
    await open();
    expect(kept().chosen, {roomId});
    expect(await storage.traces(mark), isEmpty);
    // Once the choice is out of the memory, everything would seem not chosen.
    expect(await storage.traces('badger'), before);
  });

  test('locked or signed out while a chat is added or taken out', () async {
    await fill();
    unawaited(
      kept().remove(added, loseUnsent: true).then((_) {}, onError: (_) {}),
    );
    await close();
    await open();
    await account!.reaches(AccountState.online);
    await settled();
    if (kept().chosen.contains(added)) {
      await kept().remove(added, loseUnsent: true);
    }
    await expectGone();
    // The other one is as it was.
    expect(shown(), [roomId]);
    expect(await storage.traces('badger one'), isNotEmpty);
    expect(account!.draftOf(roomId)!.text, 'badger draft');
    unawaited(kept().add(added).then((_) {}, onError: (_) {}));
    await account!.signOut(loseKeys: true);
    expect(account!.state, AccountState.signedOut);
    for (final word in [mark, 'badger', roomId]) {
      expect(await storage.traces(word), isEmpty, reason: word);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(kept().chosen, isEmpty);
    expect(await storage.traces(mark), isEmpty);
  });

  test('put out of a chat by others', () async {
    await fill();
    server.pushOther('leave', added, {
      'timeline': {
        'events': [
          event(
            'm.room.member',
            {'membership': 'leave', 'reason': 'invented'},
            sender: dan,
            stateKey: userId,
          ),
        ],
      },
    });
    await until(kept().changes, () => kept().chosen, (c) => c.length == 1);
    await settled();
    expect(shown(), [roomId]);
    // That and the draft is told once, as on every device, and goes when it is
    // dismissed.
    final ending = account!.directory.entries.endings.single;
    expect(ending.chatId, added);
    await account!.directory.dismissEnding(added);
    await account!.saveDraft(added, null);
    await close();
    await open();
    expect(await storage.traces(mark), isEmpty);
  });

  test(
    'what others have ended goes with the days or when it is dismissed',
    () async {
      await fill();
      var day = DateTime.now();
      Future<void> reopen() async {
        await close();
        account = await storage.openAccount(
          profile: const WorkplaceProfile(KeptDays.seven),
          httpClient: server,
          now: () => day,
        );
        await account!.reaches(AccountState.online);
        await settled();
      }

      Future<void> putOut() async {
        server.pushOther('leave', added, {
          'timeline': {
            'events': [
              event(
                  'm.room.member',
                  {'membership': 'leave', 'reason': 'invented $mark'},
                  sender: dan,
                  stateKey: userId,
                )
                // Anybody who runs a server can say so.
                ..['origin_server_ts'] = day
                    .add(const Duration(days: 4000))
                    .millisecondsSinceEpoch,
            ],
          },
        });
        await until(kept().changes, () => kept().chosen, (c) => c.length == 1);
        await settled();
      }

      await account!.saveDraft(added, const Draft('a $mark draft'));
      await putOut();
      expect(account!.directory.entries.endings, hasLength(1));
      // Typed too late, and it does not stay either.
      await expectLater(
        account!.saveDraft(added, const Draft('late')),
        throwsA(isA<AccountException>()),
      );
      day = day.add(const Duration(days: 8));
      await reopen();
      expect(account!.directory.entries.endings, isEmpty);
      expect(await storage.traces(mark), isEmpty);
    },
  );

  test(
    'the draft of a chat that others have ended goes with the note',
    () async {
      await fill();
      await account!.saveDraft(added, const Draft('a $mark draft'));
      server.pushOther('leave', added, {
        'timeline': {
          'events': [
            event(
              'm.room.member',
              {'membership': 'leave'},
              sender: dan,
              stateKey: userId,
            ),
          ],
        },
      });
      await until(kept().changes, () => kept().chosen, (c) => c.length == 1);
      await settled();
      expect(account!.draftOf(added)?.text, 'a $mark draft');
      await account!.directory.dismissEnding(added);
      expect(account!.draftOf(added), isNull);
      // Waits for its turn, and so until the rest of the chat is deleted.
      await kept().remove(added);
      expect(await storage.traces(mark), isEmpty);
    },
  );

  test('a file that comes after its chat is gone is not stored', () async {
    await fill();
    final store = client().files.store;
    FileKey key(String chat) =>
        (chatId: chat, messageId: '\$late', part: AttachmentPart.full);
    await kept().remove(added, loseUnsent: true);
    await expectLater(
      store.add(key(added), Stream.value(utf8.encode('$mark late'))),
      throwsA(isA<AccountException>()),
    );
    await store.addWrittenChat(added);
    await store.cleaned;
    expect(await storage.traces(mark), isEmpty);
    await store.add(key(roomId), Stream.value(utf8.encode('badger late')));
    expect(await store.find(key(roomId)), isNotNull);
  });

  test('a clock that was ahead keeps no draft longer', () async {
    var day = DateTime.now().add(const Duration(days: 90));
    Future<void> reopen() async {
      await close();
      account = await storage.openAccount(
        profile: const WorkplaceProfile(KeptDays.seven),
        httpClient: server,
        now: () => day,
      );
      await account!.reaches(AccountState.online);
      await settled();
    }

    account = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {added},
      httpClient: server,
      now: () => day,
    );
    await account!.signInTo(server);
    await settled();
    await account!.saveDraft(added, const Draft('typed ahead'));
    // A server that is right, which counts from the next opening on.
    server.date = day = DateTime.now();
    await reopen();
    await reopen();
    expect(account!.draftOf(added)?.text, 'typed ahead');
    server.date = day = day.add(const Duration(days: 8));
    await reopen();
    expect(account!.draftOf(added), isNull);
  });

  test('a session that the server ends leaves nothing', () async {
    await fill();
    server.endSession(soft: false);
    await account!.reaches(AccountState.ended);
    expect(account!.identity?.userId, userId);
    for (final word in [mark, 'badger', roomId, userId]) {
      expect(await storage.traces(word), isEmpty, reason: word);
    }
    await close();
    await open();
    expect(account!.state, AccountState.signedOut);
    expect(kept().chosen, isEmpty);
  });
}
