// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const questionId = r'$question';

/// The start of a JPEG, and then anything.
final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 4, 5, 6, 7, 8, 9]);

/// What the version before `SendTarget` stored for an answer that was not sent
/// yet, and for two pictures that answer. Written down from its database.
/// Never changed: whoever wrote something before an update still sends it.
Map<String, Object?> _answer(String id) => {
  'msgtype': 'm.text',
  'body': 'answer',
  'm.mentions': {
    'user_ids': [bob],
  },
  'm.relates_to': {
    'm.in_reply_to': {'event_id': questionId},
  },
};

Map<String, Object?> _picture(String id, String name) => {
  'msgtype': 'm.image',
  'filename': name,
  'body': name,
  'info': {'mimetype': 'image/jpeg', 'size': 10},
  'waiting_files': id,
};

Map<String, Object?> _first(String id) => {
  ..._picture(id, '1.jpg'),
  'm.mentions': {
    'user_ids': [bob],
  },
  'm.relates_to': {
    'm.in_reply_to': {'event_id': questionId},
  },
};

Map<String, Object?> _second(String id) => {
  ..._picture(id, '2.jpg'),
  'm.mentions': <String, Object?>{},
};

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

  Future<void> close() async {
    await account!.close();
    account = null;
  }

  Future<ChatTimeline> chat([
    List<Map<String, Object?>> state = const [],
  ]) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(
      server,
      [
        {...text('question', sender: bob), 'event_id': questionId},
      ],
      state: [
        member(bob, name: 'Bob'),
        ...state,
      ],
    );
    return account!.openTimeline(roomId);
  }

  Iterable<Call> sent() => server.calls.where((c) => c.path.contains('/send/'));

  NewAttachment picture(String name) => NewAttachment(
    kind: AttachmentKind.picture,
    name: name,
    bytes: Stream.value(jpeg),
  );

  /// The messages that wait, oldest first, as they are stored.
  Future<List<Map<String, Object?>>> waiting(Database db) async {
    final list = await db.query(
      'box_timeline_fragments',
      where: 'k = ?',
      whereArgs: ['$roomId|SENDING'],
    );
    if (list.isEmpty) return [];
    return [
      for (final id
          in (jsonDecode(list.single['v']! as String) as List).reversed)
        jsonDecode(
          (await db.query(
                'box_events',
                where: 'k = ?',
                whereArgs: ['$roomId|$id'],
              )).single['v']!
              as String,
        ) as Map<String, Object?>,
    ];
  }

  test('an unsent answer is stored as it always was', () async {
    final timeline = await chat();
    server.goOffline();
    const target = SendTarget(replyTo: questionId);
    await timeline.send('answer', target: target);
    await timeline.attachments.send([
      picture('1.jpg'),
      picture('2.jpg'),
    ], target: target);
    await close();
    final events = await storage.inspect('matrix', waiting);
    expect(events, hasLength(3));
    String id(int i) => events[i]['event_id']! as String;
    expect(
      [for (final e in events) e['content']],
      [_answer(id(0)), _first(id(1)), _second(id(2))],
    );
  });

  test(
    'what an earlier version left unsent goes out with its answer',
    () async {
      await chat();
      await close();
      const ids = ['account-1-1000', 'account-2-1001', 'account-3-1002'];
      final contents = [_answer(ids[0]), _first(ids[1]), _second(ids[2])];
      await storage.inspect('matrix', (db) async {
        expect(await waiting(db), isEmpty);
        await db.insert('box_timeline_fragments', {
          'k': '$roomId|SENDING',
          'v': jsonEncode([...ids.reversed]),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        for (final (i, id) in ids.indexed) {
          await db.insert('box_events', {
            'k': '$roomId|$id',
            'v': jsonEncode({
              'content': contents[i],
              'type': 'm.room.message',
              'event_id': id,
              'room_id': roomId,
              'sender': userId,
              'origin_server_ts': 1798168995879 + i,
              'unsigned': {
                'com.famedly.famedlysdk.message_sending_status': -1,
                'transaction_id': id,
              },
              'status': -1,
            }),
          });
        }
      });
      await storage.inspect('matrix_files', (db) async {
        for (final id in ids.skip(1)) {
          final file = await db.insert('files', {
            'account_id': userId,
            'chat_id': roomId,
            'message_id': id,
            'part': 'full',
            'size': jpeg.length,
            'used_at': 1000,
            'is_unsent': 1,
          });
          await db.insert('pieces', {
            'file_id': file,
            'position': 0,
            'data': jpeg,
          });
        }
      });

      server.goOffline();
      final timeline = await open();
      final before = timeline.state.messages.reversed.skip(1).toList();
      expect([for (final m in before) m.id], ids);
      expect(
        [for (final m in before) m.replyTo?.id],
        [questionId, questionId, null],
      );
      expect(
        before.first.replyTo!.message!.content,
        const TextContent('question'),
      );

      server.isOnline = true;
      await timeline.shows(
        (s) =>
            s.messages.length == 4 &&
            s.messages.take(3).every((m) => m.delivery == Delivery.sent),
      );
      // The same IDs, so the server can drop what it already has.
      expect([for (final c in sent()) c.path.split('/').last], ids);
      final bodies = [for (final c in sent()) c.body];
      expect(bodies.first, contents.first);
      expect(
        [for (final b in bodies) b['m.relates_to']],
        [for (final c in contents) c['m.relates_to']],
      );
      expect(
        [for (final b in bodies) b['m.mentions']],
        [for (final c in contents) c['m.mentions']],
      );
      expect([
        for (final b in bodies.skip(1)) b['url'],
      ], everyElement(isNotNull));
      expect(server.files.values, everyElement(jpeg));
    },
  );

  test('nothing for a thread goes to the main lane instead', () async {
    // A bridge that says nothing about threads.
    final timeline = await chat([
      event('m.bridge', {'protocol': <String, Object?>{}}, stateKey: 'x'),
    ]);
    expect(timeline.state.rights.canSend, isTrue);
    expect(timeline.state.rights.canStartThread, isFalse);
    expect(timeline.state.rights.sendsThreads, isFalse);
    for (final target in const [
      SendTarget(threadId: questionId),
      SendTarget(replyTo: questionId, threadId: questionId),
    ]) {
      await expectLater(
        timeline.send('x', target: target),
        failsWith(AccountFailure.refused),
      );
      await expectLater(
        timeline.attachments.send([picture('1.jpg')], target: target),
        failsWith(AccountFailure.refused),
      );
    }
    expect(timeline.state.messages, hasLength(1));
    await close();
    expect(await storage.inspect('matrix', waiting), isEmpty);
    expect(
      await storage.inspect('matrix_files', (db) => db.query('files')),
      isEmpty,
    );
    expect(sent(), isEmpty);
  });

  test('reading single lanes reads nothing yet, instead of all', () async {
    final timeline = await chat();
    server.calls.clear();
    await expectLater(
      account!.markRead(roomId, lanes: {null: questionId}, tellOthers: false),
      failsWith(AccountFailure.refused),
    );
    expect(timeline.state.readUpTo, isNull);
    expect(
      server.calls.where(
        (c) => c.path.contains('receipt') || c.path.contains('read_markers'),
      ),
      isEmpty,
    );
    // The control: all of it can be read.
    await account!.markRead(roomId, tellOthers: false);
    await timeline.shows((s) => s.readUpTo == questionId);
  });
}
