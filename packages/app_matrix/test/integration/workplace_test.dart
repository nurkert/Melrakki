// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/disk_search.dart';
import '../support/homeserver.dart';
import '../support/kept_vault.dart';
import '../support/matchers.dart';
import '../support/storage.dart';
import '../support/world.dart';

const _workplace = WorkplaceProfile(KeptDays.seven);

/// A workplace device against a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  Future<(MatrixAccount, Storage)> signIn(
    String user, {
    DeviceProfile profile = _workplace,
    Set<String> chosen = const {},
  }) async {
    // Without encryption, so that the bytes of the files can be looked at.
    final storage = await Storage.temporary(isPlain: true);
    addTearDown(storage.delete);
    final account = await storage.openAccount(
      profile: profile,
      chosenChats: chosen,
    );
    addTearDown(account.close);
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    return (account, storage);
  }

  /// What is stored of each of [marks], by table.
  Future<Map<String, Set<String>>> left(
    Storage storage,
    Map<String, String> marks,
  ) async {
    final copy = storage.snapshot();
    try {
      final result = <String, Set<String>>{};
      for (final line in (await copy.dump()).split('\n')) {
        marks.forEach((name, mark) {
          if (line.contains(mark)) {
            (result[line.split(' ').first] ??= {}).add(name);
          }
        });
      }
      return result;
    } finally {
      copy.delete();
    }
  }

  /// Where the bytes of the files have one of [marks].
  Map<String, Set<String>> inBytes(
    Storage storage,
    Map<String, String> marks,
  ) => findOnDisk(storage.directory, [
    for (final MapEntry(key: name, value: mark) in marks.entries)
      Mark(name, mark),
  ]);

  test('it keeps the chosen chats and nothing else', () async {
    final world = await World.create();
    final pair = world.rooms['pair']!;
    final (work, onWork) = await signIn(
      world.me.name,
      chosen: {world.chosen, pair},
    );
    final (own, onOwn) = await signIn(
      world.me.name,
      profile: const PersonalProfile(),
    );
    await world.goOn();

    // Two people write with an app, so that their keys come here.
    Future<String> write(String name, String chat) async {
      final writer = await otherDevice(world.people[name]!.name);
      addTearDown(writer.dispose);
      final id = RoomId(chat);
      await inside(writer, id);
      for (final account in [work, own]) {
        await eventually(
          'the devices there',
          () async => writer
              .userDeviceKeys[UserId(world.me.id)]
              ?.deviceKeys[account.sdkClient!.deviceID],
        );
      }
      await writer.getRoomById(id)!.sendTextEvent('really $name');
      return writer.encryption!.keyManager
          .getOutboundGroupSession(id)!
          .outboundGroupSession!
          .sessionId;
    }

    final unwanted = await write('group', world.rooms['group']!);
    await write('friend', world.chosen);
    final marks = {...world.others, 'key': unwanted};

    // The control has everything, with the key.
    await eventually(
      'the control',
      () async => (await left(onOwn, marks))['box_inbound_group_session'],
    );
    final all = await left(onOwn, marks);
    expect(
      {for (final names in all.values) ...names},
      containsAll([
        'room group',
        'person group',
        'name group',
        'room late',
        'room host again',
        'foreign data',
        'key',
      ]),
    );
    expect(own.directory.entries.invitations, isNotEmpty);

    final timeline = await work.openTimeline(world.chosen);
    await timeline.message('really friend');
    await timeline.message('wanted later');
    expect([
      for (final chat in work.chats) chat.id,
    ], unorderedEquals([world.chosen, pair]));
    // Its name comes from the person in it.
    expect(work.chats.singleWhere((c) => c.id == pair).people, [
      world.people['pair']!.name,
    ]);
    expect(work.directory.entries.invitations, isEmpty);
    expect(work.directory.entries.requests, isEmpty);
    // The space that a chosen chat belongs to waits for a decision.
    const space = {
      'box_preload_room_states': {'room space'},
      'box_non_preload_room_states': {'room space'},
    };
    expect(await left(onWork, marks), space);
    // Nor anywhere in the pages and journals, in whatever spelling. The control
    // is the same search for all that its tables have.
    final others = {...marks}..remove('room space');
    expect(inBytes(onWork, others), isEmpty);
    expect(
      inBytes(onOwn, marks).keys,
      containsAll({for (final names in all.values) ...names}),
    );
    expect(
      await onWork.inspect(
        'matrix',
        (db) => db.query('box_inbound_group_session'),
      ),
      hasLength(1),
    );

    // The names of the people are there after the next start as well.
    await work.close();
    final again = await onWork.openAccount(
      profile: _workplace,
      chosenChats: {world.chosen, pair},
    );
    addTearDown(again.close);
    await again.reaches(AccountState.online);
    expect(again.chats, hasLength(2));
    final limits = (again.sdkClient! as MatrixClient).limits!;
    expect(limits.knows(world.people['friend']!.id), isTrue);
    expect(limits.knows(world.people['group']!.id), isFalse);
    expect(await left(onWork, marks), space);
    expect(inBytes(onWork, others), isEmpty);

    final chosen = {
      'chat': world.chosen,
      'pair': pair,
      'text': 'wanted',
      'friend': world.people['friend']!.id,
      'pair person': world.people['pair']!.id,
    };
    expect(inBytes(onWork, chosen).keys, containsAll(chosen.keys));
    // One goes, then the user ends all sessions from another device.
    await again.keptChats!.remove(pair);
    final gone = {'pair': pair, 'pair person': world.people['pair']!.id};
    expect(inBytes(onWork, {...others, ...gone}), isEmpty);
    final token = again.sdkClient!.accessToken!;
    expect(inBytes(onWork, {'token': token}), isNotEmpty);
    await world.me.call('POST', '/logout/all', {});
    await again.reaches(AccountState.ended);
    expect(
      inBytes(onWork, {...marks, ...chosen, 'me': world.me.id, 'token': token}),
      isEmpty,
    );
  });

  test('a comparison confirms it and brings no secret', () async {
    final name = await register('alice');
    final (alice, own) = await signIn(name, profile: const PersonalProfile());
    await alice.createIdentity();
    final asked = <String>[];
    alice.sdkClient!.onToDeviceEvent.stream.listen((e) => asked.add(e.type));

    final (work, storage) = await signIn(name);
    await work.ownIdentity.shows(
      (s) => s.state == IdentityState.unconfirmed && s.hasOtherDevices,
    );
    final request = alice.ownIdentity.requests.first;
    final started = await work.ownIdentity.compareDevice();
    final there = await request;
    await there.accept();
    await started.reaches(ComparisonState.comparing);
    await there.reaches(ComparisonState.comparing);
    await started.answer(isSame: true);
    await there.answer(isSame: true);
    await started.reaches(ComparisonState.confirmed);
    await there.reaches(ComparisonState.confirmed);
    // The worst answer: this one is mine.
    await there.setOwner(isMine: true);

    final status = await work.ownIdentity.shows(
      (s) => s.state == IdentityState.confirmed,
    );
    expect(status.hasSecrets, isFalse);
    expect(status.lacksSecrets, isFalse);
    expect(status.lacksRecovery, isFalse);
    // As long as a device of the user goes on asking.
    await Future<void>.delayed(const Duration(seconds: 16));
    expect(asked, contains(startsWith('m.key.verification.')));
    expect(asked, isNot(contains(EventTypes.SecretRequest)));

    // It does not take one either that comes unasked, from this device.
    final arrived = work.sdkClient!.onToDeviceEvent.stream.firstWhere(
      (e) => e.type == EventTypes.SecretSend,
    );
    final sender = alice.sdkClient!;
    await sender.sendToDeviceEncrypted(
      [
        sender.userDeviceKeys[sender.userID]!.deviceKeys[work
            .sdkClient!
            .deviceID]!,
      ],
      EventTypes.SecretSend,
      {'request_id': 'never asked', 'secret': 'invented-secret'},
    );
    await arrived.timeout(const Duration(seconds: 30));
    expect(await left(storage, {'it': 'invented-secret'}), isEmpty);
    expect(
      await storage.inspect('matrix', (db) => db.query('box_ssss_cache')),
      isEmpty,
    );
    // The real ones, in whatever spelling. The device where they are has them.
    final secrets = [
      for (final MapEntry(:key, :value) in (await own.rows(
        'box_ssss_cache',
      )).entries)
        Mark.bytes(
          key,
          base64Decode(base64.normalize(value['content']! as String)),
        ),
    ];
    expect(secrets.length, greaterThan(2));
    expect(missedOnDisk(own.directory, secrets), isEmpty);
    expect(findOnDisk(storage.directory, secrets), isEmpty);
    final data = await storage.inspect(
      'matrix',
      (db) => db.query('box_account_data', columns: ['k']),
    );
    expect([
      for (final row in data) row['k'],
    ], isNot(contains(startsWith('m.cross'))));
    await expectLater(
      work.ownIdentity.compareDevice(),
      failsWith(AccountFailure.wrongState),
    );
    // Nobody waits for a backup that never comes.
    await work.signOut();
  });
}
