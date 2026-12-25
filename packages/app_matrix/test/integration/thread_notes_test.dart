// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 8))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/search_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/storage.dart';
import '../support/thread_notes.dart';

/// Whether the thread of a message is still known after it was deleted:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('the threads of deleted messages are known after a restart', () async {
    var storage = await Storage.temporary();
    final storages = [storage];
    MatrixAccount? account;
    addTearDown(() async {
      await account?.close();
      for (final storage in storages) {
        storage.delete();
      }
    });
    var alice = account = await storage.openAccount();
    await alice.signInAs(await register('alice'));
    await alice.createIdentity();
    await alice.close();
    // The tables of the SDK are there now.
    await storage.inspect('matrix', (db) async {
      await installThreadNotes(db);
      expect(await db.rawQuery('PRAGMA recursive_triggers'), [
        {'recursive_triggers': 0},
      ]);
    });
    alice = account = await storage.openAccount();
    await alice.reaches(AccountState.online);

    final carol = await otherDevice(await register('carol'));
    addTearDown(carol.dispose);
    await carol.initCryptoIdentity();
    final dan = await RawUser.signUp('dan');
    final chat = await alice.createChat([
      carol.userID!,
      dan.id,
    ], name: 'Invented');
    final id = RoomId(chat);
    await carol.joinRoom(id);
    await carol.waitForRoomInSync(id, join: true);
    await dan.join(chat);
    final timeline = await alice.openTimeline(chat);
    await timeline.shows((state) => state.issues.length <= 1);
    MatrixClient client() => alice.sdkClient! as MatrixClient;
    Room here() => client().getRoomById(id)!;
    final there = carol.getRoomById(id)!;

    /// The root of every thread message, by its ID, and who wrote it.
    final threads = <String, String>{};
    final writers = <String, String>{};
    final roots = <String>[];
    for (var i = 0; i < 20; i++) {
      roots.add((await there.sendTextEvent('root $i'))!);
    }
    Map<String, Object?> relation(String root) => {
      'rel_type': RelationshipTypes.thread,
      'event_id': root,
      'is_falling_back': true,
      'm.in_reply_to': {'event_id': root},
    };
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
    Future<Map<String, String>> notes(Storage storage) => storage.inspect(
      'matrix',
      (db) async => {
        for (final row in await db.query('thread_events'))
          partsOfKey(row['k']! as String)!.eventId: row['root']! as String,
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
    Future<Storage> killed() async {
      final copy = storage.snapshot();
      storages.add(copy);
      return copy;
    }

    await isStored(threads.keys);
    final before = await rows(await killed());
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
    alice = account = await storage.openAccount();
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
    await last.inspect('matrix', (db) async {
      await db.delete('thread_events');
      await noteStoredThreads(db);
    });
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
}
