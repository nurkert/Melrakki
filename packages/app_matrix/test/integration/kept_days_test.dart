// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 8))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
// ignore: implementation_imports, how the SDK locks its keys
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import '../support/homeserver.dart';
import '../support/kept_days.dart';
import '../support/meddler.dart';
import '../support/storage.dart';

/// Whether the SDK goes on after its old messages were deleted beneath it:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  late String userId;

  late Storage storage;
  late MatrixAccount alice;
  late Meddler line;

  setUp(() async {
    storage = await Storage.temporary();
    line = Meddler();
    alice = await storage.openAccount(httpClient: line);
    addTearDown(() async {
      await alice.close();
      storage.delete();
    });
    await alice.signInAs(await register('alice'));
    await alice.createIdentity();
    userId = alice.sdkClient!.userID!;
  });

  MatrixClient client() => alice.sdkClient! as MatrixClient;

  Future<void> reopen() async {
    alice = await storage.openAccount(httpClient: line);
    await alice.reaches(AccountState.online);
  }

  Future<Client> someone(String name) async {
    final other = await otherDevice(await register(name));
    addTearDown(other.dispose);
    await other.initCryptoIdentity();
    return other;
  }

  Future<String> chatWith(Client other, String name) async {
    final chat = await alice.createChat([other.userID!], name: name);
    await enter(other, RoomId(chat));
    final timeline = await alice.openTimeline(chat);
    await timeline.shows((s) => s.issues.isEmpty);
    await timeline.close();
    return chat;
  }

  Future<void> isStored(String chat, Iterable<String?> ids) =>
      eventually('the messages', () async {
        final room = client().getRoomById(RoomId(chat));
        if (room == null) return null;
        final here = {...await client().store.eventIds(room)};
        return here.containsAll(ids) ? true : null;
      });

  /// A moment that no message shares.
  Future<DateTime> moment(Room room, String? newest) async {
    // By the clock of the server. Until a sync has brought its own message back,
    // a client has it with the time at which it was written there.
    final event = await eventually('the time of the message', () async {
      final event = await room.getEventById(EventId(newest!));
      return event?.status.isSynced ?? false ? event : null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return event.originServerTs.add(const Duration(milliseconds: 1));
  }

  /// Such a device has no key of the backup, which would hide a loss.
  Future<void> withoutBackup() =>
      storage.inspect('matrix', (db) => db.delete('box_ssss_cache'));

  Future<Swept> sweep(
    DateTime before, {
    Set<String> expired = const {},
    bool shortensKeys = true,
  }) async {
    await alice.close();
    await withoutBackup();
    return storage.inspect(
      'matrix',
      (db) => sweepOld(
        db,
        before: before,
        userId: userId,
        expired: expired,
        shortensKeys: shortensKeys,
      ),
    );
  }

  Future<Map<String, Map<String, Object?>>> table(String name) =>
      storage.inspect(
        'matrix',
        (db) async => {
          for (final row in await db.query(name))
            row['k']! as String:
                jsonDecode(row['v']! as String) as Map<String, Object?>,
        },
      );

  /// Which of [ids], as the server has them in [rows], the keys in [sessions]
  /// open, whichever form of a key somebody takes.
  Set<String> openedBy(
    Map<String, Map<String, Object?>> sessions,
    Map<String, Map<String, Object?>> rows,
    Iterable<String> ids,
  ) {
    final forms = {
      for (final MapEntry(key: id, value: session) in sessions.entries)
        id: [
          vod.InboundGroupSession.fromPickleEncrypted(
            pickle: session['pickle']! as String,
            pickleKey: userId.toPickleKey(),
          ),
          if ((jsonDecode(session['content']! as String) as Map)['session_key']
              case final String key)
            key.startsWith('Ag')
                ? vod.InboundGroupSession(key)
                : vod.InboundGroupSession.import(key),
        ],
    };
    bool opens(vod.InboundGroupSession key, String text) {
      try {
        key.decrypt(text);
        return true;
      } on Exception {
        return false;
      }
    }

    return {
      for (final id in ids)
        for (final content in [
          rows[id]!['content'],
          (rows[id]!['original_source'] as Map?)?['content'],
        ])
          if (content case {
            'session_id': final String key,
            'ciphertext': final String text,
          })
            if ((forms[key] ?? const []).any((form) => opens(form, text))) id,
    };
  }

  /// All values of all tables of one database.
  Future<String> dump(String name) => storage.inspect(name, (db) async {
    final text = StringBuffer();
    for (final table in await db.query(
      'sqlite_master',
      where: "type = 'table'",
    )) {
      for (final row in await db.query(table['name']! as String)) {
        text.writeln(
          row.values.map((v) => v is Uint8List ? latin1.decode(v) : v),
        );
      }
    }
    return '$text';
  });

  /// All messages of a chat as the app shows them, the oldest first.
  Future<List<Message>> shown(String chat) async {
    final timeline = await alice.openTimeline(chat);
    for (var i = 0; i < 200 && timeline.state.hasOlder; i++) {
      await timeline.loadOlder();
    }
    expect(timeline.state.hasOlder, isFalse);
    final messages = [...timeline.state.messages.reversed];
    await timeline.close();
    return messages;
  }

  String textOf(Message m) => switch (m.content) {
    TextContent(:final text) => text,
    final other => '${other.runtimeType}',
  };

  test('the account goes on after its old messages are deleted', () async {
    final carol = await someone('carol');
    final chat = await chatWith(carol, 'Invented');
    final quiet = await chatWith(carol, 'Quiet');
    Room here(String id) => client().getRoomById(RoomId(id))!;
    Room there(String id) => carol.getRoomById(RoomId(id))!;

    Future<Map<String, String>> write(int from, int to, String word) async {
      final texts = <String, String>{};
      await Future.wait([
        for (final (name, room) in [
          ('here', here(chat)),
          ('there', there(chat)),
        ])
          () async {
            for (var i = from; i < to; i++) {
              final text = '$word $name $i.';
              texts[(await room.sendTextEvent(text))!] = text;
            }
          }(),
      ]);
      return texts;
    }

    // 800 old ones, with everything that hangs on a message.
    final old = await write(0, 400, 'marmot');
    final [first, second, third, ...] = old.keys.toList();
    await there(chat)
        .sendTextEvent('marmot changed', editEventId: EventId(second));
    await there(chat).sendReaction(EventId(first), 'x');
    await carol.redactEvent(
      RoomId(chat),
      EventId(old.keys.firstWhere((id) => old[id]!.contains('there'))),
      'redact',
    );
    // A chat in which nobody has written since.
    for (var i = 0; i < 5; i++) {
      await here(quiet).sendTextEvent('marmot quiet here $i');
      final last = await there(quiet).sendTextEvent('marmot quiet there $i');
      if (i == 4) await isStored(quiet, [last]);
    }
    // Written long ago, and never sent.
    line.answer = (request) =>
        request.path.contains('/send/') ? (502, <String, Object?>{}) : null;
    final writing = await alice.openTimeline(quiet);
    await writing.send('still to be sent');
    await writing.message('still to be sent', Delivery.sending);
    await writing.close();
    final lastOld = await there(chat).sendTextEvent('marmot at last');
    await isStored(chat, [...old.keys, lastOld]);
    final before = await moment(there(chat), lastOld);
    line.answer = null;

    // 200 new ones, some of them about old ones.
    final fresh = await write(400, 500, 'badger');
    await there(chat).sendReaction(EventId(third), 'y');
    final late = await there(chat).sendTextEvent(
      'badger changed late',
      editEventId: EventId(
        old.keys.lastWhere((id) => old[id]!.contains('there')),
      ),
    );
    final answer = await there(chat).sendTextEvent(
      'badger answer',
      inReplyTo: await there(chat).getEventById(EventId(third)),
    );
    await isStored(chat, [...fresh.keys, late, answer]);
    // So that who wrote them is noted, as when somebody reads.
    await shown(quiet);
    final readBefore = await shown(chat);
    expect(readBefore.length, greaterThan(1000));
    await storage.isIndexed(alice);
    final sessions = await table('box_inbound_group_session');
    final carolsKey = carol.encryption!.keyManager
        .getOutboundGroupSession(RoomId(quiet))!
        .outboundGroupSession!
        .sessionId;

    // What the SDK complains about.
    final faults = <String>[];
    void Function(LogEvent)? mine;
    // Our own code sets it again with every call.
    final listening = Timer.periodic(Duration.zero, (_) {
      final set = Logs().onLog;
      if (set != null && identical(set, mine)) return;
      Logs().onLog = mine = (event) {
        if (event.level.index <= Level.warning.index) {
          faults.add('${event.level.name}: ${event.title} ${event.exception}');
        }
        set?.call(event);
      };
    });
    addTearDown(listening.cancel);
    // The control: it does so too when such a device only closes and opens.
    await alice.close();
    await withoutBackup();
    await reopen();
    await shown(chat);
    // Also when the devices of somebody come while it closes. They are asked
    // for again then; see 'when a list of devices comes after closing'.
    final asked = Completer<void>();
    final closed = Completer<void>();
    line.holds = (request) {
      if (request.path != '/keys/query') return null;
      if (!asked.isCompleted) asked.complete();
      return closed.future;
    };
    unawaited(client().updateUserDeviceKeys(additionalUsers: {carol.userID!}));
    await asked.future;
    // Our line stays open, so the question of the closed client gets its answer
    // now, and it says that it drops it.
    await there(chat).setTyping(true, timeout: 1000);
    await Future<void>.delayed(const Duration(seconds: 2));
    await alice.close();
    line.holds = null;
    closed.complete();
    const tooLate =
        'error: [Vodozemac] Unable to update user device keys '
        'AccountException(wrongState)';
    await eventually(
      'the list that comes too late',
      () async => faults.contains(tooLate) ? true : null,
    );
    final usual = {...faults};
    faults.clear();

    final rowsBefore = await table('box_events');
    final watch = Stopwatch()..start();
    final swept = await sweep(before);
    final took = watch.elapsedMilliseconds;

    // Nothing old is left, and everything else is as it was.
    int time(Map<String, Object?> row) => row['origin_server_ts']! as int;
    final rowsAfter = await table('box_events');
    final limit = before.millisecondsSinceEpoch;
    expect(rowsAfter, {
      for (final MapEntry(:key, :value) in rowsBefore.entries)
        if (time(value) >= limit || !key.contains(r'|$')) key: value,
    });
    final text = await dump('matrix');
    // Other apps copy the answered text into a new answer.
    final quoting = const LineSplitter()
        .convert(text)
        .where((row) => row.contains('marmot'));
    expect(quoting, isNotEmpty);
    expect(quoting.where((row) => !row.contains('badger answer')), isEmpty);
    expect(text, contains('badger there 499'));
    // No key that is left opens it, and what stays can still be opened.
    final gone = rowsBefore.keys.where((id) => !rowsAfter.containsKey(id));
    expect(openedBy(sessions, rowsBefore, gone).length, greaterThan(800));
    final left = await table('box_inbound_group_session');
    expect(openedBy(left, rowsBefore, gone), isEmpty);
    expect(
      openedBy(left, rowsBefore, rowsAfter.keys),
      openedBy(sessions, rowsBefore, rowsAfter.keys),
    );
    // One of them was used on both sides of the limit.
    Set<Object?> usedBy(Iterable<String> ids) => {
      for (final id in ids)
        if (rowsBefore[id]!['original_source'] case {
          'content': final Map<String, Object?> c,
        })
          c['session_id'],
    };
    final both = usedBy(gone).intersection(usedBy(rowsAfter.keys));
    expect(both, isNotEmpty);
    final fates = [
      for (final fate in KeyFate.values)
        '${swept.keys.values.where((f) => f == fate).length} ${fate.name}',
    ];
    // What docs/prototypes/12 says.
    // ignore: avoid_print
    print(
      '${swept.messages} of ${rowsBefore.length} rows in $took ms, keys: '
      '${fates.join(', ')}, used on both sides: ${both.length}',
    );
    expect(both.every((id) => swept.keys[id] == KeyFate.shortened), isTrue);
    // Neither is the old form of a key.
    String keyIn(Map<String, Object?> row) =>
        (jsonDecode(row['content']! as String) as Map)['session_key'] as String;
    var forms = 0;
    for (final MapEntry(key: id, :value) in swept.keys.entries) {
      if (value == KeyFate.kept) continue;
      forms++;
      expect(text, isNot(contains(keyIn(sessions[id]!))));
      expect(text, isNot(contains(sessions[id]!['pickle'])));
    }
    expect(forms, greaterThan(3));
    expect(swept.keys[carolsKey], KeyFate.shortened);
    // The index is a database of its own, which catches up after the start.
    expect(await dump('matrix_search'), contains('marmot'));

    // The other half of the sweep: what is gone does not come back.
    Object? cut(Passing request, Object? json) =>
        request.path.endsWith('/messages')
        ? cutOld(json! as Map<String, Object?>, before)
        : json;
    line.change = cut;
    await reopen();
    final watching = [
      client().onEncryptionError.stream.listen((e) => faults.add('$e')),
      client().onSyncStatus.stream
          .where((s) => s.status == SyncStatus.error)
          .listen((s) => faults.add('${s.error?.exception}')),
    ];

    final read = await shown(chat);
    expect(
      [for (final m in read) textOf(m)],
      [
        for (final m in readBefore)
          if (!m.time.isBefore(before)) textOf(m),
      ],
    );
    expect(read.map(textOf), containsAll(fresh.values));
    expect(read.every((m) => m.protection == Protection.confirmed), isTrue);

    // Received, with a key that was used before.
    final again = await there(quiet).sendTextEvent('badger with the old key');
    expect(
      carol.encryption!.keyManager
          .getOutboundGroupSession(RoomId(quiet))!
          .outboundGroupSession!
          .sessionId,
      carolsKey,
    );
    final more = await there(chat).sendTextEvent('badger received');
    await isStored(quiet, [again]);
    await isStored(chat, [more]);
    // Sent, also what waited.
    for (final id in [chat, quiet]) {
      final timeline = await alice.openTimeline(id);
      await timeline.send('badger sent');
      final sent = await timeline.message('badger sent', Delivery.sent);
      await timeline.close();
      final arrived = await eventually('the message there', () async {
        final event = await there(id).getEventById(EventId(sent.id));
        return event?.type == EventTypes.Message ? event : null;
      });
      expect(arrived.body, 'badger sent');
    }
    final inQuiet = await shown(quiet);
    expect(
      inQuiet.map(textOf),
      unorderedEquals([
        'still to be sent',
        'badger with the old key',
        'badger sent',
      ]),
    );

    await storage.isIndexed(alice);
    expect(await dump('matrix_search'), isNot(contains('marmot')));

    // And after another start.
    final last = await shown(chat);
    await alice.close();
    await reopen();
    expect((await shown(chat)).map(textOf), last.map(textOf));
    expect((await shown(quiet)).map(textOf), inQuiet.map(textOf));
    expect(faults.toSet().difference(usual), isEmpty);
    for (final subscription in watching) {
      await subscription.cancel();
    }

    // The control: with every sync the SDK stores a new place from which older
    // messages are asked for, so an empty one does not last.
    final next = await there(chat).sendTextEvent('badger again');
    await isStored(chat, [next]);
    line.change = null;
    await alice.close();
    await reopen();
    final back = await shown(chat);
    expect(back.length, greaterThan(last.length + 700));
    expect(back.first.content, isNot(isA<TextContent>()));
  });

  test('a key goes with what it can open', () async {
    final carol = await someone('carol');
    final chat = await chatWith(carol, 'Quiet');
    final room = RoomId(chat);
    final there = carol.getRoomById(room)!;
    final keys = carol.encryption!.keyManager;
    String current() =>
        keys.getOutboundGroupSession(room)!.outboundGroupSession!.sessionId;
    Future<void> hasKey(String id) => eventually(
      'the key',
      () async =>
          await client().database.getInboundGroupSession(room, id) == null
          ? null
          : true,
    );

    // One key with a message on each side of the limit.
    final old = await there.sendTextEvent('marmot');
    await isStored(chat, [old]);
    final before = await moment(there, old);
    final fresh = await there.sendTextEvent('badger');
    await isStored(chat, [fresh]);
    final shared = current();
    // Another one that came without a message.
    await keys.clearOrUseOutboundGroupSession(room, wipe: true);
    await keys.prepareOutboundGroupSession(room);
    final unused = current();
    expect(unused, isNot(shared));
    await hasKey(unused);

    await alice.close();
    final rows = await table('box_events');
    final all = await table('box_inbound_group_session');
    final ids = ['$chat|$old', '$chat|$fresh'];
    expect(openedBy(all, rows, ids), ids.toSet());
    // As if the first one had come before its key and was never opened.
    await storage.inspect('matrix', (db) async {
      await db.update(
        'box_events',
        {'v': jsonEncode(rows[ids.first]!['original_source'])},
        where: 'k = ?',
        whereArgs: [ids.first],
      );
      await db.update(
        'box_inbound_group_session',
        {
          'v': jsonEncode({...all[shared]!, 'indexes': '{}'}),
        },
        where: 'k = ?',
        whereArgs: [shared],
      );
    });

    var swept = await sweep(before);
    expect(swept.keys[shared], KeyFate.shortened);
    expect(swept.keys[unused], KeyFate.kept);
    expect(openedBy(await table('box_inbound_group_session'), rows, ids), {
      ids.last,
    });

    // Once nobody writes with them any more.
    swept = await sweep(before, expired: {shared, unused});
    expect(swept.keys[shared], KeyFate.kept);
    expect(swept.keys[unused], KeyFate.deleted);
    swept = await sweep(DateTime.now(), expired: {shared});
    expect(swept.keys[shared], KeyFate.deleted);
    expect(
      openedBy(await table('box_inbound_group_session'), rows, ids),
      isEmpty,
    );
  });

  test('a key deleted with its last message is missed', () async {
    final carol = await someone('carol');
    final chat = await chatWith(carol, 'Quiet');
    final there = carol.getRoomById(RoomId(chat))!;
    final first = await there.sendTextEvent('marmot');
    await isStored(chat, [first]);
    final swept = await sweep(await moment(there, first), shortensKeys: false);
    expect(swept.keys.values, contains(KeyFate.deleted));
    await reopen();
    final next = await there.sendTextEvent('badger');
    await isStored(chat, [next]);
    final stored = await client().store.getEventById(
      EventId(next!),
      client().getRoomById(RoomId(chat))!,
    );
    expect(stored!.type, EventTypes.Encrypted);
    expect((await shown(chat)).single.content, isNot(isA<TextContent>()));
  });

  test('the server brings old messages back unless they are cut', () async {
    final dan = await RawUser.signUp('dan');
    final chat = await dan.createRoom(
      name: 'Invented',
      invite: [client().userID!],
    );
    await enter(client(), RoomId(chat));
    late String newest;
    for (var i = 0; i < 5; i++) {
      newest = await dan.send(chat, 'm.room.message', {
        'msgtype': 'm.text',
        'body': 'marmot $i',
      });
    }
    await isStored(chat, [newest]);
    final before = await moment(client().getRoomById(RoomId(chat))!, newest);
    await sweep(before);
    expect(await dump('matrix'), isNot(contains('marmot')));

    // So much happens that the next sync leaves a gap, and no message is in it.
    for (var i = 0; i < 15; i++) {
      await dan.call(
        'PUT',
        '/rooms/${Uri.encodeComponent(chat)}/state/m.room.topic/',
        {'topic': 'topic $i'},
      );
    }
    final swept = storage;
    storage = swept.snapshot();
    addTearDown(storage.delete);
    Future<Object?> lastEvent() async =>
        (await table('box_rooms'))[chat]!['last_event'];
    // The control: the SDK asks for the newest message by itself.
    await reopen();
    await eventually(
      'the old message',
      () async => '${await lastEvent()}'.contains('marmot') ? true : null,
    );
    final back = await shown(chat);
    expect(back.map(textOf), contains('marmot 0'));
    await alice.close();

    // With the answers of the server cut at the same time.
    storage = swept;
    line.change = (request, json) => request.path.endsWith('/messages')
        ? cutOld(json! as Map<String, Object?>, before)
        : json;
    await reopen();
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(await shown(chat), isEmpty);
    expect(await dump('matrix'), isNot(contains('marmot')));
    final sent = await dan.send(chat, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'badger',
    });
    await isStored(chat, [sent]);
    expect((await shown(chat)).map(textOf), ['badger']);
  });

  test('nothing is left in the pages of the file', () async {
    final carol = await someone('carol');
    final chat = await chatWith(carol, 'Quiet');
    final there = carol.getRoomById(RoomId(chat))!;
    late String? last;
    for (var i = 0; i < 40; i++) {
      last = await there.sendTextEvent('marmot $i ${'long ' * 100}');
    }
    await isStored(chat, [last]);
    final before = await moment(there, last);
    await alice.close();
    // The same tables without encryption, or nothing could be searched.
    for (final isSecure in [false, true]) {
      final path = '${storage.directory.path}/plain-$isSecure.db';
      await storage.inspect('matrix', (db) async {
        // So it is for the databases of the app already.
        expect(
          (await db.rawQuery('PRAGMA secure_delete')).single.values.single,
          1,
        );
        await db.execute("ATTACH DATABASE '$path' AS plain KEY ''");
        await db.rawQuery("SELECT sqlcipher_export('plain')");
        await db.execute('DETACH DATABASE plain');
      });
      final db = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await db.rawQuery('PRAGMA journal_mode = WAL');
      // Said both times, as its default depends on how SQLite was built.
      await db.rawQuery('PRAGMA secure_delete = ${isSecure ? 'ON' : 'OFF'}');
      bool isThere() => ['', '-wal', '-shm'].any((end) {
        final file = File('$path$end');
        return file.existsSync() &&
            latin1.decode(file.readAsBytesSync()).contains('marmot');
      });
      expect(isThere(), isTrue);
      await sweepOld(db, before: before, userId: userId);
      expect(isThere(), !isSecure, reason: 'secure_delete $isSecure');
      await db.close();
    }
  });
}
