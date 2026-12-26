// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/workplace.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:vodozemac/vodozemac.dart' show PkSigning;

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/kept_tables.dart';
import 'support/kept_vault.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

/// Stands in everything that a workplace device may not keep.
const mark = 'unwanted';
const otherRoom = '!$mark:example.test';
const stranger = '@$mark:example.test';
const bob = '@bob:example.test';

const workplace = WorkplaceProfile(KeptDays.seven);

/// Parts of an answer to a sync, as the SDK has them. A new one has to be
/// looked at in [WorkplaceLimits.cut] and is added here afterwards.
const syncParts = {
  'SyncUpdate': {
    'nextBatch',
    'rooms',
    'presence', // never kept
    'accountData',
    'toDevice',
    'deviceLists',
    'deviceOneTimeKeysCount',
    'deviceUnusedFallbackKeyTypes',
  },
  'RoomsUpdate': {'join', 'leave', 'invite', 'knock'}, // the last two never
  'JoinedRoomUpdate': {
    'summary',
    'state',
    'timeline',
    'ephemeral',
    'accountData',
    'unreadNotifications',
  },
  'LeftRoomUpdate': {'state', 'timeline', 'accountData'},
  'TimelineUpdate': {'events', 'limited', 'prevBatch'},
  'UnreadNotificationCounts': {'highlightCount', 'notificationCount'},
  'DeviceListsUpdate': {'changed', 'left'},
};

/// The functions of the SDK's store that write something. The store has to
/// refuse in the first ones what does not belong to a workplace device.
const refusing = {
  'storeRoomUpdate',
  'storeEventUpdate',
  'storeUserProfile',
  'storeAccountData',
  'storeRoomAccountData',
  'storeInboundGroupSession',
  'storeOutboundGroupSession',
  'setLastSentMessageUserDeviceKey',
  'insertIntoToDeviceQueue',
  'storeSSSSCache',
  'markInboundGroupSessionsAsNeedingUpload',
  'addSeenDeviceId',
  'addSeenPublicKey',
  'importDump',
  'storePresence',
  'storeLatestReceiptState',
  'storeDeviceKeysList',
  'updateInboundGroupSessionIndexes',
  'updateInboundGroupSessionAllowedAtIndex',
};

/// These name no chat and nobody, or change only what is stored already.
const harmless = {
  'storeClient',
  'updateClient',
  'insertClient',
  'deleteTimelineForRoom',
  'forgetRoom',
  'markUserProfileAsOutdated',
  'clearCache',
  'clear',
  'storeFile', // off, see supportsFileStoring
  'deleteFile',
  'storeSyncFilterId', // never called there
  'markInboundGroupSessionAsUploaded',
  'removeOutboundGroupSession',
  'updateClientKeys',
  'storeOlmSession', // the key of a device, without its owner
  'clearSSSSCache',
  'storePrevBatch',
  'deleteOldFiles',
  'deleteFromToDeviceQueue',
  'removeEvent',
  'setRoomPrevBatch',
  'removeLastSentMessageUserDeviceKey',
  'close',
  'transaction',
  'cacheCustomObject', // answers about the server
  'delete',
};

/// The names of the fields of each class in [source].
Map<String, Set<String>> fieldsIn(String source) {
  final result = <String, Set<String>>{};
  String? name;
  for (final line in source.split('\n')) {
    name = RegExp(r'^(?:abstract )?class (\w+)').firstMatch(line)?[1] ?? name;
    final field = RegExp(
      r'^  (?:late |final )*[A-Z\w][\w<>, ?]* (\w+)(?: = .*)?;$',
    ).firstMatch(line)?[1];
    if (name != null && field != null) (result[name] ??= {}).add(field);
  }
  return result;
}

String sdk(String file) =>
    File('../../third_party/matrix/lib/$file').readAsStringSync();

/// An answer that says everything, whatever was asked for.
Map<String, Object?> fullAnswer({String text = 'wanted'}) => {
  'rooms': {
    'join': {
      roomId: {
        'state': {
          'events': [
            event('m.room.create', {}, stateKey: ''),
            member(userId, name: 'Alice'),
            member(bob, name: 'Bob'),
          ],
        },
        'timeline': {
          'events': [
            {
              ...event('m.room.message', {
                'msgtype': 'm.text',
                'body': text,
              }, sender: bob),
            },
          ],
          'prev_batch': 'before',
        },
        'account_data': {
          'events': [
            {
              'type': 'm.tag',
              'content': {
                'tags': {'u.wanted': <String, Object?>{}},
              },
            },
            // What another app has noted about it.
            {
              'type': 'org.example.note',
              'content': {'text': mark},
            },
          ],
        },
      },
      otherRoom: {
        'summary': {
          'm.heroes': [stranger],
          'm.joined_member_count': 2,
        },
        'state': {
          'events': [
            event('m.room.create', {}, sender: stranger, stateKey: ''),
            encryption(),
            member(userId, name: 'Alice'),
            member(stranger, name: mark),
            event(
              'm.room.name',
              {'name': mark},
              sender: stranger,
              stateKey: '',
            ),
          ],
        },
        'timeline': {
          'events': [text_(mark)],
          'prev_batch': mark,
        },
        'ephemeral': {
          'events': [
            {
              'type': 'm.receipt',
              'content': {
                '\$$mark': {
                  'm.read': {
                    stranger: {'ts': 1},
                  },
                },
              },
            },
          ],
        },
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
      },
    },
    'invite': {
      '!invite-$mark:example.test': {
        'invite_state': {
          'events': [
            event(
              'm.room.name',
              {'name': mark},
              sender: stranger,
              stateKey: '',
            ),
            event(
              'm.room.member',
              {'membership': 'invite'},
              sender: stranger,
              stateKey: userId,
            ),
          ],
        },
      },
    },
    'knock': {
      '!knock-$mark:example.test': {
        'knock_state': {
          'events': [
            event(
              'm.room.name',
              {'name': mark},
              sender: stranger,
              stateKey: '',
            ),
          ],
        },
      },
    },
    'leave': {
      '!left-$mark:example.test': {
        'timeline': {
          'events': [
            event(
              'm.room.member',
              {'membership': 'ban', 'reason': mark},
              sender: stranger,
              stateKey: userId,
            ),
          ],
        },
      },
    },
  },
  'presence': {
    'events': [
      {
        'type': 'm.presence',
        'sender': stranger,
        'content': {'presence': 'online', 'status_msg': mark},
      },
    ],
  },
  'account_data': {
    'events': [
      {
        'type': 'm.direct',
        'content': {
          bob: [roomId, '!second-$mark:example.test'],
          stranger: [otherRoom],
        },
      },
      {
        'type': 'm.push_rules',
        'content': {
          'global': {
            'override': [
              {
                'rule_id': '.m.rule.invite_for_me',
                'default': true,
                'enabled': true,
                'actions': <Object?>[],
                'conditions': [
                  {
                    'kind': 'event_match',
                    'key': 'state_key',
                    'pattern': userId,
                  },
                ],
              },
              {
                'rule_id': 'about-another-chat',
                'default': false,
                'enabled': true,
                'actions': <Object?>[],
                'conditions': [
                  {
                    'kind': 'event_match',
                    'key': 'room_id',
                    'pattern': '*$mark*',
                  },
                ],
              },
              for (final id in [roomId, otherRoom])
                {
                  'rule_id': id,
                  'default': false,
                  'enabled': true,
                  'actions': <Object?>[],
                  'conditions': [
                    {'kind': 'event_match', 'key': 'room_id', 'pattern': id},
                  ],
                },
            ],
            'room': [
              for (final id in [roomId, otherRoom])
                {
                  'rule_id': id,
                  'default': false,
                  'enabled': true,
                  'actions': <Object?>[],
                },
            ],
            'sender': [
              for (final id in [bob, stranger])
                {
                  'rule_id': id,
                  'default': false,
                  'enabled': true,
                  'actions': <Object?>[],
                },
            ],
          },
        },
      },
      {
        'type': 'm.ignored_user_list',
        'content': {
          'ignored_users': {'@ignored:example.test': <String, Object?>{}},
          mark: true,
        },
      },
      {
        'type': 'm.media_preview_config',
        'content': {'media_previews': 'off', mark: true},
      },
      {
        'type': 'io.element.msc4278.media_preview_config',
        'content': {
          'media_previews': {mark: true},
          'invite_avatars': 'on',
        },
      },
      {
        'type': 'org.example.data',
        'content': {'text': mark},
      },
      {
        'type': EventTypes.CrossSigningSelfSigning,
        'content': {
          'encrypted': {
            'key': {'ciphertext': mark, 'iv': 'iv', 'mac': 'mac'},
          },
        },
      },
    ],
  },
  'to_device': {
    'events': [
      for (final type in [
        'org.example.$mark',
        'm.room_key_request',
        'm.secret.send',
        'm.secret.request',
        'm.room_key',
        'm.call.invite',
      ])
        {
          'type': type,
          'sender': stranger,
          'content': {'room_id': otherRoom, 'text': mark},
        },
    ],
  },
  'device_lists': {
    'changed': [stranger, bob],
    'left': [stranger],
  },
};

Map<String, Object?> text_(String body) => event('m.room.message', {
  'msgtype': 'm.text',
  'body': body,
}, sender: stranger);

/// Tables with [mark] in any column, over all databases of [storage].
Future<Map<String, int>> marked(Storage storage, [String text = mark]) async {
  final copy = storage.snapshot();
  try {
    final result = <String, int>{};
    for (final line in (await copy.dump()).split('\n')) {
      if (!line.contains(text)) continue;
      final table = line.split(' ').first;
      result[table] = (result[table] ?? 0) + 1;
    }
    return result;
  } finally {
    copy.delete();
  }
}

void main() {
  late FakeServer server;
  late Storage storage;
  final accounts = <MatrixAccount>[];
  final storages = <Storage>[];

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storages.add(storage = await Storage.temporary());
  });
  tearDown(() async {
    for (final account in accounts) {
      await account.close();
    }
    for (final storage in storages) {
      storage.delete();
    }
    accounts.clear();
    storages.clear();
  });

  Future<MatrixAccount> open({
    DeviceProfile profile = workplace,
    Set<String>? chosen = const {roomId},
    FakeServer? at,
    Storage? on,
  }) async {
    final account = await (on ?? storage).openAccount(
      profile: profile,
      chosenChats: chosen,
      httpClient: at ?? server,
    );
    accounts.add(account);
    return account;
  }

  Future<void> close(MatrixAccount account) async {
    accounts.remove(account);
    await account.close();
  }

  MatrixClient clientOf(MatrixAccount account) =>
      account.sdkClient! as MatrixClient;

  /// Everything that was pushed so far has been handled.
  Future<void> settled(MatrixAccount account, [FakeServer? at]) =>
      settle(at ?? server, clientOf(account));

  group('the list of', () {
    test('parts of an answer is complete', () {
      const file = 'matrix_api_lite/model/sync_update.dart';
      final source = sdk(file);
      Map<String, Set<String>?> of(String source) {
        final fields = fieldsIn(source);
        return {for (final name in syncParts.keys) name: fields[name]};
      }

      expect(of(source), syncParts);
      // Control: a new one is found.
      final next = source.replaceFirst(
        '  RoomsUpdate? rooms;\n',
        '  RoomsUpdate? rooms;\n  Map<String, Object?>? news;\n',
      );
      expect(of(next), isNot(syncParts));
    });

    test('functions that write is complete', () {
      final source = sdk('src/database/database_api.dart');
      final names = {
        for (final match in RegExp(
          r'^  (?:Future(?:<.*?>)?|Stream<.*?>|void)\s+(\w+)\(',
          multiLine: true,
        ).allMatches(source))
          match[1]!,
      };
      bool reads(String name) =>
          name.startsWith('get') ||
          const {'deviceIdSeen', 'publicKeySeen', 'exportDump'}.contains(name);
      expect(names.where((n) => !reads(n)).toSet(), {...refusing, ...harmless});
      // Each of the first is really written anew in our store.
      final store = File('lib/src/matrix_store.dart').readAsStringSync();
      for (final name in refusing) {
        expect(
          store,
          matches(RegExp('@override\\n  Future<[^>]*> $name\\(')),
          reason: name,
        );
      }
    });

    test('account data is the one of the plan', () {
      expect(WorkplaceLimits.accountData, keptAccountData);
    });
  });

  group('the filter', () {
    test('names the chosen chats, also when there is none', () {
      final limits = WorkplaceLimits(workplace);
      for (final isFirst in [true, false]) {
        final none = limits.filter(isFirst: isFirst).toJson();
        // Left out, it would mean all.
        expect((none['room']! as Map)['rooms'], isEmpty);
        expect((none['room']! as Map).containsKey('rooms'), isTrue);
        expect(jsonEncode(none), isNot(contains('lazy_load')));
      }
      limits.choose([roomId]);
      expect(limits.filter(isFirst: true).toJson(), {
        'presence': {
          'not_types': ['*'],
        },
        'account_data': {'types': unorderedEquals(keptAccountData)},
        'room': {
          'rooms': [roomId],
          'timeline': {'limit': 1},
        },
      });
      expect((limits.filter(isFirst: false).toJson()['room']! as Map).keys, [
        'rooms',
      ]);
    });

    test('is the only one that the server is given', () async {
      server.push(fullAnswer());
      final account = await open();
      await account.signInTo(server);
      await settled(account);
      final filters = [
        for (final call in server.calls)
          if (call.path.endsWith('/filter')) call.body,
      ];
      expect(filters, hasLength(2));
      for (final filter in filters) {
        expect((filter['room']! as Map)['rooms'], [roomId]);
      }
      for (final call in server.called('/sync')) {
        // By its name: with many chats it is too long for an address.
        expect(call.url.queryParameters['filter'], 'filter');
      }

      // Another choice makes another one, for the next request.
      clientOf(account).limits!.choose(const []);
      server.push({});
      await settled(account);
      await settled(account);
      final last = server.calls.lastWhere((c) => c.path.endsWith('/filter'));
      expect((last.body['room']! as Map)['rooms'], isEmpty);
    });

    test('that is refused is told to the server again', () async {
      final account = await open();
      await account.signInTo(server);
      await settled(account);
      int told() =>
          server.calls.where((c) => c.path.endsWith('/filter')).length;
      final before = told();
      var refusals = 1;
      server.overrides['/sync'] = (call) =>
          refusals-- > 0 ? (400, {'errcode': 'M_UNKNOWN'}) : (200, _empty());
      server.push({});
      await eventuallyTrue(() => told() > before);
      server.overrides.clear();
    });
  });

  group('a cut answer', () {
    WorkplaceLimits limits({bool hidesSpaces = false}) =>
        WorkplaceLimits(workplace, chosen: [roomId], hidesSpaces: hidesSpaces)
          ..owner = () => userId;

    test('has nothing of others', () {
      final whole = SyncUpdate.fromJson({
        'next_batch': 'next',
        ...fullAnswer(),
      });
      expect(jsonEncode(whole.toJson()), contains(mark));
      final cut = limits().cut(whole, isAnswer: true);
      expect(jsonEncode(cut.toJson()), isNot(contains(mark)));
      expect(cut.nextBatch, 'next');
      expect(cut.rooms!.join!.keys, [roomId]);
      expect(cut.rooms!.leave, isEmpty);
      expect(cut.rooms!.invite, isNull);
      expect(cut.rooms!.knock, isNull);
      expect(cut.presence, isNull);
      expect(cut.toDevice, isEmpty);
      expect(cut.deviceLists!.changed, [bob]);
      expect(cut.deviceLists!.left, isEmpty);
      final data = {for (final d in cut.accountData!) d.type: d.content};
      expect(data.keys, unorderedEquals(keptAccountData));
      expect(data['m.direct'], {
        bob: [roomId],
      });
      expect(data['m.media_preview_config'], {'media_previews': 'off'});
      // What is no word does not become "nothing was said".
      expect(data['io.element.msc4278.media_preview_config'], {
        'media_previews': 'off',
        'invite_avatars': 'on',
      });
      final rules = data['m.push_rules']!['global']! as Map;
      List<Object?> ids(String kind) => [
        for (final rule in rules[kind] as List) (rule as Map)['rule_id'],
      ];
      expect(ids('override'), ['.m.rule.invite_for_me', roomId]);
      expect(ids('room'), [roomId]);
      expect(ids('sender'), [bob]);
      // The one that came is as it was.
      expect(jsonEncode(whole.toJson()), contains(otherRoom));
    });

    test('has nothing that other apps have added to what is known', () {
      Map<String, Object?> cutTo(String part) {
        final cut = limits().cut(
          SyncUpdate.fromJson({
            'next_batch': 'next',
            'rooms': {
              part: {
                roomId: {
                  'account_data': {
                    'events': [
                      for (final MapEntry(:key, :value) in const {
                        'm.fully_read': {'event_id': r'$one'},
                        'm.tag': {
                          'tags': {
                            'm.favourite': {'order': 0.5, 'by': mark},
                            'u.own': mark,
                          },
                        },
                        'm.marked_unread': {'unread': true},
                        'com.famedly.marked_unread': {'unread': mark},
                        'm.media_preview_config': {'media_previews': 'private'},
                        'io.element.msc4278.media_preview_config': {
                          'media_previews': {mark: true},
                        },
                        'org.example': <String, Object?>{},
                      }.entries)
                        {
                          'type': key,
                          'content': {...value, 'note': mark},
                        },
                    ],
                  },
                },
              },
            },
          }),
        );
        final SyncRoomUpdate room =
            cut.rooms!.join![roomId] ?? cut.rooms!.leave![roomId]!;
        return {
          for (final data in switch (room) {
            JoinedRoomUpdate(:final accountData) ||
            LeftRoomUpdate(:final accountData) => accountData!,
            _ => const <BasicEvent>[],
          })
            data.type: data.content,
        };
      }

      for (final part in ['join', 'leave']) {
        expect(cutTo(part), {
          'm.fully_read': {'event_id': r'$one'},
          'm.tag': {
            'tags': {
              'm.favourite': {'order': 0.5},
              'u.own': <String, Object?>{},
            },
          },
          'm.marked_unread': {'unread': true},
          'com.famedly.marked_unread': <String, Object?>{},
          'm.media_preview_config': {'media_previews': 'private'},
          'io.element.msc4278.media_preview_config': {'media_previews': 'off'},
        });
      }
    });

    test('is empty while nothing is chosen', () {
      final none = WorkplaceLimits(workplace)..owner = () => userId;
      final cut = none.cut(
        SyncUpdate.fromJson({'next_batch': 'next', ...fullAnswer()}),
      );
      expect(cut.rooms!.join, isEmpty);
      expect(jsonEncode(cut.toJson()), isNot(contains(roomId)));
      expect(cut.deviceLists!.changed, isEmpty);
    });

    test('keeps what a comparison and a message need', () {
      final cut = limits().cut(
        SyncUpdate.fromJson({
          'next_batch': 'next',
          'device_one_time_keys_count': {'signed_curve25519': 5},
          'device_unused_fallback_key_types': ['signed_curve25519'],
          'to_device': {
            'events': [
              for (final type in ['m.room.encrypted', 'm.key.verification.mac'])
                {
                  'type': type,
                  'sender': stranger,
                  'content': <String, Object?>{},
                },
            ],
          },
        }),
      );
      expect(cut.toDevice, hasLength(2));
      expect(cut.deviceOneTimeKeysCount, {'signed_curve25519': 5});
      expect(cut.deviceUnusedFallbackKeyTypes, ['signed_curve25519']);
      expect(cut.rooms, isNull);
      expect(cut.accountData, isNull);
    });

    test('says who gives a chat without a name its name', () {
      SyncUpdate answer(List<Map<String, Object?>> members) =>
          SyncUpdate.fromJson({
            'next_batch': 'next',
            'rooms': {
              'join': {
                roomId: {
                  'summary': <String, Object?>{},
                  'state': {'events': members},
                },
              },
            },
          });
      final work = limits();
      RoomSummary? summary(SyncUpdate update, {bool isAnswer = true}) =>
          work.cut(update, isAnswer: isAnswer).rooms!.join![roomId]!.summary;
      final both = summary(answer([member(userId), member(bob)]))!;
      expect(both.mHeroes, [bob]);
      expect(both.mJoinedMemberCount, 2);
      expect(both.mInvitedMemberCount, 0);
      // The store notes who is there. Later answers name only who is new.
      work.noteMember(roomId, userId, {'membership': 'join'});
      work.noteMember(roomId, bob, {'membership': 'join'});
      final third = summary(answer([member('@carol:example.test')]))!;
      expect(third.mHeroes, [bob, '@carol:example.test']);
      expect(third.mJoinedMemberCount, 3);
      expect(summary(answer([]))?.mJoinedMemberCount, isNull);
      // An old page counts nobody.
      final old = summary(answer([member(bob)]), isAnswer: false);
      expect(old?.mJoinedMemberCount, isNull);
    });

    test('names the space of a chat until that is decided', () {
      final update = SyncUpdate.fromJson({
        'next_batch': 'next',
        'rooms': {
          'join': {
            roomId: {
              'state': {
                'events': [
                  event('m.space.parent', {
                    'via': ['example.test'],
                  }, stateKey: otherRoom),
                  event(
                    'm.room.join_rules',
                    {
                      'join_rule': 'restricted',
                      'allow': [
                        {'type': 'm.room_membership', 'room_id': otherRoom},
                      ],
                    },
                    stateKey: '',
                    unsigned: {
                      'prev_content': {
                        'allow': [
                          {'type': 'm.room_membership', 'room_id': otherRoom},
                        ],
                      },
                    },
                  ),
                ],
              },
            },
          },
        },
      });
      expect(jsonEncode(limits().cut(update).toJson()), contains(otherRoom));
      final without = limits(hidesSpaces: true).cut(update);
      expect(jsonEncode(without.toJson()), isNot(contains(otherRoom)));
      final [rules] = without.rooms!.join![roomId]!.state!;
      expect(rules.content, {'join_rule': 'restricted'});
    });
  });

  group('a server that ignores the filter', () {
    Future<MatrixAccount> receive(DeviceProfile profile) async {
      server.push(fullAnswer());
      final account = await open(profile: profile);
      await account.signInTo(server);
      // And once more in a later answer.
      server.push(fullAnswer(text: 'wanted later'));
      await settled(account);
      return account;
    }

    test('leaves nothing of others behind', () async {
      final account = await receive(workplace);
      expect(await marked(storage), isEmpty);
      expect(account.chats.map((c) => c.id), [roomId]);
      expect(account.directory.entries.invitations, isEmpty);
      final client = clientOf(account);
      expect(client.rooms.map((r) => r.id), [roomId]);
      expect(client.accountData.keys, unorderedEquals(keptAccountData));
      final timeline = await account.openTimeline(roomId);
      await timeline.message('wanted');
      await timeline.message('wanted later');
      // Nor after the next start.
      await close(account);
      final again = await open();
      await again.reaches(AccountState.online);
      expect(again.chats.map((c) => c.id), [roomId]);
      expect(clientOf(again).limits!.knows(bob), isTrue);
      expect(await marked(storage), isEmpty);
    });

    test('control: a device of the user keeps all of it', () async {
      final account = await receive(const PersonalProfile());
      expect(account.directory.entries.invitations, hasLength(1));
      expect(account.chats, hasLength(2));
      expect(
        (await marked(storage)).keys,
        containsAll([
          'box_rooms',
          'box_events',
          'box_timeline_fragments',
          'box_room_members',
          'box_preload_room_states',
          'box_room_account_data',
          'box_read_receipts',
          'box_account_data',
          'box_presences',
          'asked_chats',
        ]),
      );
    });

    test('brings no chat while nothing is chosen', () async {
      server.push(fullAnswer());
      final account = await open(chosen: const {});
      await account.signInTo(server);
      await settled(account);
      expect(account.chats, isEmpty);
      expect(await marked(storage), isEmpty);
      expect(await marked(storage, roomId), isEmpty);
    });
  });

  /// Bob with a device, and what the server says about him.
  FakeDevice bobAt(FakeServer server) {
    final identity = PkSigning();
    final signing = PkSigning();
    final device = FakeDevice(bob, 'BOBDEVICE');
    server.overrides['/keys/query'] = (_) => (
      200,
      {
        'device_keys': {
          bob: {device.id: device.keys(signedBy: signing)},
        },
        'master_keys': {
          bob: crossSigningKey(bob, identity, ['master']),
        },
        'self_signing_keys': {
          bob: crossSigningKey(bob, signing, [
            'self_signing',
          ], signedBy: identity),
        },
      },
    );
    return device;
  }

  for (final (profile, keys) in [
    (workplace, {roomId}),
    (const PersonalProfile(), {roomId, otherRoom}),
  ]) {
    test('message keys of other chats, ${profile.runtimeType}', () async {
      final device = bobAt(server);
      server.push(fullAnswer());
      final account = await open(profile: profile);
      await account.signInTo(server);
      final wanted = device.shareSession(server);
      final unwanted = device.shareSession(server, chat: otherRoom);
      await settled(account);
      final client = clientOf(account);
      final inMemory = client.encryption!.keyManager;
      expect({
        if (inMemory.getInboundGroupSession(const RoomId(roomId), wanted.id) !=
            null)
          roomId,
        if (inMemory.getInboundGroupSession(
              const RoomId(otherRoom),
              unwanted.id,
            ) !=
            null)
          otherRoom,
      }, keys);
      final stored = await client.database.getAllInboundGroupSessions();
      expect({for (final key in stored) '${key.roomId}'}, keys);
      expect((await marked(storage, unwanted.id)).isEmpty, keys.length == 1);
      // On a workplace device no backup is waited for, so that it can be signed
      // out without a warning.
      expect(
        await client.database.getInboundGroupSessionsToUpload(),
        hasLength(profile == workplace ? 0 : 2),
      );
    });
  }

  group('a secret', () {
    /// The three keys of the identity, the key of the backup, the recovery key
    /// and the key for what the devices of the user share.
    const names = [
      EventTypes.CrossSigningMasterKey,
      EventTypes.CrossSigningSelfSigning,
      EventTypes.CrossSigningUserSigning,
      EventTypes.MegolmBackup,
      'org.example.recovery_key',
      'org.example.shared_key',
    ];
    final secrets = {
      for (final (i, name) in names.indexed)
        name: base64Encode(List.filled(32, i + 1)).replaceAll('=', ''),
    };

    late FakeDevice phone;
    setUp(() => phone = FakeDevice(userId, 'PHONE'));

    /// An account that knows [phone], and a secret storage with every name.
    Future<(MatrixAccount, FakeServer, Storage)> begin(
      DeviceProfile profile,
    ) async {
      final server = FakeServer();
      final storage = await Storage.temporary();
      storages.add(storage);
      PkSigning key(String name) => PkSigning.fromSecretKey(secrets[name]!);
      final master = key(EventTypes.CrossSigningMasterKey);
      Map<String, Object?> listed(String name, String use) => {
        userId: crossSigningKey(userId, key(name), [use], signedBy: master),
      };
      server.overrides
        ..['/keys/query'] = ((_) => (
          200,
          {
            'device_keys': {
              userId: {
                phone.id: phone.keys(
                  signedBy: key(EventTypes.CrossSigningSelfSigning),
                ),
              },
            },
            'master_keys': listed(names[0], 'master'),
            'self_signing_keys': listed(names[1], 'self_signing'),
            'user_signing_keys': listed(names[2], 'user_signing'),
          },
        ))
        // As a real server. An empty answer would count as the content, and
        // the SDK drops a secret whose content is empty.
        ..['/user/${Uri.encodeComponent(userId)}/account_data/'] = ((_) =>
            (404, {'errcode': 'M_NOT_FOUND'}))
        ..['/keys/claim'] = ((_) => (200, phone.claim()));
      final account = await open(profile: profile, at: server, on: storage);
      await account.signInTo(server);
      server.push({
        'account_data': {
          'events': [
            for (final name in names)
              {
                'type': name,
                'content': {
                  'encrypted': {
                    'key': {'ciphertext': 'c', 'iv': 'i', 'mac': 'm'},
                  },
                },
              },
          ],
        },
      });
      await settled(account, server);
      final client = clientOf(account);
      await client.updateUserDeviceKeys(
        additionalUsers: {const UserId(userId)},
      );
      return (account, server, storage);
    }

    Future<void> ask(MatrixAccount account) async {
      final client = clientOf(account);
      final device = client.userDeviceKeys[userId]!.deviceKeys[phone.id]!;
      await device.setVerified(true, false);
      for (final name in names) {
        await client.encryption!.ssss.request(name, [device]);
      }
    }

    Future<Map<String, int>> kept(Storage storage) async => {
      for (final MapEntry(:key, :value) in secrets.entries)
        if ((await marked(storage, value)).length case final tables
            when tables > 0)
          key: tables,
    };

    test('is dropped, asked for or not', () async {
      // Control: a device of the user takes what it has asked for.
      final (own, ownServer, ownStorage) = await begin(const PersonalProfile());
      await ask(own);
      final asked = clientOf(own).encryption!.ssss.pendingShareRequests;
      expect(asked, hasLength(names.length));
      final requests = {...asked};
      // It has to know the backup to take its key. Here the server has none.
      for (final MapEntry(key: id, value: request) in requests.entries) {
        phone.send(ownServer, EventTypes.SecretSend, {
          'request_id': id,
          'secret': secrets[request.type],
        });
      }
      await settled(own, ownServer);
      // The SDK handles them beside the sync.
      final taken = {...names}..remove(EventTypes.MegolmBackup);
      final end = DateTime.now().add(const Duration(seconds: 10));
      while (!setEquals((await kept(ownStorage)).keys.toSet(), taken)) {
        expect(DateTime.now().isBefore(end), isTrue);
      }

      final (work, workServer, workStorage) = await begin(workplace);
      await ask(work);
      final client = clientOf(work);
      final pending = client.encryption!.ssss.pendingShareRequests;
      expect(pending, isEmpty);
      expect(workServer.called('/sendToDevice/'), isEmpty);
      final seen = <String>[];
      final reading = client.onToDeviceEvent.stream.listen(
        (e) => seen.add(e.type),
      );
      // As if it had asked all the same.
      pending.addAll(requests);
      for (final MapEntry(key: id, value: request) in requests.entries) {
        for (final requestId in [id, 'never asked']) {
          phone.send(workServer, EventTypes.SecretSend, {
            'request_id': requestId,
            'secret': secrets[request.type],
          });
        }
      }
      await settled(work, workServer);
      await Future<void>.delayed(const Duration(seconds: 1));
      await reading.cancel();
      // They arrived and could be read.
      expect(seen, List.filled(names.length * 2, EventTypes.SecretSend));
      expect(await kept(workStorage), isEmpty);
      expect(pending, hasLength(names.length));
      expect(await client.encryption!.crossSigning.isCached(), isFalse);
      expect(await client.encryption!.keyManager.isCached(), isFalse);
      for (final name in names) {
        expect(await client.encryption!.ssss.getCached(name), isNull);
      }
      // Not even the description of the secret storage is there.
      expect(client.accountData.keys, isNot(contains(names.first)));
    });

    test('nor an old message key from another device', () async {
      final (work, server, storage) = await begin(workplace);
      final session = phone.newSession();
      phone.send(server, EventTypes.ForwardedRoomKey, {
        'algorithm': 'm.megolm.v1.aes-sha2',
        'room_id': roomId,
        'session_id': session.id,
        'session_key': session.exported,
        'sender_key': 'invented',
        'sender_claimed_ed25519_key': 'invented',
        'forwarding_curve25519_key_chain': <String>[],
      });
      await settled(work, server);
      expect(await marked(storage, session.id), isEmpty);
    });

    test('is not what this device waits for', () async {
      final (work, server, _) = await begin(workplace);
      final identity = work.ownIdentity;
      await identity.shows((s) => s.state == IdentityState.unconfirmed);
      expect(identity.status.keepsSecrets, isFalse);
      expect(identity.status.takesKey, isFalse);
      expect(identity.status.lacksSecrets, isFalse);
      expect(identity.status.hasOtherDevices, isTrue);
      for (final attempt in [
        identity.begin,
        () => identity.begin(replace: true),
        () => identity.confirmWithKey('invented'),
        () => identity.renewBackup('invented'),
        () => identity.setOwner(phone.id, isMine: true),
        () => identity.comparePerson(roomId),
      ]) {
        await expectLater(attempt(), failsWith(AccountFailure.wrongState));
      }
      // It has not looked for a secret or a backup.
      expect([
        for (final call in server.calls)
          if (call.path.contains('/account_data/') ||
              call.path.contains('/room_keys/'))
            call.path,
      ], isEmpty);
    });
  });

  group('what was stored before', () {
    test('of a chat that is not chosen any more is deleted', () async {
      server.push(fullAnswer());
      final account = await open();
      await account.signInTo(server);
      await settled(account);
      server.goOffline();
      await account.reaches(AccountState.offline);
      await (await account.openTimeline(roomId)).send('waits');
      await close(account);

      expect(await marked(storage, 'waits'), isNotEmpty);
      expect(await marked(storage, 'wanted'), isNotEmpty);
      final before = storage.snapshot();
      storages.add(before);

      // As if the program ended before the chat was deleted here.
      server.isOnline = true;
      final again = await open(chosen: const {});
      await again.reaches(AccountState.online);
      await settled(again);
      final client = clientOf(again);
      expect(again.chats, isEmpty);
      expect(client.rooms, isEmpty);
      expect(client.accountData['m.direct']!.content, isEmpty);
      expect(server.calls.where((c) => c.path.contains('/send/')), isEmpty);
      // Also what was not sent: the user was asked before the choice changed.
      expect(await marked(storage, 'waits'), isEmpty);
      expect(await marked(storage, 'wanted'), isEmpty);
      await close(again);

      // Control: chosen, it goes on.
      storage = before;
      final chosen = await open();
      await chosen.reaches(AccountState.online);
      await eventuallyTrue(
        () => server.calls.any((c) => c.path.contains('/send/')),
      );
    });

    test('on a device of the user is not shown', () async {
      server.push(fullAnswer());
      final own = await open(profile: const PersonalProfile());
      await own.signInTo(server);
      await settled(own);
      final store = clientOf(own).store;
      await store.transaction(
        () => store.storeSSSSCache(
          EventTypes.CrossSigningSelfSigning,
          mark,
          mark,
          'invented',
        ),
      );
      expect(
        await store.getSSSSCache(EventTypes.CrossSigningSelfSigning),
        isNotNull,
      );
      await close(own);

      final work = await open();
      await work.reaches(AccountState.online);
      final client = clientOf(work);
      expect(work.chats.map((c) => c.id), [roomId]);
      expect(work.directory.entries.invitations, isEmpty);
      expect(client.rooms.map((r) => r.id), [roomId]);
      expect(client.accountData.keys, unorderedEquals(keptAccountData));
      expect(client.accountData['m.direct']!.content, {
        bob: [roomId],
      });
      expect(
        await client.store.getSSSSCache(EventTypes.CrossSigningSelfSigning),
        isNull,
      );
      expect(
        await client.store.getSingleRoom(client, const RoomId(otherRoom)),
        isNull,
      );
    });
  });

  test('a member with an odd name does not lock the account', () async {
    // Servers still take such IDs, from the time before there were rules.
    const odd = '@a|b:example.test';
    server.push(fullAnswer());
    final account = await open();
    await account.signInTo(server);
    server.push({
      'rooms': {
        'join': {
          roomId: {
            'timeline': {
              'events': [member(odd, name: 'Odd')],
            },
          },
        },
      },
    });
    await settled(account);
    await close(account);
    final limits = clientOf(await open()).limits!;
    expect(limits.knows(odd), isTrue);
    expect(limits.knows(bob), isTrue);
  });

  test('another choice holds for the request that is running', () async {
    final account = await open();
    await account.signInTo(server);
    await settled(account);
    final client = clientOf(account);
    // The server has the request and answers what was asked for then.
    server.overrides['/sync'] = (call) {
      client.limits!.choose(const []);
      return (200, {...fullAnswer(), 'next_batch': 'late'});
    };
    server.push({});
    await eventuallyTrue(() => client.prevBatch == 'late');
    server.overrides.remove('/sync');
    expect(account.chats, isEmpty);
    expect(await marked(storage), isEmpty);
    // Only what was written down as chosen, which this does not change.
    expect(await marked(storage, roomId), {'kept_chats': 1});
  });

  group('asks and says nothing about other chats', () {
    test('in any request', () async {
      server.push(fullAnswer());
      final account = await open();
      await account.signInTo(server);
      await settled(account);
      final client = clientOf(account);
      List<(String, Future<Object?> Function())> requests(String chat) {
        final id = RoomId(chat);
        const event = EventId(r'$event:example.test');
        return [
          ('older messages', () => client.getRoomEvents(id, Direction.b)),
          ('a place in them', () => client.getEventContext(id, event)),
          ('one message', () => client.getOneRoomEvent(id, event)),
          ('answers', () => client.getRelatingEvents(id, event)),
          (
            'votes',
            () => client.ask(
              'v1/rooms/${Uri.encodeComponent(chat)}/relations/'
              '${Uri.encodeComponent('$event')}/m.reference',
            ),
          ),
          ('members', () => client.getMembersByRoom(id)),
          ('the state', () => client.getRoomState(id)),
          (
            'writing',
            () => client.setTyping(const UserId(userId), id, true, timeout: 1),
          ),
          ('read', () => client.postReceipt(id, ReceiptType.mRead, event)),
          (
            'a mark',
            () => client.setAccountDataPerRoom(
              const UserId(userId),
              id,
              'm.marked_unread',
              const {'unread': true},
            ),
          ),
          (
            'a topic',
            () => client.setRoomStateWithKey(id, 'm.room.topic', '', const {
              'topic': 'invented',
            }),
          ),
        ];
      }

      int about(String chat) =>
          server.calls.where((c) => c.url.pathSegments.contains(chat)).length;
      for (final (name, request) in requests(otherRoom)) {
        await expectLater(
          request(),
          failsWith(AccountFailure.wrongState),
          reason: name,
        );
      }
      expect(about(otherRoom), 0);
      // Control: they go out for a chosen one.
      for (final (name, request) in requests(roomId)) {
        final before = about(roomId);
        // The answers of this server are empty.
        await request().then((_) {}, onError: (_) {});
        expect(about(roomId), before + 1, reason: name);
      }
      // Until it is not chosen any more, while it is still in memory.
      client.limits!.choose(const []);
      final before = about(roomId);
      for (final (name, request) in requests(roomId)) {
        await expectLater(
          request(),
          failsWith(AccountFailure.wrongState),
          reason: name,
        );
      }
      final room = client.getRoomById(const RoomId(roomId))!;
      expect(() => client.requireSendable(room), throwsA(isA<Exception>()));
      // As the server refuses one, so that the queue of the SDK goes on.
      await expectLater(
        client.sendMessage(room.id, EventTypes.Message, 'invented', const {}),
        throwsA(isA<MatrixException>()),
      );
      expect(about(roomId), before);
    });

    test('nor about secrets and the backup', () async {
      final account = await open();
      await account.signInTo(server);
      final client = clientOf(account);
      final before = server.calls.length;
      for (final request in <Future<Object?> Function()>[
        client.backupOnServer,
        () => client.getRoomKeys('1'),
        for (final type in [
          EventTypes.CrossSigningSelfSigning,
          EventTypes.SecretStorageDefaultKey,
          'org.example.shared_key',
        ])
          () => client.getAccountData(const UserId(userId), type),
      ]) {
        await expectLater(request(), failsWith(AccountFailure.wrongState));
      }
      expect(
        server.calls
            .skip(before)
            .where(
              (c) =>
                  c.path.contains('room_keys') ||
                  c.path.contains('account_data'),
            ),
        isEmpty,
      );
      // Control: another one goes out. This server has none of it.
      await expectLater(
        client.getAccountData(const UserId(userId), 'm.direct'),
        throwsA(
          isA<MatrixException>().having(
            (e) => e.errcode,
            'code',
            'M_NOT_FOUND',
          ),
        ),
      );
      expect(
        server.calls.where((c) => c.path.endsWith('/account_data/m.direct')),
        isNotEmpty,
      );
    });

    for (final (profile, isOut) in [
      (workplace, false),
      (const PersonalProfile(), true),
    ]) {
      test('with a message key, ${profile.runtimeType}', () async {
        final device = bobAt(server);
        server.overrides['/keys/claim'] = (_) => (200, device.claim());
        server.push(fullAnswer());
        final account = await open(profile: profile);
        await account.signInTo(server);
        await settled(account);
        final client = clientOf(account);
        await client.updateUserDeviceKeys(additionalUsers: {const UserId(bob)});
        Future<int> sent(String chat) async {
          await client.sendToDeviceEncrypted(
            [client.userDeviceKeys[bob]!.deviceKeys[device.id]!],
            EventTypes.RoomKey,
            {'room_id': chat},
          );
          return server.called('/sendToDevice/').length;
        }

        expect(await sent(otherRoom), isOut ? 1 : 0);
        expect(await sent(roomId), isOut ? 2 : 1);
      });
    }
  });

  for (final (profile, asks) in [
    (workplace, false),
    (const PersonalProfile(), true),
  ]) {
    test('a missing message key, ${profile.runtimeType}', () async {
      server.push(fullAnswer());
      final account = await open(profile: profile);
      await account.signInTo(server);
      await settled(account);
      final client = clientOf(account);
      final room = client.getRoomById(const RoomId(roomId))!;
      await client.encryption!.keyManager.request(room, 'missing', 'invented');
      expect(
        server.called('/sendToDevice/m.room_key_request').isNotEmpty,
        asks,
      );
    });
  }

  test('what waits for other devices names nobody else', () async {
    final account = await open();
    await account.signInTo(server);
    server.push(fullAnswer());
    await settled(account);
    final store = clientOf(account).store;
    Future<void> wait(Set<String> people) => store.transaction(
      () => store.insertIntoToDeviceQueue(
        EventTypes.Encrypted,
        'invented',
        jsonEncode({
          for (final user in people)
            user: {
              'DEVICE': {'ciphertext': 'invented'},
            },
        }),
      ),
    );
    await wait({stranger});
    expect(await store.getToDeviceEventQueue(), isEmpty);
    await wait({stranger, bob});
    final [entry] = await store.getToDeviceEventQueue();
    expect(entry.content.keys, [bob]);
    expect(await marked(storage), isEmpty);
  });

  test('who was in a chat that was left is a stranger again', () async {
    server.push(fullAnswer());
    final account = await open();
    await account.signInTo(server);
    await settled(account);
    final limits = clientOf(account).limits!;
    expect(limits.knows(bob), isTrue);
    server.pushLeave();
    await settled(account);
    expect(account.chats, isEmpty);
    expect(limits.knows(bob), isFalse);
  });

  test('the store refuses alone what gets past the rest', () async {
    server.push(fullAnswer());
    final account = await open();
    await account.signInTo(server);
    await settled(account);
    final client = clientOf(account);
    final store = client.store;
    const chat = RoomId(otherRoom);
    const person = UserId(stranger);
    const device = DeviceId(mark);
    final message = MatrixEvent.fromJson(text_(mark));
    await storage.isIndexed(account);
    final before = await storage.dumpOpen();
    for (final (name, write) in <(String, Future<void> Function())>[
      for (final type in EventUpdateType.values)
        (
          'an event: $type',
          () => store.storeEventUpdate(chat, message, type, client),
        ),
      (
        'an invitation to a chosen chat',
        () => store.storeEventUpdate(
          const RoomId(roomId),
          MatrixEvent.fromJson(
            event('m.room.name', {'name': mark}, stateKey: ''),
          ),
          EventUpdateType.inviteState,
          client,
        ),
      ),
      for (final update in [
        JoinedRoomUpdate(),
        InvitedRoomUpdate(),
        KnockRoomUpdate(),
        LeftRoomUpdate(),
      ])
        (
          '${update.runtimeType}',
          () => store.storeRoomUpdate(chat, update, null, client),
        ),
      (
        'an invitation as a chosen chat',
        () => store.storeRoomUpdate(
          const RoomId(roomId),
          InvitedRoomUpdate(),
          null,
          client,
        ),
      ),
      (
        'data of a chat',
        () => store.storeRoomAccountData(
          chat,
          BasicEvent(type: 'm.tag', content: {'text': mark}),
        ),
      ),
      (
        'a note of another app about a chosen chat',
        () => store.storeRoomAccountData(
          const RoomId(roomId),
          BasicEvent(type: 'org.example.note', content: {'text': mark}),
        ),
      ),
      (
        'receipts',
        () => store.storeLatestReceiptState(
          chat,
          LatestReceiptState.fromJson({}),
        ),
      ),
      (
        'a message key',
        () => store.storeInboundGroupSession(
          chat,
          mark,
          mark,
          '{}',
          '{}',
          '{}',
          mark,
          '{}',
        ),
      ),
      (
        'an own message key',
        () => store.storeOutboundGroupSession(chat, mark, '{}', 1),
      ),
      (
        'foreign data of the account',
        () => store.storeAccountData('org.example', {'text': mark}),
      ),
      (
        'a presence',
        () => store.storePresence(
          person,
          CachedPresence(PresenceType.online, null, mark, true, person),
        ),
      ),
      (
        'a secret',
        () => store.storeSSSSCache(
          EventTypes.CrossSigningSelfSigning,
          mark,
          mark,
          mark,
        ),
      ),
      (
        'a profile',
        () => store.storeUserProfile(
          person,
          CachedProfileInformation.fromProfile(
            ProfileInformation(displayname: mark),
            outdated: false,
            updated: DateTime.now(),
          ),
        ),
      ),
      (
        'a device',
        () async {
          await store.addSeenDeviceId(person, device, 'curve-$mark');
          await store.addSeenPublicKey('curve-$mark', device);
          await store.setLastSentMessageUserDeviceKey(mark, person, device);
          await store.storeDeviceKeysList(DeviceKeysList(person, client));
        },
      ),
      (
        'everything again',
        () => store.markInboundGroupSessionsAsNeedingUpload(),
      ),
      ('a copy', () async => expect(await store.importDump('{}'), isFalse)),
    ]) {
      await store.transaction(write);
      expect(await storage.dumpOpen(), before, reason: name);
    }
    await store.transaction(() async {
      await store.storeAccountData('m.direct', {
        stranger: [otherRoom],
      });
      await store.storeRoomAccountData(
        const RoomId(roomId),
        BasicEvent(
          type: 'm.tag',
          content: {'tags': <String, Object?>{}, 'note': mark},
        ),
      );
    });
    expect(await marked(storage), isEmpty);
  });

  test('its part of a list never replaces the whole one', () async {
    const whole = {
      bob: [roomId],
      stranger: [otherRoom],
    };
    server.push(fullAnswer());
    server.overrides['/user/${Uri.encodeComponent(userId)}/account_data/'] = (
      call,
    ) => call.method == 'GET' ? (200, whole) : (200, <String, Object?>{});
    final account = await open();
    await account.signInTo(server);
    await settled(account);
    final client = clientOf(account);
    final room = client.getRoomById(const RoomId(roomId))!;
    Iterable<Call> written() => server.calls.where(
      (c) => c.method == 'PUT' && c.path.contains('/account_data/'),
    );
    await expectLater(
      room.addToDirectChat(const UserId('@carol:example.test')),
      failsWith(AccountFailure.wrongState),
    );
    expect(written(), isEmpty);
    await client.markDirect(roomId, null);
    expect(written().single.body, {
      stranger: [otherRoom],
    });
    expect(client.accountData['m.direct']!.content, isEmpty);
    expect(await marked(storage), isEmpty);
  });

  test('chooses a chat that is created or joined there', () async {
    final account = await open();
    await account.signInTo(server);
    final client = clientOf(account);
    var next = 0;
    server.overrides['/createRoom'] = (_) =>
        (200, {'room_id': '!new${next++}:example.test'});
    server.overrides['/join/'] = (_) =>
        (200, {'room_id': '!new${next++}:example.test'});
    server.overrides['/rooms/${Uri.encodeComponent(otherRoom)}/join'] = (_) =>
        (200, {'room_id': '!new${next++}:example.test'});
    for (final attempt in <Future<Object?> Function()>[
      () => client.createRoom(),
      () => client.createUnencryptedRoom(
        name: 'Invented',
        preset: CreateRoomPreset.privateChat,
        initialState: const [],
      ),
      () => client.joinRoom(otherRoom),
    ]) {
      final id = '!new$next:example.test';
      expect(client.limits!.allows(id), isFalse);
      await attempt();
      expect(client.limits!.allows(id), isTrue);
    }
    expect(next, 3);
    // The answer to this one would be an invitation, which is never seen here.
    await expectLater(
      client.knockRoom(otherRoom),
      failsWith(AccountFailure.wrongState),
    );
    expect(server.calls.where((c) => c.path.contains('knock')), isEmpty);
  });

  test('the next session begins without a choice', () async {
    server.push(fullAnswer());
    final account = await open();
    await account.signInTo(server);
    final limits = clientOf(account).limits!;
    await settled(account);
    expect(limits.chosen, {roomId});
    await account.signOut();
    expect(limits.chosen, isEmpty);
    expect(limits.knows(bob), isFalse);
  });

  test('a device of the user asks as it always did', () async {
    server.push(fullAnswer());
    final account = await open(profile: const PersonalProfile());
    await account.signInTo(server);
    await settled(account);
    final client = clientOf(account);
    expect(client.limits, isNull);
    final [first, ...later] = [...server.called('/sync')];
    expect(
      jsonDecode(first.url.queryParameters['filter']!),
      slimFilter.toJson(),
    );
    expect(
      {for (final c in later) c.url.queryParameters['filter']},
      {'filter'},
    );
    expect(
      [
        for (final call in server.calls)
          if (call.path.endsWith('/filter')) call.body,
      ],
      [jsonDecode(jsonEncode(client.syncFilter.toJson()))],
    );
    expect(account.ownIdentity.status.keepsSecrets, isTrue);
  });
}

Map<String, Object?> _empty() => {'next_batch': 'again'};

Future<void> eventuallyTrue(bool Function() probe) async {
  for (var i = 0; i < 300; i++) {
    if (probe()) return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw StateError('It did not happen');
}

extension on Storage {
  Future<String> dumpOpen() async {
    final copy = snapshot();
    try {
      return await copy.dump();
    } finally {
      copy.delete();
    }
  }
}
