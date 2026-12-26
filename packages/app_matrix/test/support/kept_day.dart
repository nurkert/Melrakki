// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';

import 'disk_search.dart';
import 'fake_device.dart';
import 'fake_server.dart';
import 'kept_vault.dart';
import 'storage.dart';

/// What the words of one kind begin with. A second beginning without any letter
/// of ASCII shows what is written with signs in addresses and in JSON.
enum Word {
  /// Of chats that are never chosen, and of people who are only there.
  never('zqvintel', 'жщвинтел'),

  /// Of the chat that is taken out.
  out('xjwombat', 'фцвомбат'),

  /// Too old after the first night, in the chat that stays.
  old('kwtapir', 'щцтапир'),

  /// Written in the chat that stays, and deleted or sent before the lock.
  gone('bfmarten', 'ъпкуница'),

  /// Written today in the chat that stays.
  fresh('vnbadger', 'юъбарсук');

  const Word(this.plain, this.other);

  final String plain;
  final String other;

  Iterable<Mark> get marks => [Mark('$name plain', plain), Mark(name, other)];
}

/// An invented account for a day: signing in, choosing chats, using them, the
/// night, taking one out. Its server says everything about every chat, whatever
/// it was asked for.
///
/// The same day runs on a device of the user's own, where the same search has
/// to find all of it. There nothing is chosen, taken out or too old.
final class KeptDay {
  KeptDay(this.storage, this.profile, {this.saysAll = true});

  final Storage storage;
  final DeviceProfile profile;

  /// Whether the server says more than it was asked for.
  final bool saysAll;

  static const outRoom = '!xjwombatroom:example.test';
  static const neverRoom = '!zqvintelroom:example.test';
  static const bob = '@bob:example.test';

  final server = FakeServer();
  late MatrixAccount account;

  /// The first morning. The clock of the device only stands still or goes on. It
  /// is a little behind the server, so that whatever comes is from the future:
  /// with the same time, one event more or less would be by chance.
  DateTime now = DateTime.now().subtract(const Duration(minutes: 1));

  /// Everything single that the server or the user has said of chats that are
  /// never chosen. The control has to find each of them.
  final said = <String, Mark>{};

  /// The same for the chat that is taken out.
  final saidOut = <String, Mark>{};

  bool get isWorkplace => profile is WorkplaceProfile;
  MatrixClient get client => account.sdkClient! as MatrixClient;

  final _devices = {
    for (final word in [Word.never, Word.out])
      word: FakeDevice('@${word.plain}person:example.test', '${word.plain}dev'),
    Word.fresh: FakeDevice(bob, 'BOBSPHONE'),
  };

  Future<void> open() async {
    account = await storage.openAccount(
      profile: profile,
      httpClient: server,
      now: () => now,
    );
  }

  Future<void> settled() => settle(server, client);

  Map<String, Object?> _at(Duration ago, Map<String, Object?> event) => {
    ...event,
    'origin_server_ts': now.subtract(ago).millisecondsSinceEpoch,
  };

  /// Whoever writes in the chat of [word].
  Map<String, Object?> _personOf(Word word) {
    if (word == Word.old) return member(bob, name: 'Bob');
    final person = '@${word.plain}person:example.test';
    return event(
      'm.room.member',
      {
        'membership': 'join',
        'displayname': '${word.other}face',
        'avatar_url': 'mxc://example.test/${word.plain}avatar',
      },
      sender: person,
      stateKey: person,
    );
  }

  /// Everything that a chat can bring, with the beginnings of [word] in all of
  /// it, and the marks that say so.
  (Map<String, Object?>, List<Mark>) _chat(
    Word word,
    String id, {
    required SharedSession? session,
  }) {
    final Word(:plain, :other) = word;
    final person = '@${plain}person:example.test';
    final marks = [
      Mark('${word.name} face', '${other}face'),
      Mark('${word.name} avatar', '${plain}avatar'),
    ];
    String of(String what, {bool isOther = false}) {
      final text = '${isOther ? other : plain}$what';
      marks.add(Mark('${word.name} $what', text));
      return text;
    }

    final message = event('m.room.message', {
      'msgtype': 'm.text',
      'body': '${of('text')} ${of('mots', isOther: true)}',
      'format': 'org.matrix.custom.html',
      'formatted_body':
          '<a href="https://matrix.to/#/${Uri.encodeComponent('@${of('told', isOther: true)}:example.test')}">x</a>',
      'm.url_previews': [
        {
          'matrix:matched_url': 'https://example.org/',
          'og:title': of('preview'),
        },
      ],
    }, sender: person);
    final content = <String, Object?>{
      'summary': {
        'm.heroes': [person],
        'm.joined_member_count': 2,
      },
      'state': {
        'events': [
          event('m.room.create', {}, sender: person, stateKey: ''),
          member(userId, name: 'Alice'),
          _personOf(word),
          event(
            'm.room.name',
            {'name': of('name', isOther: true)},
            sender: person,
            stateKey: '',
          ),
          event(
            'm.room.topic',
            {'topic': of('topic')},
            sender: person,
            stateKey: '',
          ),
          event(
            'org.example.state',
            {'text': of('state')},
            sender: person,
            stateKey: of('key'),
          ),
          if (session != null) encryption(),
        ],
      },
      'timeline': {
        'events': [
          message,
          reaction(message['event_id'], of('reaction'), sender: person),
          reply(message['event_id'], of('answer'), sender: person),
          edit(message['event_id'], of('edit'), sender: person),
          event('m.room.message', {
            'msgtype': 'm.file',
            'body': of('caption'),
            'filename': of('file'),
            'url': 'mxc://example.test/$plain',
          }, sender: person),
          event('m.sticker', {
            'body': of('sticker'),
            'info': <String, Object?>{},
            'url': 'mxc://example.test/${of('drawn')}',
          }, sender: person),
          if (session != null)
            session.message(of('sealed'), sender: person)
          else
            text(of('open'), sender: person),
        ],
        'limited': true,
        'prev_batch': of('batch'),
      },
      'ephemeral': {
        'events': [
          {
            'type': 'm.receipt',
            'content': {
              '\$${of('receipt')}': {
                'm.read': {
                  person: {'ts': 1},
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
              'tags': {'u.${of('tag')}': <String, Object?>{}},
            },
          },
        ],
      },
    };
    marks
      ..add(Mark('${word.name} person', '${plain}person'))
      ..add(Mark('${word.name} room', id.substring(1)));
    return (content, marks);
  }

  /// The chat that stays, with what is too old after the first night.
  Map<String, Object?> _staying() => {
    'state': {
      'events': [
        event('m.room.create', {}, stateKey: ''),
        member(userId, name: 'Alice'),
        member(bob, name: 'Bob'),
      ],
    },
    'timeline': {
      'events': [
        _at(
          const Duration(hours: 20),
          text('${Word.old.plain} ${Word.old.other}', sender: bob),
        ),
        text('${Word.fresh.plain} ${Word.fresh.other}', sender: bob),
      ],
      'limited': false,
      'prev_batch': 'before',
    },
  };

  late final Map<String, Object?> _outChat;
  late final Map<String, Object?> _neverChat;
  late final Map<String, Object?> _stayingChat = {
    ..._staying(),
    'account_data': {
      'events': [
        {
          'type': 'm.tag',
          'content': {
            'tags': <String, Object?>{},
            // The same into what is taken.
            if (saysAll) 'note': '${Word.never.plain}beside',
          },
        },
        // Other apps note anything there, also about other chats.
        if (saysAll)
          {
            'type': 'org.example.foreign',
            'content': {'text': '${Word.never.plain}aside'},
          },
      ],
    },
  };
  late final Map<Word, SharedSession> _sessions = {
    for (final word in [Word.never, Word.out])
      word: _devices[word]!.newSession(),
  };

  Map<String, Object?> _direct() => {
    bob: [roomId],
    '@${Word.out.plain}person:example.test': [outRoom],
    if (saysAll) '@${Word.never.plain}person:example.test': [neverRoom],
  };

  Map<String, Object?> _rules() => {
    'global': {
      'room': [
        for (final id in [roomId, outRoom, if (saysAll) neverRoom])
          {
            'rule_id': id,
            'default': false,
            'enabled': true,
            'actions': <Object?>[],
          },
      ],
    },
  };

  void _say(Word word, String what, {bool isOther = false}) {
    final mark = Mark(
      '${word.name} $what',
      '${isOther ? word.other : word.plain}$what',
    );
    (word == Word.never ? said : saidOut)[mark.name] = mark;
  }

  /// What the server says beside the chats: invitations, requests, people,
  /// lists and keys.
  Map<String, Object?> _around() {
    const word = Word.never;
    final Word(:plain, :other) = word;
    for (final what in const [
      'invited', 'inviter', 'status', 'foreign', 'pattern', 'asked', //
      'aside', 'beside',
    ]) {
      _say(word, what);
    }
    _say(word, 'invitation', isOther: true);
    _say(word, 'request', isOther: true);
    final inviter = '@${plain}inviter:example.test';
    return {
      'rooms': {
        'invite': {
          '!${plain}invited:example.test': {
            'invite_state': {
              'events': [
                event(
                  'm.room.name',
                  {'name': '${other}invitation'},
                  sender: inviter,
                  stateKey: '',
                ),
                event(
                  'm.room.member',
                  {'membership': 'invite'},
                  sender: inviter,
                  stateKey: userId,
                ),
              ],
            },
          },
        },
        'knock': {
          '!${plain}asked:example.test': {
            'knock_state': {
              'events': [
                event(
                  'm.room.name',
                  {'name': '${other}request'},
                  sender: inviter,
                  stateKey: '',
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
            'sender': '@${plain}person:example.test',
            'content': {'presence': 'online', 'status_msg': '${plain}status'},
          },
        ],
      },
      'account_data': {
        'events': [
          {
            'type': 'org.example.foreign',
            'content': {'text': '${plain}foreign'},
          },
          {'type': 'm.direct', 'content': _direct()},
          {
            'type': 'm.push_rules',
            'content': {
              'global': {
                ...(_rules()['global']! as Map<String, Object?>),
                'override': [
                  {
                    'rule_id': 'invented',
                    'default': false,
                    'enabled': true,
                    'actions': <Object?>[],
                    'conditions': [
                      {
                        'kind': 'event_match',
                        'key': 'room_id',
                        'pattern': '!${plain}pattern:example.test',
                      },
                    ],
                  },
                ],
              },
            },
          },
        ],
      },
    };
  }

  Map<String, Object?>? _filterOf(Call call) =>
      switch (call.url.queryParameters['filter']) {
        final String filter when filter.startsWith('{') =>
          jsonDecode(filter) as Map<String, Object?>,
        _ => null,
      };

  void _answer() {
    final all = {
      roomId: () => _stayingChat,
      outRoom: () => _outChat,
      if (saysAll) neverRoom: () => _neverChat,
    };
    final answers = server.overrides;
    // For the names, and for a chat that is added.
    answers['/sync'] = (call) {
      final filter = _filterOf(call);
      if (filter == null) return null;
      final rooms = (filter['room']! as Map)['rooms'] as List?;
      return (
        200,
        {
          'next_batch': 'aside',
          'rooms': {
            'join': {
              for (final MapEntry(:key, :value) in all.entries)
                if (saysAll || (rooms?.contains(key) ?? true)) key: value(),
            },
          },
          'account_data': {
            'events': [
              {'type': 'm.direct', 'content': _direct()},
            ],
          },
        },
      );
    };
    answers['/user/${Uri.encodeComponent(userId)}/account_data/'] = (call) =>
        switch (call.path.split('/').last) {
          'm.direct' => (200, _direct()),
          'm.push_rules' => (200, _rules()),
          _ => null,
        };
    // Tells of people who were not asked for.
    answers['/keys/query'] = (_) => (
      200,
      {
        'device_keys': {
          for (final MapEntry(key: word, value: device) in _devices.entries)
            if (saysAll || word != Word.never)
              device.user: {device.id: device.keys()},
        },
      },
    );
    answers['/user_directory/search'] = (_) => (
      200,
      {
        'results': [
          {
            'user_id': '@${Word.never.plain}found:example.test',
            'display_name': '${Word.never.other}found',
          },
        ],
      },
    );
    answers['/_matrix/client/v1/room_summary/'] = (_) => (
      200,
      {
        'room_id': '!${Word.never.plain}seen:example.test',
        'name': '${Word.never.other}seen',
        'topic': '${Word.never.plain}seen',
        'join_rule': 'knock',
      },
    );
    answers['/knock/'] = (_) =>
        (200, {'room_id': '!${Word.never.plain}wished:example.test'});
    // Older messages, and with them people and chats nobody asked for.
    for (final (id, word) in [
      (roomId, Word.old),
      (outRoom, Word.out),
      (neverRoom, Word.never),
    ]) {
      answers['/rooms/${Uri.encodeComponent(id)}/messages'] = (_) => (
        200,
        {
          'start': 'before',
          'chunk': [
            _at(
              const Duration(hours: 21),
              text('${word.plain}history', sender: bob),
            ),
            if (word != Word.old)
              text(
                '${word.plain}earlier',
                sender: '@${word.plain}person:example.test',
              ),
          ],
          'state': [_personOf(word)],
        },
      );
      answers['/rooms/${Uri.encodeComponent(id)}/members'] = (_) => (
        200,
        {
          'chunk': [member(userId, name: 'Alice'), _personOf(word)],
        },
      );
    }
    for (final word in [Word.never, Word.out]) {
      server.files['mxc://example.test/${word.plain}'] = utf8.encode(
        '${word.plain}inside ' * 30000,
      );
    }
  }

  void _sayKeys() {
    for (final MapEntry(key: word, value: session) in _sessions.entries) {
      if (word == Word.never && !saysAll) continue;
      _devices[word]!.share(
        session,
        server,
        chat: word == Word.never ? neverRoom : outRoom,
      );
    }
  }

  /// Signs in. The server already says everything with its first answer.
  Future<void> signIn() async {
    final (out, outMarks) = _chat(
      Word.out,
      outRoom,
      session: _sessions[Word.out],
    );
    final (never, neverMarks) = _chat(
      Word.never,
      neverRoom,
      session: _sessions[Word.never],
    );
    _outChat = out;
    _neverChat = never;
    for (final (word, marks, all) in [
      (Word.never, neverMarks, said),
      (Word.out, outMarks, saidOut),
    ]) {
      for (final mark in [
        ...marks,
        Mark('${word.name} device', '${word.plain}dev'),
        Mark.bytes(
          '${word.name} key',
          base64Decode(base64.normalize(_sessions[word]!.id)),
        ),
      ]) {
        all[mark.name] = mark;
      }
    }
    _answer();
    if (saysAll) server.push(_all());
    await account.signInTo(server);
    _sayKeys();
    await settled();
  }

  Map<String, Object?> _all() {
    final around = _around();
    return {
      ...around,
      'rooms': {
        ...around['rooms']! as Map<String, Object?>,
        'join': {
          roomId: _stayingChat,
          outRoom: _outChat,
          neverRoom: _neverChat,
        },
      },
      'device_lists': {
        'changed': [for (final device in _devices.values) device.user],
      },
    };
  }

  /// Reads the names, chooses two chats and gets the news of all of them.
  Future<void> choose() async {
    if (account.keptChats case final kept?) {
      await kept.available();
      await kept.add(roomId);
      await kept.add(outRoom);
    }
    if (saysAll || !isWorkplace) server.push(_all());
    _sayKeys();
    await settled();
    ownIds = [
      client.deviceID!,
      client.identityKey,
      client.fingerprintKey,
      client.homeserver!.host,
    ];
    await client.updateUserDeviceKeys(
      additionalUsers: {for (final d in _devices.values) d.user},
    );
    await settled();
    await storage.isIndexed(account);
  }

  /// What somebody does in [chat] on a day, each with a mark of [word].
  Future<void> _use(String chat, Word word) async {
    String of(String what) {
      if (word == Word.never || word == Word.out) _say(word, what);
      return '${word.plain}$what';
    }

    final timeline = await account.openTimeline(chat);
    await timeline.loadOlder();
    if (word != Word.fresh) {
      _say(word, 'history');
      _say(word, 'earlier');
    }
    await timeline.send(of('sent'));
    await timeline.message('${word.plain}sent', Delivery.sent);
    await timeline.attachments.send([
      NewAttachment(
        kind: AttachmentKind.file,
        name: '${of('mine')}.txt',
        bytes: Stream.value(utf8.encode('${of('content')} ' * 30000)),
      ),
    ]);
    // Otherwise the server refuses it below, or not, by chance.
    await timeline.shows(
      (s) => s.messages.any(
        (m) =>
            m.delivery == Delivery.sent &&
            switch (m.content) {
              AttachmentContent(:final name) => name == '${word.plain}mine.txt',
              _ => false,
            },
      ),
    );
    // Their file, opened, so that it is stored.
    for (final message in timeline.state.messages) {
      if (message.content case AttachmentContent(:final name)
          when name == '${word.plain}file') {
        _say(word, 'inside');
        final file = await timeline.attachments.load(
          message.id,
          AttachmentPart.full,
        );
        final all = await file!.readAll();
        if (!latin1.decode(all).contains('${word.plain}inside')) {
          throw StateError('not the file');
        }
      }
    }
    // What cannot be sent now, and what waits in the field.
    server.overrides['/rooms/${Uri.encodeComponent(chat)}/send/'] = (_) =>
        (502, <String, Object?>{});
    await timeline.send(of('unsent'));
    await timeline.attachments.send([
      NewAttachment(
        kind: AttachmentKind.file,
        name: '${of('waiting')}.txt',
        bytes: Stream.value(utf8.encode('${of('withheld')} ' * 30000)),
      ),
    ]);
    await account.saveDraft(chat, Draft(of('draft')));
    await account.saveLaneNote(chat, _lane(of('lane'), of('finished')));
    await timeline.setTyping(true);
    await account.markRead(chat, tellOthers: true);
    await timeline.close();
    final settings = await account.openSettings(chat);
    await settings.close();
  }

  static LaneNote _lane(String root, String last) => LaneNote(
    LaneId(LaneKind.thread, '\$$root'),
    column: 1,
    finishedAfter: '\$$last',
  );

  /// The day after: the user reads, writes, looks for something and looks at
  /// what is not here, and the server goes on saying everything.
  Future<void> use() async {
    await _use(roomId, Word.fresh);
    await _use(outRoom, Word.out);
    // On a workplace device there is no such chat to open.
    if (!isWorkplace) await _use(neverRoom, Word.never);
    final plain = Word.never.plain;
    await account.directory.findPeople('${plain}found');
    final link = RoomLink('#${plain}wished:example.test');
    await account.directory.preview(link);
    // Refused on a workplace device, as the answer would be an invitation.
    await account.directory
        .askToJoin(link)
        .then(
          (_) {},
          onError: (Object e) {
            if (!isWorkplace) throw e;
          },
        );
    _say(Word.never, 'wished');
    await account.search.find(SearchQuery(plain));
    if (account.keptChats case final kept?) {
      await kept.available();
      // As the field of a chat does that closes too late.
      await account
          .saveDraft(neverRoom, Draft('${plain}draft'))
          .then((_) {}, onError: (_) {});
      await account.saveLaneNote(
        neverRoom,
        _lane('${plain}lane', '${plain}finished'),
      );
    }
    if (saysAll || !isWorkplace) server.push(_all());
    _sayKeys();
    await settled();
    await storage.isIndexed(account);
  }

  /// Others and the user write in the chat that stays, and think better of it.
  Future<void> regret(void Function() onWritten) async {
    final word = '${Word.gone.plain} ${Word.gone.other}';
    final theirs = text(word, sender: bob);
    server.pushRoom(timeline: [theirs]);
    await settled();
    await account.saveDraft(roomId, Draft(word), isUrgent: true);
    await storage.isIndexed(account);
    onWritten();
    await account.saveDraft(roomId, null, isUrgent: true);
    server.pushRoom(
      timeline: [
        event('m.room.redaction', {'redacts': theirs['event_id']}, sender: bob)
          ..['redacts'] = theirs['event_id'],
      ],
    );
    await settled();
    await storage.isIndexed(account);
  }

  Future<void> close() => account.close();

  /// Ten hours later it is opened again.
  Future<void> wakeUp() async {
    now = now.add(const Duration(hours: 10));
    await open();
    await account.reaches(AccountState.online);
    await settled();
    await storage.isIndexed(account);
  }

  /// Nothing is taken out on a device of the user's own.
  Future<void> takeOut() async {
    await account.keptChats?.remove(outRoom, loseUnsent: true);
  }

  /// The server goes on about everything.
  Future<void> goOn() async {
    if (saysAll || !isWorkplace) server.push(_all());
    _sayKeys();
    await settled();
    await storage.isIndexed(account);
  }

  /// What names the session itself. Set by [choose].
  late final List<String> ownIds;

  /// Another device signs this one out.
  Future<void> end() async {
    server.endSession(soft: false);
    await account.reaches(AccountState.ended);
  }
}
