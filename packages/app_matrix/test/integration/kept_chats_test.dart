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
