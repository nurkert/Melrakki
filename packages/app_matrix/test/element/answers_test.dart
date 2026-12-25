// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// What Element Web makes of events that we have to choose the form of. These
/// are findings, not wishes: when a new version answers differently, the plan
/// has to be looked at again.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  Future<Client> carolWithIdentity() async {
    final carol = await otherDevice(await register('carol'));
    addTearDown(carol.dispose);
    await carol.initCryptoIdentity();
    return carol;
  }

  Future<Room> newRoom(
    Client from,
    String name, {
    required List<String> people,
    bool isEncrypted = true,
    bool isDirect = false,
  }) async {
    final id = await from.createRoom(
      name: name,
      invite: [for (final person in people) UserId(person)],
      isDirect: isDirect,
      preset: CreateRoomPreset.privateChat,
      initialState: [
        if (isEncrypted)
          StateEvent(
            type: EventTypes.Encryption,
            stateKey: '',
            content: {'algorithm': 'm.megolm.v1.aes-sha2'},
          ),
      ],
    );
    await from.waitForRoomInSync(id, join: true);
    return from.getRoomById(id)!;
  }

  /// Uploads the picture encrypted and returns what stands for it in a message.
  Future<Map<String, Object?>> encryptedPicture(Client client) async {
    final bytes = base64Decode(pictureWithPlace);
    final file = await MatrixFile(bytes: bytes, name: 'p').encrypt();
    final uri = await client.uploadContent(file.data);
    return {
      'url': '$uri',
      'v': 'v2',
      'key': {
        'alg': 'A256CTR',
        'ext': true,
        'k': file.k,
        'key_ops': ['encrypt', 'decrypt'],
        'kty': 'oct',
      },
      'iv': file.iv,
      'hashes': {'sha256': file.sha256},
    };
  }

  test('a sticker with only an encrypted file is shown', () async {
    final carol = await carolWithIdentity();
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    final room = await newRoom(carol, 'Stickers', people: [idOf(dan)]);
    await element.openChat(room.id.toString());
    final file = await encryptedPicture(carol);
    for (final (type, name) in [
      ('m.sticker', 'an invented sticker'),
      ('m.room.message', 'an invented picture'),
    ]) {
      final id = await room.sendEvent({
        if (type == 'm.room.message') 'msgtype': 'm.image',
        'body': name,
        'info': {'w': 900, 'h': 600, 'mimetype': 'image/png'},
        'file': file,
      }, type: type);
      final shown = await element.shows(
        name,
        (message) => message.id == id && message.pictures.isNotEmpty,
      );
      // Decrypted there, in its full size.
      expect(shown.pictures.single, {
        'name': name,
        'width': 900,
        'height': 600,
        'source': 'blob',
      });
    }
  });

  for (final isOffered in [true, false]) {
    final where = isOffered ? 'that makes previews' : 'that makes none';
    test('previews inside a message, with a homeserver $where', () async {
      final carol = await carolWithIdentity();
      final dan = await register('dan');
      final element = await ElementWeb.start();
      await element.signIn(dan);
      if (isOffered) {
        await element.offerPreviews();
        await element.reload();
      }
      final file = await encryptedPicture(carol);
      final open = await carol.uploadContent(base64Decode(pictureWithPlace));

      Object entry(String link, String name, {required bool isEncrypted}) => {
        'matched_url': link,
        'og:title': 'An invented page',
        'og:image:width': 900,
        'og:image:height': 600,
        'og:image:type': 'image/png',
        if (!isEncrypted) 'og:image': '$open',
        if (isEncrypted)
          name == _oldName
                  ? 'beeper:image:encryption'
                  : 'matrix:image:encryption':
              file,
      };

      for (final isSwitchedOn in [false, true]) {
        if (isSwitchedOn) {
          await element.switchOn(
            settings: ['urlPreviewsEnabled_e2ee'],
            experiments: ['feature_msc4095_url_preview_bundle'],
          );
        }
        for (final isEncrypted in [true, false]) {
          final chat =
              '${isSwitchedOn ? 'on' : 'off'}-${isEncrypted ? 'encrypted' : 'open'}';
          final room = await newRoom(
            carol,
            chat,
            people: [idOf(dan)],
            isEncrypted: isEncrypted,
          );
          await element.openChat(room.id.toString());
          final messages = <String, String>{};
          for (final MapEntry(key: kind, value: names) in _lists.entries) {
            // Nobody listens there, and the homeserver refuses to ask.
            final link = _link(chat, kind);
            messages[kind] = await room
                .sendEvent({
                  'msgtype': 'm.text',
                  'body': 'see $link',
                  for (final name in names)
                    name: [
                      if (kind.startsWith('full'))
                        entry(link, name, isEncrypted: isEncrypted),
                    ],
                })
                .then((id) => id!);
          }
          await element.shows(
            'the last link of $chat',
            (message) => message.id == messages.values.last,
          );
          final wanted = [
            // Only the old name is read, and only after an experiment was
            // switched on.
            if (isSwitchedOn) ...['full, old name', 'full, both names'],
          ];
          // Element loads an encrypted picture only when the homeserver says
          // that it makes previews itself.
          final pictures = isEncrypted && !isOffered ? 0 : 1;
          for (final kind in wanted) {
            await element.shows(
              'the preview of $chat, $kind',
              (message) =>
                  message.id == messages[kind] &&
                  message.text.contains('An invented page') &&
                  message.pictures.length == pictures,
            );
          }
          // Also what must not come has had its time.
          await Future<void>.delayed(const Duration(seconds: 4));

          final shown = <String>{};
          final asked = <String>{};
          for (final message in await element.readTimeline()) {
            final kind = messages.entries
                .where((entry) => entry.value == message.id)
                .firstOrNull
                ?.key;
            if (kind == null) continue;
            if (message.text.contains('An invented page')) {
              shown.add(kind);
              expect(message.pictures, hasLength(pictures), reason: chat);
            }
            final page = _link(chat, kind).split('/').last;
            if (await element.calls(page) > 0) asked.add(kind);
          }
          expect(shown, wanted.toSet(), reason: chat);
          // An empty list is respected without the experiment too, but again
          // only under its old name. In an encrypted chat nobody is asked.
          expect(asked, {
            if (isOffered && !isEncrypted) ...{
              'none',
              'empty, new name',
              'full, new name',
              if (!isSwitchedOn) ...['full, old name', 'full, both names'],
            },
          }, reason: chat);
        }
      }
    });
  }

  test('which votes of a poll count', () async {
    final [paul, p, q, r] = [
      for (final name in ['paul', 'p', 'q', 'r']) await RawUser.signUp(name),
    ];
    final voters = {'p': p, 'q': q, 'r': r, 'paul': paul};
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    await element.takeTimesFrom('test.time');
    final room = await paul.createRoom(
      name: 'Polls',
      invite: [idOf(dan), p.id, q.id, r.id],
    );
    for (final voter in [p, q, r]) {
      await voter.join(room);
    }
    await element.openChat(room);

    final polls = <String, String>{};
    Future<Map<String, int>> countsOf(String name) async {
      final shown = await element.shows(
        name,
        (message) => message.id == polls[name] && message.counts.isNotEmpty,
      );
      return shown.counts;
    }

    final live = <String, Map<String, int>>{};
    for (final MapEntry(key: name, value: poll) in _polls.entries) {
      polls[name] = await paul.send(room, 'org.matrix.msc3381.poll.start', {
        'test.time': _start,
        ..._pollStart(name, most: poll.most),
      });
      await element.shows(name, (message) => message.id == polls[name]);
      final relation = {'rel_type': 'm.reference', 'event_id': polls[name]};
      final ids = [
        for (final (voter, answers, time) in poll.events)
          await voters[voter]!.send(
            room,
            'org.matrix.msc3381.poll.${answers == null ? 'end' : 'response'}',
            {
              'test.time': _start + time,
              'm.relates_to': relation,
              if (answers == null) ...{
                'org.matrix.msc1767.text': 'The end',
                'org.matrix.msc3381.poll.end': <String, Object?>{},
              } else
                'org.matrix.msc3381.poll.response': {'answers': answers},
            },
          ),
      ];
      if (poll.deleted case final deleted?) {
        await voters[poll.events[deleted].$1]!.redact(room, ids[deleted]);
      }
      final last = 'after $name';
      await paul.send(room, 'm.room.message', {
        'msgtype': 'm.text',
        'body': last,
      });
      await element.message(last);
      live[name] = await countsOf(name);
    }
    expect(live, {
      for (final MapEntry(key: name, value: poll) in _polls.entries)
        name: _choices(poll.live ?? poll.byRule!),
    });

    // This version forgets the votes of polls among the newest messages when it
    // is started again, so others have to follow them.
    for (var i = 0; i < 30; i++) {
      await paul.send(room, 'm.room.message', {
        'msgtype': 'm.text',
        'body': 'message $i',
      });
    }
    await element.message('message 29');
    await element.reload();
    await element.openChat(room);
    expect(
      {for (final name in _polls.keys) name: await countsOf(name)},
      {
        for (final MapEntry(key: name, value: poll) in _polls.entries)
          name: _choices(poll.afterRestart ?? poll.live ?? poll.byRule!),
      },
    );
  });

  test('only the server counts encrypted votes as unread', () async {
    final carol = await carolWithIdentity();
    final dan = await RawUser.signUp('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan.name);

    // Synapse repeats its answer to the same question.
    var asked = 0;
    Future<int> count(Room room) async {
      final sync = await dan.call('GET', '/sync?timeout=${asked++}');
      final joined = (sync['rooms']! as Map<String, Object?>)['join'];
      final json = (joined! as Map<String, Object?>)['${room.id}'];
      final counts = (json! as Map<String, Object?>)['unread_notifications'];
      return (counts! as Map<String, Object?>)['notification_count']! as int;
    }

    for (final isDirect in [true, false]) {
      for (final isEncrypted in [true, false]) {
        final name =
            '${isDirect ? 'direct' : 'group'}, ${isEncrypted ? 'encrypted' : 'open'}';
        final room = await newRoom(
          carol,
          name,
          people: [dan.id],
          isEncrypted: isEncrypted,
          isDirect: isDirect,
        );
        await dan.join(room.id.toString());
        await eventually(
          'Dan in $name',
          () async => room.summary.mJoinedMemberCount == 2 ? true : null,
        );
        final counts = [await count(room)];
        final poll = await room.sendEvent(
          _pollStart(name, most: 1),
          type: 'org.matrix.msc3381.poll.start',
        );
        counts.add(await count(room));
        final relation = {'rel_type': 'm.reference', 'event_id': poll};
        for (final answer in ['a', 'b', 'a']) {
          await room.sendEvent({
            'm.relates_to': relation,
            'org.matrix.msc3381.poll.response': {
              'answers': [answer],
            },
          }, type: 'org.matrix.msc3381.poll.response');
          counts.add(await count(room));
        }
        await room.sendEvent({
          'm.relates_to': relation,
          'org.matrix.msc1767.text': 'The end',
          'org.matrix.msc3381.poll.end': <String, Object?>{},
        }, type: 'org.matrix.msc3381.poll.end');
        counts.add(await count(room));
        await room.sendTextEvent('an ordinary message');
        counts.add(await count(room));
        // Start, poll, three votes, end, message.
        if (isEncrypted) {
          // Nearly always by one, but Synapse has also been seen to count two.
          for (final (i, count) in counts.skip(1).indexed) {
            expect(count, greaterThan(counts[i]), reason: '$name $counts');
          }
        } else {
          expect(counts, [0, 0, 0, 0, 0, 0, 1], reason: name);
        }
        // Element counts what it has decrypted.
        final there = await eventually(
          '$name in the list of Element',
          () async {
            final unread = (await element.unread())[name];
            return unread == 0 ? null : unread;
          },
        );
        expect(there, 1, reason: name);
      }
    }
  });
}

String idOf(String name) => '@$name:localhost';

/// Its last part contains nothing that an address would write differently.
String _link(String chat, String kind) =>
    'http://127.0.0.1:9/$chat-${kind.replaceAll(RegExp('[, ]+'), '-')}';

const _oldName = 'com.beeper.linkpreviews';

/// Under which names a message has a list of previews.
const _lists = {
  'none': <String>[],
  'empty, new name': ['m.url_previews'],
  'empty, old name': [_oldName],
  'empty, both names': ['m.url_previews', _oldName],
  'full, new name': ['m.url_previews'],
  'full, old name': [_oldName],
  'full, both names': ['m.url_previews', _oldName],
};

Map<String, Object?> _pollStart(String question, {required int most}) => {
  'org.matrix.msc1767.text': question,
  'org.matrix.msc3381.poll.start': {
    'kind': 'org.matrix.msc3381.poll.disclosed',
    'max_selections': most,
    'question': {'org.matrix.msc1767.text': question},
    'answers': [
      for (final id in ['a', 'b', 'c'])
        {'id': id, 'org.matrix.msc1767.text': id.toUpperCase()},
    ],
  },
};

/// The votes for A, B and C.
Map<String, int> _choices((int, int, int) votes) => {
  'A': votes.$1,
  'B': votes.$2,
  'C': votes.$3,
};

/// An invented moment. The times of the polls count from it.
const _start = 1766000000000;

/// Who sent which answers when, in the order of sending. Nothing instead of the
/// answers is an end, and [deleted] is the place of what is deleted at last.
/// [byRule] is the result by the rules of the plan; the others say where Element
/// differs, as long as it runs and after it was started again.
typedef _Poll = ({
  int most,
  List<(String, List<String>?, int)> events,
  int? deleted,
  (int, int, int)? byRule,
  (int, int, int)? live,
  (int, int, int)? afterRestart,
});

_Poll _poll(
  List<(String, List<String>?, int)> events, {
  required (int, int, int)? byRule,
  int most = 1,
  int? deleted,
  (int, int, int)? live,
  (int, int, int)? afterRestart,
}) => (
  most: most,
  events: events,
  deleted: deleted,
  byRule: byRule,
  live: live,
  afterRestart: afterRestart,
);

final Map<String, _Poll> _polls = {
  'after the end': _poll(
    [
      ('p', ['a'], 10),
      ('paul', null, 100),
      ('q', ['b'], 101),
      ('p', ['b'], 102),
    ],
    byRule: (1, 0, 0),
  ),
  'at the time of the end': _poll(
    [
      ('p', ['a'], 10),
      ('q', ['b'], 100),
      ('paul', null, 100),
    ],
    byRule: (1, 1, 0),
  ),
  'the newer one came first': _poll(
    [
      ('p', ['b'], 50),
      ('p', ['a'], 40),
      ('paul', null, 100),
    ],
    byRule: (0, 1, 0),
  ),
  // By our rule the smaller ID wins, which nobody knows before.
  'two at the same time': _poll(
    [
      ('p', ['a'], 50),
      ('p', ['b'], 50),
      ('paul', null, 100),
    ],
    byRule: null,
    live: (1, 0, 0),
    afterRestart: (0, 1, 0),
  ),
  'an unknown answer': _poll(
    [
      ('p', ['a'], 10),
      ('q', ['b'], 10),
      ('p', ['x'], 20),
      ('paul', null, 100),
    ],
    byRule: (0, 1, 0),
  ),
  'no answer': _poll(
    [
      ('p', ['a'], 10),
      ('q', ['b'], 10),
      ('p', [], 20),
      ('paul', null, 100),
    ],
    byRule: (0, 1, 0),
  ),
  'more than allowed': _poll(
    [
      ('p', ['a', 'b'], 10),
      ('paul', null, 100),
    ],
    byRule: (1, 0, 0),
  ),
  'an unknown one too many': _poll(
    [
      ('p', ['a', 'x'], 10),
      ('q', ['b'], 10),
      ('paul', null, 100),
    ],
    byRule: (1, 1, 0),
    live: (0, 1, 0),
  ),
  'the same twice': _poll(
    [
      ('p', ['a', 'a'], 10),
      ('q', ['a', 'b'], 10),
      ('paul', null, 100),
    ],
    most: 2,
    byRule: (2, 1, 0),
    live: (3, 1, 0),
  ),
  'deleted': _poll(
    [
      ('p', ['a'], 10),
      ('p', ['b'], 20),
      ('paul', null, 100),
    ],
    deleted: 1,
    byRule: (1, 0, 0),
  ),
  // Started again, it takes the last end instead of the first.
  'two ends': _poll(
    [
      ('p', ['a'], 10),
      ('paul', null, 100),
      ('q', ['b'], 150),
      ('paul', null, 200),
    ],
    byRule: (1, 0, 0),
    afterRestart: (1, 1, 0),
  ),
  'an end by somebody else': _poll(
    [
      ('p', ['a'], 10),
      ('q', null, 50),
      ('r', ['b'], 60),
      ('paul', null, 100),
    ],
    byRule: (1, 1, 0),
  ),
};
