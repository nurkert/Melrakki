// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/file_store.dart';
import 'package:app_matrix/src/kept_clock.dart';
import 'package:app_matrix/src/kept_days.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/matrix_store.dart';
import 'package:app_matrix/src/message_search.dart';
import 'package:app_matrix/src/schema_steps.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:app_matrix/src/workplace.dart';
import 'package:app_vault/testing.dart' show EncryptedSearchIndex;
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports, how the SDK locks its keys
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/kept_vault.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const quietRoom = '!quiet:example.test';

/// In every message that has to go, and in every one that stays.
const old = 'marmot';
const fresh = 'badger';

void main() {
  late FakeServer server;
  late Storage storage;
  late DateTime now;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    now = DateTime.now();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open({
    KeptDays days = KeptDays.seven,
    Set<String>? chosen,
  }) async => account = await storage.openAccount(
    profile: WorkplaceProfile(days),
    chosenChats: chosen,
    httpClient: server,
    now: () => now,
  );

  Future<void> close() async {
    await account?.close();
    account = null;
  }

  Map<String, Object?> sent(Map<String, Object?> event, Duration ago) => {
    ...event,
    'origin_server_ts': now.subtract(ago).millisecondsSinceEpoch,
  };

  MatrixClient client() => account!.sdkClient! as MatrixClient;

  /// Everything that was pushed so far is in the files.
  Future<void> settled() => settle(server, client());

  Map<String, Object?> chatOf(List<Map<String, Object?>> timeline) => {
    'state': {
      'events': [
        event('m.room.create', {}, stateKey: ''),
        member(userId, name: 'Alice'),
        member(bob, name: 'Bob'),
        encryption(),
      ],
    },
    'timeline': {'events': timeline, 'limited': false, 'prev_batch': 'before'},
  };

  /// Two chats with messages from five days ago. In one of them somebody has
  /// written just now as well, with the same key.
  Future<({String shared, String over, String unused})> fill() async {
    await open(chosen: {roomId, quietRoom});
    await account!.signInTo(server);
    final device = FakeDevice(bob, 'PHONE');
    final shared = device.shareSession(server);
    final over = device.shareSession(server, chat: quietRoom);
    final unused = device.shareSession(server);
    const ago = Duration(days: 5);
    final first = sent(shared.message('$old one', sender: bob), ago);
    server.push({
      'rooms': {
        'join': {
          roomId: chatOf([
            first,
            sent(shared.message('$old two', sender: bob), ago),
            sent(reaction(first['event_id'], '👍', sender: bob), ago),
            sent(
              shared.message(
                '$old edited',
                sender: bob,
                replaces: first['event_id'],
              ),
              ago,
            ),
            for (var i = 0; i < 3; i++)
              sent(shared.message('$fresh $i', sender: bob), Duration.zero),
          ]),
          quietRoom: chatOf([sent(text('$old quiet', sender: bob), ago)]),
        },
      },
    });
    await settled();
    // The SDK opens a message of another chat than the fake device writes in.
    await storage.isIndexed(account!);
    final files = await FileStore.open(
      await storage.open('matrix_files'),
      budget: FileStore.smallBudget,
    );
    files.accountOf = () => userId;
    final events = await client().store.eventIds(
      client().getRoomById(const RoomId(roomId))!,
    );
    for (final (id, word) in [
      ('${first['event_id']}', old),
      (events.first, fresh),
    ]) {
      await files.add((
        chatId: roomId,
        messageId: id,
        part: AttachmentPart.full,
      ), Stream.value(utf8.encode('$word picture')));
    }
    await files.close();
    return (shared: shared.id, over: over.id, unused: unused.id);
  }

  test('what is older than the days is gone before anybody can look', () async {
    final keys = await fill();
    await close();
    final before = await storage.rows('box_events');
    final sessions = await storage.rows('box_inbound_group_session');
    // The control: each kind is there.
    final traces = await storage.traces(old);
    expect(
      traces.keys,
      containsAll(['box_events', 'box_rooms', 'texts_content', 'pieces']),
    );
    expect(sessions.keys, containsAll([keys.shared, keys.over, keys.unused]));
    int time(Map<String, Object?> row) => row['origin_server_ts']! as int;
    final limit = now.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
    final gone = before.keys.where((id) => time(before[id]!) < limit).toSet();
    expect(gone, hasLength(5));
    expect(openedBy(sessions, before, gone, userId), hasLength(3));

    now = now.add(const Duration(days: 3));
    server.isOnline = false;
    await open();
    expect(await storage.traces(old), isEmpty);
    // What came just now is as it was.
    expect((await storage.traces(fresh)).keys, containsAll(traces.keys));
    final chats = {for (final chat in account!.chats) chat.id: chat};
    expect(chats.keys, {roomId, quietRoom});
    expect(chats[quietRoom]!.lastMessage, isNull);
    expect(chats[roomId]!.lastMessage, isNotNull);
    await close();

    final after = await storage.rows('box_events');
    expect(after.keys.toSet(), before.keys.toSet().difference(gone));
    // No key that is left opens what has gone, and the rest still opens.
    final left = await storage.rows('box_inbound_group_session');
    expect(openedBy(left, before, gone, userId), isEmpty);
    expect(openedBy(left, before, after.keys, userId), after.keys.toSet());
    for (final field in ['pickle', 'content']) {
      final former = sessions[keys.shared]![field]! as String;
      expect(await storage.traces(former), isEmpty, reason: field);
    }
    for (final id in gone) {
      final part = id.split('|').last;
      final whole = RegExp('${RegExp.escape(part)}(?![0-9])');
      expect(await storage.traces(whole), isEmpty, reason: part);
    }
  });

  test('each number of days is held to', () async {
    for (final days in KeptDays.values) {
      await close();
      storage.delete();
      storage = await Storage.temporary();
      server = FakeServer();
      await open(days: days, chosen: {roomId});
      await account!.signInTo(server);
      const hour = Duration(hours: 1);
      final limit = Duration(days: days.days);
      server.push({
        'rooms': {
          'join': {
            roomId: chatOf([
              // Never stored, although the server sends it.
              sent(text('$old before', sender: bob), limit + hour),
              sent(text('$old next', sender: bob), limit - hour),
              sent(text('$fresh stays', sender: bob), limit - hour * 3),
            ]),
          },
        },
      });
      await settled();
      expect(await storage.traces('$old before'), isEmpty);
      expect(await storage.traces('$old next'), isNotEmpty);
      await close();
      now = now.add(hour * 2);
      await open(days: days);
      expect(await storage.traces(old), isEmpty, reason: '$days');
      expect(await storage.traces(fresh), isNotEmpty, reason: '$days');
    }
  });

  test('a clock that is set back keeps nothing longer', () async {
    await fill();
    await close();
    final today = now;
    now = today.add(const Duration(days: 1));
    await open();
    expect(await storage.traces(old), isNotEmpty);
    await close();

    // Back by a year, and two days go by.
    now = today.subtract(const Duration(days: 365));
    await open();
    expect(await storage.traces(old), isNotEmpty);
    // What comes now is dated by the server, and stays its days.
    await account!.reaches(AccountState.online);
    server.pushRoom(
      timeline: [
        {
          ...text('$fresh today'),
          'origin_server_ts': today
              .add(const Duration(days: 1))
              .millisecondsSinceEpoch,
        },
      ],
    );
    await settled();
    expect(await storage.traces('$fresh today'), isNotEmpty);
    await close();

    // The next time it is right, or a server is heard.
    now = today.add(const Duration(days: 3));
    await open();
    expect(await storage.traces(old), isEmpty);
    await close();
    now = today.subtract(const Duration(days: 365));
    server.pushRoom(
      timeline: [
        {
          ...text('$old again'),
          'origin_server_ts': today
              .subtract(const Duration(days: 5))
              .millisecondsSinceEpoch,
        },
      ],
    );
    await open();
    await account!.reaches(AccountState.online);
    await settled();
    expect(await storage.traces(old), isEmpty);
  });

  group('the clock', () {
    late Database db;
    late TrustStore trust;
    setUp(() async {
      db = await storage.open('matrix_trust');
      trust = await TrustStore.open(db);
    });
    tearDown(() => db.close());

    /// What a program that starts now takes for the time.
    DateTime time(DateTime device, [Duration uptime = Duration.zero]) =>
        KeptClock(trust, () => device, () => uptime).now();

    test('is never earlier than what it has shown', () async {
      await KeptClock(trust, () => DateTime(2030), () => Duration.zero).note();
      expect(time(DateTime(2029)), DateTime(2030));
      expect(time(DateTime(2031)), DateTime(2031));
      // While it runs, the clock of the computer moves it in no direction.
      var device = DateTime(2032);
      var uptime = Duration.zero;
      final clock = KeptClock(trust, () => device, () => uptime);
      expect(clock.now(), DateTime(2032));
      for (final odd in [DateTime(1970), DateTime(2060)]) {
        device = odd;
        expect(clock.now(), DateTime(2032));
      }
      uptime = const Duration(hours: 3);
      expect(clock.now(), DateTime(2032, 1, 1, 3));
    });

    test('runs on with the computer after it was set back', () async {
      const day = Duration(days: 1);
      await KeptClock(trust, () => DateTime(2030), () => day).note();
      final back = DateTime(2020);
      expect(time(back, day), DateTime(2030));
      expect(time(back, day * 4), DateTime(2030, 1, 4));
      // Started again since: at least as long as it runs now.
      expect(time(back, day ~/ 2), DateTime(2030, 1, 1, 12));
      // It adds up, however often it is opened and set back.
      for (var i = 1; i <= 5; i++) {
        await KeptClock(trust, () => back, () => day * (1 + i)).note();
      }
      expect(time(back, day * 6), DateTime(2030, 1, 6));
      // Once it is right again, nothing was added to it.
      expect(time(DateTime(2030, 1, 9), day * 9), DateTime(2030, 1, 9));
    });

    test('believes a server more than the computer', () async {
      // Once wrong by years, and everything new would be gone at each start.
      await KeptClock(trust, () => DateTime(2040), () => Duration.zero).note();
      final clock = KeptClock(trust, () => DateTime(2040), () => Duration.zero);
      await clock.hear(DateTime(2030, 5));
      expect(clock.now(), DateTime(2030, 5));
      expect(time(DateTime(2029)), DateTime(2030, 5));
    });
  });

  group('a clock that is years ahead', () {
    /// How often a program asked for the time alone.
    int asked() =>
        server.calls.where((c) => c.path.endsWith('versions')).length;

    test('deletes nothing until a server is asked', () async {
      await fill();
      await account!.saveDraft(roomId, const Draft('$fresh draft'));
      await close();
      final before = await storage.traces(fresh);
      final today = now;
      now = today.add(const Duration(days: 4 * 365));
      server.isOnline = false;
      await expectLater(open(), failsWith(AccountFailure.clockDoubtful));
      expect(await storage.traces(fresh), before);
      expect(await storage.traces(old), isNotEmpty);
      // Still so the next time: nothing of it was noted.
      await expectLater(open(), failsWith(AccountFailure.clockDoubtful));
      expect(await storage.traces(fresh), before);

      // Right again, everything is as it was.
      now = today;
      await open();
      expect(await storage.traces(fresh), before);
      expect(account!.draftOf(roomId)!.text, '$fresh draft');
      await close();

      // Or a server is there and knows better.
      server
        ..isOnline = true
        ..date = today.add(const Duration(days: 3));
      now = today.add(const Duration(days: 4 * 365));
      final before2 = asked();
      await open();
      expect(asked(), before2 + 1);
      expect(await storage.traces(old), isEmpty);
      expect(await storage.traces(fresh), isNotEmpty);
      expect(account!.draftOf(roomId)!.text, '$fresh draft');
    });

    test('is believed if the server says the same', () async {
      await fill();
      await close();
      now = now.add(const Duration(days: 4 * 365));
      server.date = now;
      await open();
      expect(await storage.traces(old), isEmpty);
      expect(await storage.traces(fresh), isEmpty);
    });

    test('by weeks only, it is believed without a server', () async {
      await fill();
      await close();
      now = now.add(const Duration(days: 60));
      server.isOnline = false;
      await open();
      expect(await storage.traces(old), isEmpty);
      expect(await storage.traces(fresh), isEmpty);
    });

    test('is not asked about after a usual pause', () async {
      await fill();
      await close();
      final before = asked();
      now = now.add(const Duration(days: 6));
      await open();
      expect(asked(), before);
    });
  });

  test('without a server and a right clock, messages still go', () async {
    await fill();
    await close();
    final today = now;
    server.isOnline = false;
    now = today.subtract(const Duration(days: 365));
    for (final (days, isThere) in [(1, true), (3, false)]) {
      account = await storage.openAccount(
        profile: const WorkplaceProfile(KeptDays.seven),
        httpClient: server,
        now: () => now,
        uptime: () => Duration(days: days),
      );
      expect(
        await storage.traces(old),
        isThere ? isNotEmpty : isEmpty,
        reason: 'after $days days',
      );
      expect(await storage.traces(fresh), isNotEmpty);
      await close();
    }
  });

  test('a message that says it is from the future counts as today', () async {
    await open(chosen: {roomId});
    await account!.signInTo(server);
    server.push({
      'rooms': {
        'join': {
          roomId: chatOf([
            sent(text('$old ahead', sender: bob), const Duration(days: -400)),
          ]),
        },
      },
    });
    await settled();
    await close();
    now = now.add(const Duration(days: 6));
    await open();
    expect(await storage.traces(old), isNotEmpty);
    await close();
    now = now.add(const Duration(days: 2));
    await open();
    expect(await storage.traces(old), isEmpty);
  });

  test('a sweep that fails opens nothing, and the next one goes on', () async {
    await fill();
    await close();
    now = now.add(const Duration(days: 3));
    final filled = storage;
    for (final (name, table, event) in [
      ('matrix', 'box_events', 'DELETE'),
      ('matrix', 'box_rooms', 'UPDATE'),
      ('matrix', 'box_timeline_fragments', 'UPDATE'),
      ('matrix', 'box_inbound_group_session', 'UPDATE'),
      ('matrix_trust', 'kept_keys', 'INSERT'),
      ('matrix_files', 'files', 'DELETE'),
      ('matrix_files', 'pieces', 'DELETE'),
    ]) {
      storage = filled.snapshot();
      final free = await storage.jam(name, table, event: event);
      await expectLater(
        open(),
        failsWith(AccountFailure.startFailed),
        reason: '$event $table',
      );
      expect(server.called('/sync').length, greaterThan(0));
      await free();
      await open();
      expect(await storage.traces(old), isEmpty, reason: '$event $table');
      expect(await storage.traces(fresh), isNotEmpty);
      await close();
      storage.delete();
    }
    storage = filled;
  });

  test('an index that takes nothing out is emptied', () async {
    await fill();
    await close();
    now = now.add(const Duration(days: 3));
    await storage.jam('matrix_search', 'items');
    server.isOnline = false;
    await open();
    expect(await storage.traces(old), isEmpty);
    // It is filled again with what is left.
    await storage.isIndexed(account!);
    expect((await account!.search.find(SearchQuery(fresh))).hits, hasLength(3));
  });

  test('without its index the account stays shut', () async {
    await fill();
    await close();
    await expectLater(
      storage.openAccount(
        profile: const WorkplaceProfile(KeptDays.seven),
        httpClient: server,
        now: () => now,
        openSearchIndex: (_) => throw const FileSystemException('invented'),
      ),
      throwsA(isA<AccountException>()),
    );
  });

  test('what is not sent stays and is counted', () async {
    await fill();
    server.isOnline = false;
    server.goOffline();
    await account!.reaches(AccountState.offline);
    final timeline = await account!.openTimeline(roomId);
    await timeline.send('$fresh waits');
    await timeline.message('$fresh waits', Delivery.sending);
    await account!.saveDraft(quietRoom, const Draft('a draft'));
    await close();

    now = now.add(const Duration(days: 40));
    await open();
    expect(await storage.traces('$fresh waits'), isNotEmpty);
    expect(await storage.traces('$fresh 0'), isEmpty);
    expect(await storage.traces(old), isEmpty);
    // A draft goes with the days.
    expect(account!.draftOf(quietRoom), isNull);
    expect(await storage.traces('a draft'), isEmpty);
    final chats = account!.keptChats!;
    expect((await chats.unsentIn(roomId)).messages, 1);
    expect((await chats.unsentIn(quietRoom)).isEmpty, isTrue);
    await expectLater(
      chats.remove(roomId),
      failsWith(AccountFailure.unsentMessages),
    );
    expect(await storage.traces('$fresh waits'), isNotEmpty);

    // A real server tells every message to the one who sent it.
    server.overrides['/rooms/${Uri.encodeComponent(roomId)}/send/'] = (call) {
      server.pushRoom(
        timeline: [
          sent({
            ...event('m.room.encrypted', call.body),
            'event_id': r'$waited',
            'unsigned': {'transaction_id': call.path.split('/').last},
          }, Duration.zero),
        ],
      );
      return (200, {'event_id': r'$waited'});
    };
    final again = await account!.openTimeline(roomId);
    await again.message('$fresh waits', Delivery.sending);
    server.isOnline = true;
    await account!.reaches(AccountState.online);
    await again.message('$fresh waits', Delivery.sent);
    expect((await chats.unsentIn(roomId)).messages, 0);
  });

  test('a key that comes again is shortened again', () async {
    await open(chosen: {roomId});
    await account!.signInTo(server);
    final device = FakeDevice(bob, 'PHONE');
    final session = device.shareSession(server);
    final first = sent(
      session.message('$old one', sender: bob),
      const Duration(days: 5),
    );
    server.push({
      'rooms': {
        'join': {
          roomId: chatOf([first]),
        },
      },
    });
    await settled();
    await close();
    final before = await storage.rows('box_events');
    now = now.add(const Duration(days: 3));
    await open();
    await account!.reaches(AccountState.online);
    device.share(session, server);
    await settled();
    await close();
    final again = await storage.rows('box_inbound_group_session');
    // It has nothing here any more that would say how far it was used.
    await open();
    await close();
    expect(
      openedBy(
        await storage.rows('box_inbound_group_session'),
        before,
        before.keys,
        userId,
      ),
      isEmpty,
    );
    expect(again.keys, [session.id]);
  });

  test('a key that nobody writes with any more goes whole', () async {
    final keys = await fill();
    await close();
    now = now.add(const Duration(days: 8));
    await open();
    expect(await storage.traces(old), isEmpty);
    await close();
    final left = await storage.rows('box_inbound_group_session');
    expect(left, isEmpty);
    // Only that it was here, so that it does not come back whole.
    expect(await storage.traces(keys.unused), {'kept_keys': 1});
  });

  test('a key that came while the clock was ahead goes as well', () async {
    final keys = await fill();
    await close();
    await storage.inspect(
      'matrix_trust',
      (db) => db.update('kept_keys', {
        'since': now.add(const Duration(days: 90)).millisecondsSinceEpoch,
      }),
    );
    await open();
    await close();
    now = now.add(const Duration(days: 8));
    await open();
    await close();
    expect(await storage.rows('box_inbound_group_session'), isEmpty);
    expect(await storage.traces(keys.unused), {'kept_keys': 1});
  });

  test('older pages of the server end where the days do', () async {
    await open(chosen: {roomId});
    await account!.signInTo(server);
    server.push({
      'rooms': {
        'join': {
          roomId: chatOf([
            sent(text('$fresh now', sender: bob), Duration.zero),
          ]),
        },
      },
    });
    server.overrides['/rooms/${Uri.encodeComponent(roomId)}/messages'] = (_) =>
        (
          200,
          {
            'start': 'before',
            'end': 'further',
            'chunk': [
              sent(text('$fresh yesterday'), const Duration(days: 1)),
              sent(text('$old last week'), const Duration(days: 8)),
            ],
          },
        );
    await settled();
    final timeline = await account!.openTimeline(roomId);
    for (var i = 0; i < 5 && timeline.state.hasOlder; i++) {
      await timeline.loadOlder();
    }
    expect(timeline.state.hasOlder, isFalse);
    expect(await storage.traces(old), isEmpty);
    expect(await storage.traces('$fresh yesterday'), isNotEmpty);
    expect(
      server.calls.where((c) => c.path.endsWith('/messages')),
      hasLength(1),
    );
  });

  test(
    'the rows of messages keep their numbers when a file is written anew',
    () async {
      // The search and the threads go on at such a number.
      await fill();
      await close();
      await storage.inspect('matrix', (db) async {
        await db.execute('DELETE FROM box_events WHERE rowid % 3 = 0');
        Future<List<Object?>> numbers() async => [
          for (final row in await db.rawQuery(
            'SELECT rowid AS n, k FROM box_events',
          ))
            (row['n'], row['k']),
        ];
        final before = await numbers();
        expect(
          (before.last! as (Object?, Object?)).$1,
          greaterThan(before.length),
        );
        await db.execute('VACUUM');
        expect(await numbers(), before);
      });
    },
  );

  test(
    'a key at its very last number does not keep the account shut',
    () async {
      final keys = await fill();
      await close();
      await storage.inspect('matrix_trust', (db) async {
        expect(
          await db.update(
            'kept_keys',
            {'first': 0x100000000},
            where: 'session_id = ?',
            whereArgs: [keys.shared],
          ),
          1,
        );
      });
      await open();
      expect(
        (await storage.rows('box_inbound_group_session')).keys,
        isNot(contains(keys.shared)),
      );
    },
  );

  group('the bytes of all five databases', () {
    const names = [
      'matrix', 'matrix_trust', 'matrix_work', 'matrix_files', //
      'matrix_search',
    ];
    late Directory plain;
    late Map<String, Database> open;

    /// Opens a copy of each without encryption, but else as the app does.
    Future<void> copy() async {
      plain = Directory.systemTemp.createTempSync('plain-');
      open = {};
      for (final name in names) {
        final path = '${plain.path}/$name.db';
        await storage.inspect(name, (db) => writePlain(db, path));
        final db = open[name] = await databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(singleInstance: false),
        );
        await db.rawQuery('PRAGMA journal_mode = WAL');
        await db.execute('PRAGMA secure_delete = ON');
        await db.execute('PRAGMA temp_store = MEMORY');
      }
      addTearDown(() async {
        for (final db in open.values) {
          await db.close();
        }
        plain.deleteSync(recursive: true);
      });
    }

    /// The files that have [word] in their bytes, in the two ways a text can
    /// stand there, with journals and whatever else lies beside them.
    Set<String> filesWith(String word) => {
      for (final file in plain.listSync(recursive: true).whereType<File>())
        if (latin1.decode(file.readAsBytesSync()) case final bytes
            when bytes.contains(word) ||
                bytes.contains(word.split('').join(String.fromCharCode(0))))
          file.uri.pathSegments.last,
    };

    /// The same without what belongs to a journal.
    Set<String> databasesWith(String word) => {
      for (final name in filesWith(word)) name.split('.').first,
    };

    Future<(KeptSweep, WorkplaceLimits, TrustStore)> sweep() async {
      final trust = await TrustStore.open(open['matrix_trust']!);
      final limits = WorkplaceLimits(
        const WorkplaceProfile(KeptDays.seven),
        chosen: trust.keptChats,
        clock: KeptClock(trust, () => now, () => Duration.zero),
      );
      final search = MatrixSearch(
        open['matrix']!,
        (_) async => EncryptedSearchIndex.open(
          () async => open['matrix_search']!,
          () => throw StateError('the index is there'),
        ),
      );
      return (
        KeptSweep(
          open['matrix']!,
          trust,
          await WorkStore.open(open['matrix_work']!, now: () => now),
          await FileStore.open(
            open['matrix_files']!,
            budget: FileStore.smallBudget,
          ),
          search,
          limits,
        ),
        limits,
        trust,
      );
    }

    /// What names no text: IDs in the notes about keys.
    test('have nothing left that is too old', () async {
      final keys = await fill();
      await account!.saveDraft(quietRoom, const Draft('$old draft'));
      await close();
      now = now.add(const Duration(days: 8));
      final messages = [
        for (final MapEntry(key: id, value: row) in (await storage.rows(
          'box_events',
        )).entries)
          if (row['state_key'] == null) id.split('|').last,
      ];
      await copy();
      expect(databasesWith(old), {
        'matrix', 'matrix_work', 'matrix_files', 'matrix_search', //
      });
      expect(databasesWith(keys.shared), contains('matrix'));
      final (all, _, _) = await sweep();
      await all.all();
      expect(filesWith(old), isEmpty);
      for (final id in messages) {
        expect(filesWith(id), isEmpty, reason: id);
      }
      expect(databasesWith(keys.shared), {'matrix_trust'});
      // The chats are still there.
      expect(databasesWith(roomId), containsAll(['matrix', 'matrix_trust']));
    });

    test('have nothing left after the end of a session', () async {
      final keys = await fill();
      await account!.saveDraft(roomId, const Draft('$fresh draft'));
      await close();
      await copy();
      final words = [old, fresh, roomId, 'quiet:example.test', keys.shared];
      for (final word in words) {
        expect(filesWith(word), isNotEmpty, reason: word);
      }
      // That file is replaced as a whole.
      await open.remove('matrix_search')!.close();
      File('${plain.path}/matrix_search.db').deleteSync();
      // As the account does it.
      await deleteForGood(
        open['matrix']!,
        () => MatrixStore.wipe(open['matrix']!),
      );
      final trust = await TrustStore.open(open['matrix_trust']!);
      await trust.clear();
      await trust.keepOnly(chosen: const {}, known: (_) => false);
      final work = await WorkStore.open(open['matrix_work']!, now: () => now);
      await work.clearForGood();
      final files = await FileStore.open(
        open['matrix_files']!,
        budget: FileStore.smallBudget,
      );
      await files.keepOnly(const {});
      for (final word in words) {
        expect(filesWith(word), isEmpty, reason: word);
      }
    });

    test('have nothing left of a chat that is taken out', () async {
      await fill();
      const word = 'quiet:example.test';
      final files = await FileStore.open(
        await storage.open('matrix_files'),
        budget: FileStore.smallBudget,
      );
      files.accountOf = () => userId;
      await files.addWrittenChat(quietRoom);
      await files.add((
        chatId: quietRoom,
        messageId: 'any',
        part: AttachmentPart.full,
      ), Stream.value(utf8.encode('file of $word' * 20000)));
      await files.close();
      await account!.saveDraft(quietRoom, const Draft('draft for $word'));
      await account!.saveDraft(roomId, const Draft('$fresh draft'));
      await close();
      await copy();
      expect(databasesWith(word), {...names});
      final (all, limits, trust) = await sweep();
      await trust.dropChat(quietRoom);
      limits.choose({roomId});
      await all.all();
      expect(filesWith(word), isEmpty);
      expect(filesWith('$old quiet'), isEmpty);
      expect(databasesWith(fresh), {
        'matrix', 'matrix_work', 'matrix_files', 'matrix_search', //
      });
    });
  });

  test('ten thousand old messages go in less than two seconds', () async {
    await fill();
    await close();
    // As the SDK stores them, each hundred with a key of its own.
    final [message, ...] = [
      for (final row in (await storage.rows('box_events')).values)
        if ('${row['content']}'.contains('$old one')) row,
    ];
    final [session, ...] = [
      ...(await storage.rows('box_inbound_group_session')).values,
    ];
    final device = FakeDevice(bob, 'PHONE');
    final long = List.filled(12, old).join(' ');
    final texts = <String, String>{};
    final times = <String, int>{};
    await storage.inspect('matrix', (db) async {
      await db.transaction((t) async {
        final batch = t.batch();
        for (var i = 0; i < 100; i++) {
          final key = device.newSession();
          final whole = vod.InboundGroupSession.import(key.exported);
          final indexes = <String, String>{};
          for (var j = 0; j < 100; j++) {
            final body = '$long $i $j';
            final sealed = sent(
              key.message(body, sender: bob),
              Duration(days: 6, seconds: i * 100 + j),
            );
            final id = '${sealed['event_id']}';
            texts[id] = body;
            times[id] = sealed['origin_server_ts']! as int;
            indexes['key-$j'] = '$id|${sealed['origin_server_ts']}';
            batch.insert('box_events', {
              'k': '$roomId|$id',
              'v': jsonEncode({
                ...message,
                ...sealed,
                'type': 'm.room.message',
                'content': {'msgtype': 'm.text', 'body': body},
                'original_source': sealed,
              }),
            });
          }
          final content =
              jsonDecode(session['content']! as String) as Map<String, Object?>;
          batch.insert('box_inbound_group_session', {
            'k': key.id,
            'v': jsonEncode({
              ...session,
              'session_id': key.id,
              'pickle': whole.toPickleEncrypted(userId.toPickleKey()),
              'content': jsonEncode({
                ...content,
                'session_id': key.id,
                'session_key': whole.exportAtFirstKnownIndex(),
              }),
              'indexes': jsonEncode(indexes),
            }),
          });
        }
        await batch.commit(noResult: true);
        final where = ['$roomId|'];
        final row = (await t.query(
          'box_timeline_fragments',
          where: 'k = ?',
          whereArgs: where,
        )).single;
        await t.update(
          'box_timeline_fragments',
          {
            'v': jsonEncode([
              ...jsonDecode(row['v']! as String) as List,
              ...texts.keys,
            ]),
          },
          where: 'k = ?',
          whereArgs: where,
        );
      });
    });
    // The index knows them too. It would take minutes to get to them.
    final index = await storage.openIndex('matrix_search');
    final notes = [...texts.entries];
    for (var i = 0; i < notes.length; i += 500) {
      await index.apply([
        for (final MapEntry(:key, :value) in notes.skip(i).take(500))
          SearchDocument(
            place: roomId,
            item: key,
            senderId: bob,
            time: DateTime.fromMillisecondsSinceEpoch(times[key]!),
            text: value,
          ),
      ], const []);
    }
    await index.close();
    await storage.inspect('matrix', (db) => db.delete('search_changes'));
    final filled = await storage.traces(old);
    expect(filled['box_events'], greaterThan(10000));
    expect(filled['texts_content'], greaterThanOrEqualTo(10000));

    final quick = Stopwatch()..start();
    await open();
    final usual = quick.elapsedMilliseconds;
    await close();
    now = now.add(const Duration(days: 3));
    final watch = Stopwatch()..start();
    await open();
    final took = watch.elapsedMilliseconds;
    expect(await storage.traces(old), isEmpty);
    await close();
    expect(
      await storage.rows('box_inbound_group_session'),
      hasLength(lessThan(200)),
    );
    // ignore: avoid_print
    print('10,000 messages in $took ms, a start without any: $usual ms');
    // Two seconds on a computer with nothing else to do. A busy one is slower
    // at every start, so the usual one is the measure there.
    expect(took, lessThan(max(2000, 12 * usual)));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
