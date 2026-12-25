// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 8))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/search_notes.dart';
import 'package:app_matrix/src/thread_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/storage.dart';

/// Whether the thread of a message is still known after it was deleted:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  late Storage storage;
  late List<Storage> storages;
  late MatrixAccount alice;

  setUp(() async {
    storage = await Storage.temporary();
    storages = [storage];
    alice = await storage.openAccount();
    addTearDown(() async {
      await alice.close();
      for (final storage in storages) {
        storage.delete();
      }
    });
    await alice.signInAs(await register('alice'));
    await alice.createIdentity();
  });

  MatrixClient client() => alice.sdkClient! as MatrixClient;

  Map<String, Object?> relation(String root) => {
    'rel_type': RelationshipTypes.thread,
    'event_id': root,
    'is_falling_back': true,
    'm.in_reply_to': {'event_id': root},
  };

  Future<Map<String, String>> notes(Storage storage) => storage.inspect(
    'matrix',
    (db) async => {
      for (final row in await db.query('thread_events'))
        partsOfKey(row['k']! as String)!.eventId: row['root']! as String,
    },
  );

  /// Forgets them and makes them again from the rows, as for a database that is
  /// older than the notes.
  Future<void> noteAgain(Storage storage) =>
      storage.inspect('matrix', (db) async {
        await ThreadNotes.remove(db);
        final again = ThreadNotes(() => db);
        await again.install();
        await again.noteAllOlder();
      });

  Future<Storage> killed() async {
    final copy = storage.snapshot();
    storages.add(copy);
    return copy;
  }

  /// [killed] once the rows of [ids] are on the disk, with [type] if given. The
  /// SDK shows a message from its memory before the database has it.
  Future<Storage> killedWith(Iterable<String> ids, {String? type}) =>
      eventually('the rows', () async {
        final copy = await killed();
        final found = await copy.inspect(
          'matrix',
          (db) async => {
            for (final row in await db.query('box_events'))
              if (type == null ||
                  (jsonDecode(row['v']! as String) as Map)['type'] == type)
                partsOfKey(row['k']! as String)!.eventId,
          },
        );
        return found.containsAll(ids) ? copy : null;
      });

  test('the threads of deleted messages are known after a restart', () async {
    final carol = await otherDevice(await register('carol'));
    addTearDown(carol.dispose);
    await carol.initCryptoIdentity();
    final dan = await RawUser.signUp('dan');
    final chat = await alice.createChat([
      carol.userID!,
      dan.id,
    ], name: 'Invented');
    final id = RoomId(chat);
    await enter(carol, id);
    await dan.join(chat);
    final timeline = await alice.openTimeline(chat);
    await timeline.shows((state) => state.issues.length <= 1);
    Room here() => client().getRoomById(id)!;
    final there = carol.getRoomById(id)!;

    /// The root of every thread message, by its ID, and who wrote it.
    final threads = <String, String>{};
    final writers = <String, String>{};
    final roots = <String>[];
    for (var i = 0; i < 20; i++) {
      roots.add((await there.sendTextEvent('root $i'))!);
    }
    // Written here, by somebody else, and unreadable, all at once.
    await Future.wait([
      () async {
        for (var i = 0; i < 495; i++) {
          final sent = await here().sendEvent({
            'msgtype': 'm.text',
            'body': 'here $i',
            'm.relates_to': relation(roots[i % 20]),
          });
          threads[sent!] = roots[i % 20];
          writers[sent] = 'alice';
        }
      }(),
      () async {
        for (var i = 0; i < 495; i++) {
          final sent = await there.sendEvent({
            'msgtype': 'm.text',
            'body': 'there $i',
            'm.relates_to': relation(roots[i % 20]),
          });
          threads[sent!] = roots[i % 20];
          writers[sent] = 'carol';
        }
      }(),
      () async {
        for (var i = 0; i < 10; i++) {
          final sent = await dan.send(chat, 'm.room.encrypted', {
            'algorithm': 'm.megolm.v1.aes-sha2',
            'ciphertext': 'invented',
            'session_id': 'invented',
            'sender_key': 'invented',
            'device_id': 'INVENTED',
            'm.relates_to': relation(roots[i % 20]),
          });
          threads[sent] = roots[i % 20];
          writers[sent] = 'dan';
        }
      }(),
    ]);
    expect(threads, hasLength(1000));

    Future<Map<String, Map<String, Object?>>> rows(Storage storage) =>
        storage.inspect(
          'matrix',
          (db) async => {
            for (final row in await db.query('box_events'))
              if (partsOfKey(row['k']! as String) case final parts?
                  when threads.containsKey(parts.eventId))
                parts.eventId:
                    jsonDecode(row['v']! as String) as Map<String, Object?>,
          },
        );
    Object? relationIn(Object? event) => switch (event) {
      {'content': {'m.relates_to': {'event_id': final Object root}}} => root,
      _ => null,
    };
    Future<void> isStored(Iterable<String> ids) =>
        eventually('the messages', () async {
          final stored = {...await client().store.eventIds(here())};
          return stored.containsAll(ids) ? true : null;
        });

    await isStored(threads.keys);
    final before = await rows(await killedWith(threads.keys));
    expect(before, hasLength(1000));
    // Beside the content, also of those that cannot be read.
    expect(
      before.values.where((e) => e['type'] == EventTypes.Encrypted),
      hasLength(10),
    );
    for (final MapEntry(:key, :value) in before.entries) {
      expect(relationIn(value), threads[key]);
    }

    // Deleted while this device looks: own ones, and those of others by
    // themselves and by us.
    List<String> some(String writer, int start, int count) => [
      ...writers.keys
          .where((id) => writers[id] == writer)
          .skip(start)
          .take(count),
    ];
    final live = <String>[];
    for (final (message, delete) in [
      for (final m in some('alice', 0, 25)) (m, client().redactEvent),
      for (final m in some('carol', 0, 25)) (m, carol.redactEvent),
      for (final m in some('carol', 25, 5)) (m, client().redactEvent),
      for (final m in some('dan', 0, 5)) (m, client().redactEvent),
    ]) {
      await delete(id, EventId(message), 'delete-$message');
      live.add(message);
    }
    bool isDeleted(Map<String, Object?>? row) =>
        (row?['unsigned'] as Map?)?['redacted_because'] != null;
    await eventually('the deletions', () async {
      for (final message in live) {
        final event = await client().store.getEventById(
          EventId(message),
          here(),
        );
        if (!event!.redacted) return null;
      }
      return true;
    });

    // Killed here. The others are deleted while nobody looks, and so much is
    // written afterwards that the next sync leaves them out.
    final afterKill = await killed();
    await alice.close();
    final gone = <String>[];
    for (final message in some('carol', 30, 40)) {
      await carol.redactEvent(id, EventId(message), 'delete-$message');
      gone.add(message);
    }
    late final String newest;
    for (var i = 0; i < 120; i++) {
      final sent = await there.sendTextEvent('later $i');
      if (i == 119) newest = sent!;
    }
    storage = afterKill;
    alice = await storage.openAccount();
    await alice.reaches(AccountState.online);
    await isStored([newest]);
    final behindGap = await client().store.eventIds(here());
    expect(behindGap.length, lessThan(1000), reason: 'there was no gap');
    // The way back over the gap brings the messages again, without relation.
    final again = await alice.openTimeline(chat);
    for (var i = 0; i < 200 && again.state.hasOlder; i++) {
      await again.loadOlder();
    }
    await isStored(threads.keys);
    final deleted = {...live, ...gone};
    expect(deleted, hasLength(100));

    final last = await killed();
    final after = await rows(last);
    final known = await notes(last);
    expect(after, hasLength(1000));
    expect({
      for (final e in after.entries)
        if (isDeleted(e.value)) e.key,
    }, deleted);
    // The control: without the notes nothing would tell.
    final leftInRow = deleted.where((id) => relationIn(after[id]) != null);
    expect(leftInRow, isEmpty);
    expect(known, threads);

    // The same from the rows alone, for a database that is older than the
    // notes: all but the deleted ones.
    await noteAgain(last);
    expect(await notes(last), {
      for (final MapEntry(:key, :value) in threads.entries)
        if (!deleted.contains(key)) key: value,
    });

    // A message that goes takes its note with it.
    await alice.close();
    await storage.inspect('matrix', (db) async {
      await db.delete('box_events');
      expect(await db.query('thread_events'), isEmpty);
    });
  });

  test('odd messages neither stop the account nor lose their thread', () async {
    final carol = await otherDevice(await register('carol'));
    addTearDown(carol.dispose);
    await carol.initCryptoIdentity();
    final dan = await RawUser.signUp('dan');
    final chat = await alice.createChat([
      carol.userID!,
      dan.id,
    ], name: 'Invented');
    final other = await alice.createChat([carol.userID!], name: 'Other');
    for (final id in [chat, other]) {
      await enter(carol, RoomId(id));
    }
    await dan.join(chat);
    final timeline = await alice.openTimeline(chat);
    final id = RoomId(chat);
    final there = carol.getRoomById(id)!;
    Future<Event> stored(String event, [String? inChat]) =>
        eventually('the message', () async {
          final room = client().getRoomById(RoomId(inChat ?? chat))!;
          return client().store.getEventById(EventId(event), room);
        });
    Map<String, Object?> text(String body, [String? root]) => {
      'msgtype': 'm.text',
      'body': body,
      if (root != null) 'm.relates_to': relation(root),
    };

    final root = (await there.sendTextEvent('root'))!;
    // SQLite reads no JSON as deep as this, and the server cannot see it.
    final deep = await there.sendEvent({
      ...text('deep', root),
      'extra': jsonDecode('${'[' * 1200}${']' * 1200}'),
    });
    final after = await there.sendEvent(text('after', root));
    final elsewhere = await carol
        .getRoomById(RoomId(other))!
        .sendTextEvent('elsewhere');
    expect((await stored(deep!)).text, 'deep');
    expect((await stored(after!)).text, 'after');
    expect((await stored(elsewhere!, other)).text, 'elsewhere');
    expect(alice.state, AccountState.online);

    // A message whose key comes later.
    final keys = carol.encryption!.keyManager;
    carol.shareKeysWith = ShareKeysWith.verifiedOnly;
    await keys.clearOrUseOutboundGroupSession(id, wipe: true);
    final late = (await there.sendEvent(text('late', root)))!;
    expect((await stored(late)).type, EventTypes.Encrypted);
    expect(await notes(await killedWith([late])), {after: root, late: root});
    final sending = keys.getOutboundGroupSession(id)!.outboundGroupSession!;
    final session = sending.sessionId;
    final known = keys.getInboundGroupSession(id, session)!;
    // Another app may put the relation only inside the encryption.
    final inside = await dan.send(chat, 'm.room.encrypted', {
      'algorithm': AlgorithmTypes.megolmV1AesSha2,
      'ciphertext': sending.encrypt(
        jsonEncode({
          'type': EventTypes.Message,
          'room_id': chat,
          'content': text('inside', root),
        }),
      ),
      'session_id': session,
      'sender_key': carol.identityKey,
      'device_id': carol.deviceID,
    });
    expect((await stored(inside)).type, EventTypes.Encrypted);
    expect(await notes(await killedWith([late, inside])), {
      after: root,
      late: root,
    });
    await client().encryption!.keyManager.setInboundGroupSession(
      id,
      session,
      known.senderKey,
      {
        'algorithm': AlgorithmTypes.megolmV1AesSha2,
        'room_id': chat,
        'session_id': session,
        'session_key': known.inboundGroupSession!.exportAtFirstKnownIndex(),
        'sender_key': known.senderKey,
        'forwarding_curve25519_key_chain': <String>[],
      },
      forwarded: true,
      senderClaimedKeys: known.senderClaimedKeys,
    );
    for (final message in [late, inside]) {
      await eventually(
        'the opened message',
        () async =>
            (await stored(message)).type == EventTypes.Message ? true : null,
      );
    }
    // The last one stays in the main lane, also when it is open. The server
    // sees it there too, and refuses to read it in the thread.
    expect(
      await notes(await killedWith([late, inside], type: EventTypes.Message)),
      {after: root, late: root},
    );
    expect(
      (await stored(inside)).content.keys,
      isNot(contains('m.relates_to')),
    );
    Future<int> receipt(String event, String thread) async =>
        (await dan.request(
          'POST',
          '/_matrix/client/v3/rooms/${Uri.encodeComponent(chat)}/receipt/'
              'm.read/${Uri.encodeComponent(event)}',
          {'thread_id': thread},
        )).statusCode;
    expect(await receipt(inside, root), 400);
    expect(await receipt(inside, 'main'), 200);
    expect(await receipt(late, root), 200);
    await timeline.close();

    // The same rows in a database that is older than the notes.
    final old = await killed();
    await noteAgain(old);
    expect(await notes(old), {after: root, late: root});

    // And it still opens and goes on.
    await alice.close();
    alice = await storage.openAccount();
    await alice.reaches(AccountState.online);
    carol.shareKeysWith = ShareKeysWith.crossVerifiedIfEnabled;
    await stored((await there.sendTextEvent('at last'))!);
  });
}
