// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:io' show HttpDate;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/kept_vault.dart';
import '../support/meddler.dart';
import '../support/storage.dart';
import '../support/world.dart';

/// Choosing chats and the days against a real server, with the code of the app:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  late World world;
  late Storage storage;
  late MatrixAccount work;
  late DateTime Function() now;

  Future<void> open([
    KeptDays days = KeptDays.seven,
    http.Client? client,
  ]) async {
    work = await storage.openAccount(
      httpClient: client,
      profile: WorkplaceProfile(days),
      now: () => now(),
    );
  }

  setUp(() async {
    world = await World.create();
    storage = await Storage.temporary();
    now = DateTime.now;
    await open();
    addTearDown(() async {
      await work.close();
      storage.delete();
    });
    await work.signInAs(world.me.name);
    await work.reaches(AccountState.online);
  });

  /// Somebody writes [text] with an app, encrypted for this device.
  Future<Client> writer(String name) async {
    final other = await otherDevice(world.people[name]!.name);
    addTearDown(other.dispose);
    await eventually(
      'this device there',
      () async => other
          .userDeviceKeys[UserId(world.me.id)]
          ?.deviceKeys[work.sdkClient!.deviceID],
    );
    return other;
  }

  Future<void> reads(String chat, String text) async {
    final timeline = await work.openTimeline(chat);
    await timeline.message(text);
    await timeline.close();
  }

  test('chats are chosen, added and taken out', () async {
    final kept = work.keptChats!;
    final group = world.rooms['group']!;
    expect(kept.chosen, isEmpty);
    expect(work.chats, isEmpty);

    final names = await kept.available();
    expect(
      {for (final chat in names) chat.id},
      containsAll([
        world.chosen,
        group,
        world.rooms['direct'],
        world.rooms['pair'],
      ]),
    );
    expect(
      {for (final chat in names) chat.id},
      isNot(contains(world.rooms['space'])),
      reason: 'a space is no chat',
    );
    // Asking for the names stores none of them.
    for (final chat in [world.chosen, group]) {
      expect(await storage.traces(chat), isEmpty);
    }

    await kept.add(world.chosen);
    await kept.add(group);
    expect(work.chats.map((c) => c.id), unorderedEquals([world.chosen, group]));
    final there = await writer('group');
    await inside(there, RoomId(group));
    await there.getRoomById(RoomId(group))!.sendTextEvent('marmot');
    await reads(group, 'marmot');
    await storage.isIndexed(work);
    final traces = await storage.traces(group);
    expect(
      traces.keys,
      containsAll(['box_events', 'box_inbound_group_session', 'kept_chats']),
    );
    expect(await storage.traces('marmot'), isNotEmpty);

    // Somebody writes while it is taken out.
    final writing = there.getRoomById(RoomId(group))!.sendTextEvent('marmot 2');
    await kept.remove(group);
    expect(await storage.traces('marmot'), isEmpty);
    expect(await storage.traces(group), isEmpty);
    await writing;
    await there.getRoomById(RoomId(group))!.sendTextEvent('marmot 3');
    // The line goes on, so the server had the time to say it.
    final friend = await writer('friend');
    await inside(friend, RoomId(world.chosen));
    await friend.getRoomById(RoomId(world.chosen))!.sendTextEvent('badger');
    await reads(world.chosen, 'badger');
    expect(await storage.traces('marmot'), isEmpty);
    expect(await storage.traces(group), isEmpty);
    // The user is still in it.
    expect({
      for (final chat in await kept.available()) chat.id,
    }, contains(group));

    // It can come back, and what is written from then on can be read.
    await kept.add(group);
    await there.getRoomById(RoomId(group))!.sendTextEvent('marmot back');
    await reads(group, 'marmot back');
  });

  test('a chat that is created there is chosen', () async {
    final id = await work.createChat([
      world.people['friend']!.id,
    ], name: 'Invented');
    expect(work.keptChats!.chosen, {id});
    await eventually(
      'the chat',
      () async => work.chats.where((c) => c.id == id).firstOrNull,
    );
    expect(work.chats.single.isEncrypted, isTrue);
  });

  test('old messages go, and the account goes on', () async {
    final kept = work.keptChats!;
    await kept.add(world.chosen);
    final friend = await writer('friend');
    await inside(friend, RoomId(world.chosen));
    final there = friend.getRoomById(RoomId(world.chosen))!;
    final old = await there.sendTextEvent('marmot');
    await reads(world.chosen, 'marmot');
    await storage.isIndexed(work);
    final before = await storage.rows('box_events');
    final oldRow = before.keys.singleWhere((k) => k.endsWith(old!));
    final key = await storage.rows('box_inbound_group_session');
    // The control: now this device can open it.
    expect(openedBy(key, before, [oldRow], world.me.id), {oldRow});
    expect(await storage.traces('marmot'), isNotEmpty);

    // A clock that is ahead alone takes nothing: the server knows better.
    DateTime later() => DateTime.now().add(const Duration(days: 2));
    await work.close();
    now = later;
    await open(KeptDays.one);
    expect(await storage.traces('marmot'), isNotEmpty);

    // Two days pass for the server too, so few that others still write with
    // the same key.
    await work.close();
    final server = _LaterServer(later);
    await open(KeptDays.one, server);
    expect(server.wasAsked, isTrue);
    expect(await storage.traces('marmot'), isEmpty);
    final left = await storage.rows('box_inbound_group_session');
    expect(openedBy(left, before, [oldRow], world.me.id), isEmpty);
    expect(work.keptChats!.chosen, {world.chosen});

    // Somebody writes with the same key, and it opens.
    await work.reaches(AccountState.online);
    await there.sendTextEvent('badger');
    await reads(world.chosen, 'badger');
    expect(work.chats.map((c) => c.id), [world.chosen]);
  });

  test('old messages go, and everything that hangs on them goes on', () async {
    final line = Meddler();
    final aged = _Aged();
    line.change = aged.change;
    await work.close();
    await open(KeptDays.seven, line);
    final kept = work.keptChats!;
    final quiet = world.rooms['pair']!;
    await kept.add(world.chosen);
    await kept.add(quiet);
    final friend = await writer('friend');
    final pair = await writer('pair');
    await inside(friend, RoomId(world.chosen));
    await inside(pair, RoomId(quiet));
    final there = friend.getRoomById(RoomId(world.chosen))!;
    final inQuiet = pair.getRoomById(RoomId(quiet))!;

    Future<List<String>> shown(String chat) async {
      final timeline = await work.openTimeline(chat);
      for (var i = 0; i < 50 && timeline.state.hasOlder; i++) {
        await timeline.loadOlder();
      }
      expect(timeline.state.hasOlder, isFalse);
      final texts = [
        for (final message in timeline.state.messages.reversed)
          if (message.content case TextContent(:final text)) text,
      ];
      await timeline.close();
      return texts;
    }

    Future<void> isHere(String chat, String? id) => eventually(
      'the message here',
      () async =>
          (await storage.rows('box_events')).keys.any((k) => k == '$chat|$id')
          ? true
          : null,
    );

    // Old ones, with everything that hangs on a message.
    final old = <String>[];
    for (var i = 0; i < 12; i++) {
      old.add((await there.sendTextEvent('marmot $i'))!);
    }
    await there.sendTextEvent('marmot changed', editEventId: EventId(old[1]));
    await there.sendReaction(EventId(old[0]), 'x');
    await friend.redactEvent(there.id, EventId(old[2]), 'redact');
    final mine = await work.openTimeline(world.chosen);
    await mine.send('marmot of my own');
    await mine.message('marmot of my own', Delivery.sent);
    await mine.close();
    final last = await inQuiet.sendTextEvent('marmot in the quiet chat');
    await isHere(quiet, last);
    final reply = await there.sendTextEvent('marmot at last');
    await isHere(world.chosen, reply);
    expect(await shown(quiet), contains('marmot in the quiet chat'));
    expect(await shown(world.chosen), contains('marmot changed'));
    // The limit stands before anything new is sent, or a sync could bring that
    // while everything is still made older.
    final event = await eventually(
      'its time',
      () async => await there.getEventById(EventId(reply!)),
    );
    aged.end = event.originServerTs.add(const Duration(milliseconds: 1));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final fresh = await there.sendTextEvent('badger 0');
    // New ones about old ones, and with the same keys.
    final late = await there.sendTextEvent(
      'badger changed late',
      editEventId: EventId(old[3]),
    );
    await there.sendReaction(EventId(old[4]), 'y');
    final newest = await there.sendTextEvent('badger 1');
    await isHere(world.chosen, fresh);
    await isHere(world.chosen, late);
    await isHere(world.chosen, newest);
    // Written here and never sent.
    line.answer = (request) =>
        request.path.contains('/send/') ? (502, <String, Object?>{}) : null;
    final writing = await work.openTimeline(quiet);
    await writing.send('still to be sent');
    await writing.message('still to be sent', Delivery.sending);
    await writing.close();
    await storage.isIndexed(work);
    await work.close();
    line.answer = null;
    expect(
      (await storage.traces('marmot')).keys,
      containsAll(['box_events', 'texts_content']),
    );
    final before = await storage.rows('box_events');
    final keys = await storage.rows('box_inbound_group_session');
    final limit = aged.end.millisecondsSinceEpoch;
    final gone = {
      for (final MapEntry(:key, :value) in before.entries)
        if ((value['origin_server_ts']! as int) < limit && key.contains(r'|$'))
          key,
    };
    expect(gone, isNot(contains('${world.chosen}|$fresh')));
    expect(
      openedBy(keys, before, gone, world.me.id),
      hasLength(greaterThan(12)),
    );

    // So much happens meanwhile that the next answer leaves a gap, and there is
    // no message in it. The SDK then asks for the newest by itself.
    for (var i = 0; i < 15; i++) {
      await world.people['pair']!.call(
        'PUT',
        '/rooms/${path(quiet)}/state/org.example.note/$i',
        {'number': i},
      );
    }

    // What the SDK complains about from here on.
    final faults = <String>[];
    void listen() {
      final client = work.sdkClient!;
      client.onEncryptionError.stream.listen((e) => faults.add('$e'));
      client.onSyncStatus.stream
          .where((status) => status.status == SyncStatus.error)
          .listen((status) => faults.add('${status.error?.exception}'));
    }

    await open(KeptDays.one, line);
    listen();
    expect(await storage.traces('marmot'), isEmpty);
    final left = await storage.rows('box_inbound_group_session');
    expect(openedBy(left, before, gone, world.me.id), isEmpty);
    await work.reaches(AccountState.online);

    // Everybody goes on, also with the keys of before.
    final again = await inQuiet.sendTextEvent('badger with the old key');
    await isHere(quiet, again);
    await reads(quiet, 'badger with the old key');
    for (final (chat, room) in [(world.chosen, there), (quiet, inQuiet)]) {
      final timeline = await work.openTimeline(chat);
      await timeline.send('badger sent');
      final sent = await timeline.message('badger sent', Delivery.sent);
      await timeline.close();
      // It is there, and with a key that this device did not have before. Who
      // gets that key is another matter: devices without a sign get none.
      final arrived = (await room.getEventById(EventId(sent.id)))!;
      final session = (arrived.originalSource ?? arrived).content['session_id'];
      expect(session, isA<String>());
      expect(keys.keys, isNot(contains(session)));
    }
    // What waited went out, and older pages end where the days do.
    expect(
      await shown(quiet),
      unorderedEquals([
        'still to be sent',
        'badger with the old key',
        'badger sent',
      ]),
    );
    final now = await shown(world.chosen);
    expect(now, containsAllInOrder(['badger 0', 'badger 1', 'badger sent']));
    expect(now.where((text) => text.contains('marmot')), isEmpty);
    await storage.isIndexed(work);
    expect(await storage.traces('marmot'), isEmpty);

    // And after another start.
    await work.close();
    await open(KeptDays.one, line);
    listen();
    await work.reaches(AccountState.online);
    expect(await shown(world.chosen), now);
    expect(await storage.traces('marmot'), isEmpty);
    expect(faults, isEmpty);

    // The control: only the limit keeps them out. The server has them all, and
    // a device that takes the chat anew with more days gets them.
    await work.close();
    final other = await Storage.temporary();
    addTearDown(other.delete);
    final personal = await other.openAccount(httpClient: line);
    addTearDown(personal.close);
    await personal.signInAs(world.me.name);
    await personal.reaches(AccountState.online);
    final timeline = await personal.openTimeline(world.chosen);
    for (var i = 0; i < 50 && timeline.state.hasOlder; i++) {
      await timeline.loadOlder();
    }
    expect(
      timeline.state.messages.map((message) => message.id),
      contains(old.first),
    );
  });
}

/// Makes everything that was sent before [end] two days older, in every answer
/// of the server.
final class _Aged {
  DateTime end = DateTime.utc(2100);

  Object? change(Passing request, Object? json) => switch (json) {
    final List<Object?> list => [for (final one in list) change(request, one)],
    final Map<String, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries)
        key: key == 'origin_server_ts' && value is int
            ? value < end.millisecondsSinceEpoch
                  ? value - const Duration(days: 2).inMilliseconds
                  : value
            : change(request, value),
    },
    _ => json,
  };
}

/// The server, which names another time when it is asked for its versions.
final class _LaterServer extends http.BaseClient {
  _LaterServer(this._time);

  final DateTime Function() _time;
  final _line = http.Client();
  var wasAsked = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final answer = await _line.send(request);
    if (!request.url.path.endsWith('/versions')) return answer;
    wasAsked = true;
    return http.StreamedResponse(
      answer.stream,
      answer.statusCode,
      headers: {...answer.headers, 'date': HttpDate.format(_time())},
    );
  }

  @override
  void close() => _line.close();
}
