// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/chosen_chats.dart';
import '../support/homeserver.dart';
import '../support/storage.dart';
import '../support/world.dart';

void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  test('the server tells little about chats that were not chosen', () async {
    final world = await World.create();
    Future<Map<String, Set<String>>> told(
      Filter? filter, [
      String? since,
    ]) async => placesOf(
      jsonDecode(await world.sync(filter?.toJson(), since: since)),
      world.others,
    );
    const invitations = {
      '/rooms/invite/*': {'room host'},
      '/rooms/invite/*/invite_state/events/sender': {'person host'},
      '/rooms/invite/*/invite_state/events/state_key': {'person host'},
      '/rooms/invite/*/invite_state/events/content/name': {'name host'},
      '/rooms/invite/*/invite_state/events/content/topic': {'about host'},
      '/rooms/invite/*/invite_state/events/content/url': {'about host'},
      '/rooms/invite/*/invite_state/events/content/displayname': {'face host'},
      '/rooms/invite/*/invite_state/events/content/avatar_url': {'face host'},
    };
    const requests = {
      '/rooms/knock/*': {'room owner'},
      '/rooms/knock/*/knock_state/events/sender': {'person owner'},
      '/rooms/knock/*/knock_state/events/content/name': {'name owner'},
      '/rooms/knock/*/knock_state/events/content/topic': {'about owner'},
      '/rooms/knock/*/knock_state/events/content/url': {'about owner'},
    };
    // A chosen chat says to which space it belongs, and who may join.
    const spaces = {
      '/rooms/join/*/state/events/state_key': {'room space'},
      '/rooms/join/*/state/events/content/allow/room_id': {'room space'},
    };
    const lists = {
      '/account_data/events/content/*': {'person direct', 'room direct'},
      '/account_data/events/content/global/room/rule_id': {'room group'},
    };
    const devices = {
      '/to_device/events/sender': {'person group', 'person direct'},
    };

    // The control finds each of them.
    final all = await told(null);
    expect(
      {for (final names in all.values) ...names},
      // Left before the first request.
      {...world.others.keys}
        ..removeAll({'person gone', 'room gone', 'name gone'})
        ..removeAll({'person late', 'face late', 'name direct'}),
    );

    expect(await told(chosenFilter([world.chosen], isFirst: true)), {
      ...invitations,
      ...requests,
      ...spaces,
      ...lists,
      ...devices,
    });
    // Members that come late bring a summary of every chat without a name, and
    // with it who is there.
    expect(
      await told(
        chosenFilter([world.chosen], isFirst: true, loadsMembersLate: true),
      ),
      {
        ...invitations,
        ...requests,
        ...spaces,
        ...lists,
        ...devices,
        '/rooms/join/*': {'room direct'},
        '/rooms/join/*/summary/m.heroes': {'person direct'},
        '/rooms/join/*/state/events/sender': {'person direct'},
        '/rooms/join/*/state/events/state_key': {'person direct', 'room space'},
        '/rooms/join/*/state/events/content/displayname': {'face direct'},
        '/rooms/join/*/state/events/content/avatar_url': {'face direct'},
      },
    );
    // As long as none is chosen.
    expect(await told(chosenFilter([], isFirst: true)), {...lists, ...devices});

    final since = nextBatch(await world.sync(null));
    await world.goOn();
    final later = await told(null, since);
    expect(
      later.keys,
      containsAll(['/rooms/join/*', '/rooms/leave/*', '/rooms/invite/*']),
    );
    final left = {
      ...invitations,
      ...devices,
      '/rooms/invite/*': {'room host again'},
      // People, also with chats that were not chosen.
      '/device_lists/changed': {'person late'},
      '/device_lists/left': {'person direct'},
    };
    for (final late in [false, true]) {
      final filter = chosenFilter([world.chosen], loadsMembersLate: late);
      expect(await told(filter, since), left);
    }
    // Here the invitation comes, although it did not in the first answer.
    expect(await told(chosenFilter([]), since), left);

    // A chosen chat that is left elsewhere is said to be.
    await world.me.call('POST', '/rooms/${path(world.chosen)}/leave', {});
    final answer = await world.sync(
      chosenFilter([world.chosen]).toJson(),
      since: since,
    );
    final rooms = (jsonDecode(answer) as Map)['rooms']! as Map;
    expect(rooms['leave'], {world.chosen: anything});
  });

  test('a chat that is added later is complete in the right order', () async {
    final world = await World.create();
    final added = world.rooms['group']!;
    final group = world.people['group']!;
    final old = chosenFilter([world.chosen]).toJson();
    final both = chosenFilter([world.chosen, added]).toJson();
    final alone = chosenFilter([added]).toJson();
    final since = nextBatch(await world.sync(old));
    final early = await world.sync(alone);

    // Somebody writes while the answer to the old filter is still awaited.
    final running = world.sync(old, since: since, timeout: 30000);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await group.send(added, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'between',
    });
    await world.people['friend']!.send(world.chosen, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'wakes the line',
    });
    final answer = await running;
    expect(answer, contains('wakes the line'));
    final after = await world.sync(both, since: nextBatch(answer));
    // Whoever has fetched the chat before that never hears of it.
    for (final told in [early, answer, after]) {
      expect(told, isNot(contains('between')));
    }
    expect(await world.sync(alone), contains('between'));
    // So does whoever takes the old place again.
    expect(await world.sync(both, since: since), contains('between'));

    // The server gives the same answer to the same question for two minutes.
    await group.send(added, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'a moment ago',
    });
    expect(await world.sync(alone), contains('a moment ago'));
    final json = jsonEncode(alone);
    Future<String> plainly() => world.sync(json, isRepeatable: true);
    expect(await plainly(), contains('a moment ago'));
    await group.send(added, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'just now',
    });
    expect(await plainly(), isNot(contains('just now')));
    expect(await world.sync(alone), contains('just now'));

    // Keys that come in this answer come again in the next ordinary one.
    final place = nextBatch(await world.sync(both));
    await world.talk('group', 'key');
    expect(await world.sync(alone), contains('m.room.encrypted'));
    expect(
      await world.sync(both, since: place),
      contains('"type":"m.room.encrypted","sender":"${group.id}"'),
    );
  });

  test('a long list of chats does not fit into an address', () async {
    final world = await World.create();
    final many = [
      world.chosen,
      for (var i = 0; i < 1000; i++) '!${'$i'.padLeft(43, 'a')}',
    ];
    final filter = chosenFilter(many).toJson();
    await expectLater(world.sync(filter), throwsA(anything));
    final stored = await world.me.call(
      'POST',
      '/user/${path(world.me.id)}/filter',
      filter,
    );
    expect(await world.sync(stored['filter_id']), contains('wanted'));
  });

  for (final late in [false, true]) {
    test('the app with this barrier alone, members late: $late', () async {
      final world = await World.create();
      final pair = world.rooms['pair']!;
      final line = ChosenLine({world.chosen, pair}, loadsMembersLate: late);
      final storage = await Storage.temporary();
      addTearDown(storage.delete);
      final account = await storage.openAccount(httpClient: line);
      addTearDown(account.close);
      await account.signInAs(world.me.name);
      await account.reaches(AccountState.online);
      await world.goOn();
      // Somebody writes with an app in a chat that was not chosen, so its key
      // comes here.
      final group = world.rooms['group']!;
      final writer = await otherDevice(world.people['group']!.name);
      addTearDown(writer.dispose);
      final there = await eventually(
        'the chat there',
        () async => writer.getRoomById(RoomId(group)),
      );
      await eventually(
        'this device there',
        () async => writer
            .userDeviceKeys[UserId(world.me.id)]
            ?.deviceKeys[account.sdkClient!.deviceID],
      );
      await there.sendTextEvent('real');
      final key = writer.encryption!.keyManager
          .getOutboundGroupSession(RoomId(group))!
          .outboundGroupSession!
          .sessionId;
      final stored = await eventually(
        'the key',
        () => account.sdkClient!.database.getInboundGroupSession(
          RoomId(group),
          key,
        ),
      );
      // It is whole and opens everything written there.
      expect((jsonDecode(stored.content) as Map)['session_key'], isA<String>());
      await eventually(
        'the later message',
        () async => line.answers.any((a) => a.body.contains('wanted later'))
            ? true
            : null,
      );
      await Future<void>.delayed(const Duration(seconds: 2));
      final unnamed = account.chats.singleWhere((c) => c.id == pair);
      // Without the summary nobody says who gives a chat its name.
      expect(unnamed.people, late ? [world.people['pair']!.name] : isEmpty);
      expect(
        [for (final chat in account.chats) chat.id],
        unorderedEquals([
          world.chosen,
          pair,
          // The app would even show it.
          if (late) world.rooms['direct'],
        ]),
      );
      // That one was taken back or accepted elsewhere is not said.
      expect(
        [
          for (final room in account.sdkClient!.rooms)
            if (room.membership == Membership.invite) '${room.id}',
        ],
        unorderedEquals([
          world.rooms['host'],
          world.rooms['late'],
          world.others['room host again'],
        ]),
      );
      final left = <String, Set<String>>{};
      final copy = storage.snapshot();
      addTearDown(copy.delete);
      for (final name in [
        'matrix',
        'matrix_trust',
        'matrix_work',
        'matrix_files',
        'matrix_search',
      ]) {
        await copy.inspect(name, (db) async {
          final tables = await db.query(
            'sqlite_master',
            where: "type = 'table'",
          );
          for (final table in tables) {
            for (final row in await db.query(table['name']! as String)) {
              final text = row.values.join(' ');
              world.others.forEach((other, mark) {
                if (text.contains(mark)) {
                  (left['${table['name']}'] ??= {}).add(other);
                }
              });
            }
          }
        });
      }
      // What the second barrier has to keep out.
      const hosts = {'room host', 'room host again', 'room late'};
      const people = {'person host', 'person late'};
      const abouts = {'about host', 'about late'};
      expect(left, {
        'box_account_data': {'person direct', 'room direct', 'room group'},
        'box_rooms': {
          ...hosts,
          if (late) ...{'person direct', 'room direct'},
        },
        'box_preload_room_states': {
          ...hosts,
          ...people,
          ...abouts,
          'name host',
          'name late',
          'room space',
        },
        'box_non_preload_room_states': {
          ...hosts,
          ...people,
          ...abouts,
          'room space',
        },
        'box_room_members': {
          ...hosts,
          ...people,
          'face host',
          'face late',
          if (late) ...{'person direct', 'face direct', 'room direct'},
        },
        // A whole key, also for a chat that the SDK does not know.
        'box_inbound_group_session': {'room group'},
        'box_inbound_group_sessions_upload_queue': {'room group'},
        'box_seen_device_ids': {'person group'},
        'box_device_keys_list': {'person late', 'person group'},
        'asked_chats': {'room owner', 'name owner'},
      });

      final added = world.rooms['group']!;
      final client = account.sdkClient! as MatrixClient;
      line.chats = {...line.chats, added};
      await world.people['friend']!.send(world.chosen, 'm.room.message', {
        'msgtype': 'm.text',
        'body': 'wakes the line',
      });
      // From here on nothing in the chat is missed.
      await eventually(
        'the new filter',
        () async => line.isAsking({added}) ? true : null,
      );
      final page = await client.ask(
        'v3/sync',
        query: {
          'timeout': '0',
          'filter': jsonEncode(
            chosenFilter([added], loadsMembersLate: late).toJson(),
          ),
        },
      );
      final update = JoinedRoomUpdate.fromJson(
        ((page['rooms']! as Map)['join'] as Map)[added] as Map<String, Object?>,
      );
      await client.store.transaction(
        () => client.handleSync(
          SyncUpdate(
            nextBatch: '',
            rooms: RoomsUpdate(join: {added: update}),
          ),
        ),
      );
      final chat = await eventually(
        'the chat',
        () async => account.chats.where((c) => c.id == added).firstOrNull,
      );
      expect(chat.name, 'name-of-group');
      await world.talk('group', 'at last');
      final timeline = await account.openTimeline(added);
      String textOf(Message m) => (m.content as TextContent).text;
      final state = await timeline.shows(
        (s) => s.messages.any((m) => textOf(m).endsWith('at last')),
      );
      expect(
        [for (final m in state.messages) textOf(m).split(' ').last],
        ['last', 'real', 'later', 'first'],
      );
      final members = await client.store.getUsers(
        client.getRoomById(RoomId(added))!,
      );
      expect(
        {for (final member in members) member.id},
        {world.me.id, world.people['group']!.id},
      );
    });
  }
}
