// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'homeserver.dart';

String path(String id) => Uri.encodeComponent(id);

String nextBatch(String answer) =>
    (jsonDecode(answer) as Map)['next_batch']! as String;

/// An invented account with every kind of thing that a chat can bring.
final class World {
  World._(this.me, this.people);

  final RawUser me;
  final Map<String, RawUser> people;
  late final String chosen;
  final rooms = <String, String>{};
  final others = <String, String>{};

  var _asked = 100;

  /// The answer to a sync as it came. The server would repeat an earlier answer
  /// to the same question, so unless it [isRepeatable] each is a little
  /// different.
  Future<String> sync(
    Object? filter, {
    String? since,
    int timeout = 0,
    bool isRepeatable = false,
  }) async {
    final query = Uri(
      queryParameters: {
        'timeout': '${isRepeatable ? timeout : timeout + _asked++}',
        if (filter != null)
          'filter': filter is String ? filter : jsonEncode(filter),
        'since': ?since,
      },
    ).query;
    final response = await me.request('GET', '/_matrix/client/v3/sync?$query');
    if (response.statusCode != 200) throw StateError(response.body);
    return response.body;
  }

  Future<void> _addDevice(RawUser user) async {
    final device =
        (await user.call('GET', '/account/whoami'))['device_id']! as String;
    await user.call('POST', '/keys/upload', {
      'device_keys': {
        'user_id': user.id,
        'device_id': device,
        'algorithms': ['m.olm.v1.curve25519-aes-sha2', 'm.megolm.v1.aes-sha2'],
        'keys': {
          'ed25519:$device': 'invented',
          'curve25519:$device': 'invented',
        },
        'signatures': <String, Object?>{},
      },
    });
  }

  static Future<World> create() async {
    final me = await RawUser.signUp('me');
    final people = {
      for (final name in [
        'friend',
        'pair',
        'group',
        'direct',
        'host',
        'owner',
        'late',
        'gone',
      ])
        name: await RawUser.signUp(name),
    };
    final world = World._(me, people);
    await world._fill();
    return world;
  }

  /// A topic and a picture.
  static List<Map<String, Object?>> _about(String name) => [
    {
      'type': 'm.room.topic',
      'content': {'topic': 'about-of-$name'},
    },
    {
      'type': 'm.room.avatar',
      'content': {'url': 'mxc://localhost/about-of-$name'},
    },
  ];

  /// A name to show and a picture.
  Future<void> _addFace(String name) async {
    final person = people[name]!;
    final profile = '/profile/${path(person.id)}';
    final face = 'face-of-$name';
    await person.call('PUT', '$profile/displayname', {'displayname': face});
    await person.call('PUT', '$profile/avatar_url', {
      'avatar_url': 'mxc://localhost/$face',
    });
    others['face $name'] = face;
  }

  Future<String> _room(
    String name, {
    bool isEncrypted = true,
    bool isDirect = false,
    List<Map<String, Object?>> state = const [],
  }) async {
    final owner = people[name]!;
    final id = await owner.createRoom(
      name: isDirect ? null : 'name-of-$name',
      invite: [me.id],
      isEncrypted: isEncrypted,
      isDirect: isDirect,
      state: [if (!isDirect) ..._about(name), ...state],
    );
    rooms[name] = id;
    return id;
  }

  Future<void> _fill() async {
    // The chosen chat belongs to a space that was not chosen.
    final space = await people['friend']!.call('POST', '/createRoom', {
      'preset': 'private_chat',
      'name': 'name-of-space',
      'creation_content': {'type': 'm.space'},
      'invite': [me.id],
    });
    rooms['space'] = space['room_id']! as String;
    await me.join(rooms['space']!);
    others['room space'] = rooms['space']!;
    others['name space'] = 'name-of-space';
    for (final name in ['group', 'direct', 'host', 'late']) {
      await _addFace(name);
    }
    chosen = await _room(
      'friend',
      state: [
        {
          'type': 'm.space.parent',
          'state_key': rooms['space'],
          'content': {
            'via': ['localhost'],
            'canonical': true,
          },
        },
        {
          'type': 'm.room.join_rules',
          'content': {
            'join_rule': 'restricted',
            'allow': [
              {'type': 'm.room_membership', 'room_id': rooms['space']},
            ],
          },
        },
      ],
    );
    await me.join(chosen);
    await people['friend']!.send(chosen, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'wanted',
    });
    // Without a name, so that it has the one of the other person.
    await me.join(await _room('pair', isDirect: true));
    for (final name in ['group', 'direct', 'host', 'owner', 'gone']) {
      others['person $name'] = people[name]!.id;
    }
    others['person late'] = people['late']!.id;
    await me.join(await _room('group'));
    await me.join(await _room('direct', isDirect: true));
    await _room('host');
    await me.join(await _room('gone', isEncrypted: false));
    await me.call('POST', '/rooms/${path(rooms['gone']!)}/leave', {});
    final knocked = await people['owner']!.call('POST', '/createRoom', {
      'preset': 'private_chat',
      'name': 'name-of-owner',
      'initial_state': [
        {
          'type': 'm.room.join_rules',
          'state_key': '',
          'content': {'join_rule': 'knock'},
        },
        ..._about('owner'),
      ],
    });
    rooms['owner'] = knocked['room_id']! as String;
    await me.call('POST', '/knock/${path(rooms['owner']!)}', {});
    for (final name in ['group', 'direct', 'host', 'owner', 'gone']) {
      others['room $name'] = rooms[name]!;
      others['name $name'] = 'name-of-$name';
    }
    for (final name in ['group', 'host', 'owner']) {
      others['about $name'] = 'about-of-$name';
    }
    for (final name in ['group', 'direct']) {
      await talk(name, 'first');
      await me.call(
        'PUT',
        '/user/${path(me.id)}/rooms/${path(rooms[name]!)}/account_data/m.tag',
        {
          'tags': {'u.tag-of-$name': <String, Object?>{}},
        },
      );
      others['tag $name'] = 'tag-of-$name';
      others['text $name'] = 'text-of-$name';
    }
    final mine = '/user/${path(me.id)}/account_data';
    await me.call('PUT', '$mine/m.direct', {
      people['direct']!.id: [rooms['direct']],
    });
    await me.call('PUT', '$mine/org.example.foreign', {'text': 'foreign-data'});
    others['foreign data'] = 'foreign-data';
    await me.call('PUT', '/pushrules/global/room/${path(rooms['group']!)}', {
      'actions': <String>[],
    });
    for (final person in people.values) {
      await _addDevice(person);
    }
  }

  /// Everything that somebody who writes in a chat leaves behind.
  Future<void> talk(String name, String text) async {
    final person = people[name]!;
    final room = rooms[name]!;
    final id = await person.send(room, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'text-of-$name ${me.id} $text',
      'm.mentions': {
        'user_ids': [me.id],
      },
    });
    await person.call('PUT', '/rooms/${path(room)}/typing/${path(person.id)}', {
      'typing': true,
      'timeout': 30000,
    });
    await person.call(
      'POST',
      '/rooms/${path(room)}/receipt/m.read/${path(id)}',
      {},
    );
    await person.request(
      'PUT',
      '/_matrix/client/v3/presence/${path(person.id)}/status',
      {'presence': 'online', 'status_msg': 'status-of-$name'},
    );
    final device =
        (await me.call('GET', '/account/whoami'))['device_id']! as String;
    await person.call('PUT', '/sendToDevice/m.room.encrypted/${name}_$text', {
      'messages': {
        me.id: {
          device: {'ciphertext': 'invented'},
        },
      },
    });
  }

  Future<void> goOn() async {
    await people['friend']!.send(chosen, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'wanted later',
    });
    for (final name in ['group', 'direct']) {
      await talk(name, 'later');
      await _addDevice(people[name]!);
    }
    await people['group']!.call(
      'PUT',
      '/rooms/${path(rooms['group']!)}/state/m.room.topic/',
      {'topic': 'text-of-group'},
    );
    // Invited, accepted elsewhere; declined; left; a new one.
    await me.call('POST', '/rooms/${path(rooms['host']!)}/leave', {});
    await me.call('POST', '/rooms/${path(rooms['direct']!)}/leave', {});
    others['room late'] = await _room('late');
    others['name late'] = 'name-of-late';
    others['about late'] = 'about-of-late';
    await me.join(rooms['late']!);
    final again = await people['host']!.createRoom(
      name: 'name-of-host',
      invite: [me.id],
      state: _about('host'),
    );
    others['room host again'] = again;
    await me.call(
      'PUT',
      '/user/${path(me.id)}/account_data/org.example.foreign',
      {'text': 'foreign-data 2'},
    );
  }
}
