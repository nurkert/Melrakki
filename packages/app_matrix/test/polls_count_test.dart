// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Many random polls, each sent in some order and by some way, and counted a
// second time by support/plain_polls.dart.
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/plain_polls.dart';
import 'support/storage.dart';

const _bob = '@bob:example.test';
const _carol = '@carol:example.test';
const _dave = '@dave:example.test';
const _moderator = '@mia:example.test';
const _gone = '@gone:example.test';
const _ignored = '@ivan:example.test';
const _people = [_bob, _carol, _dave, _moderator, _gone, _ignored, userId];

const _old = 'org.matrix.msc3381.poll';
const _text = 'org.matrix.msc1767.text';
final _relations = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
final _start = DateTime.now().millisecondsSinceEpoch - 3600000;

void main() {
  setUpAll(loadLibrary);

  test('random polls count as by the text of the proposal', () async {
    final server = FakeServer();
    final storage = await Storage.temporary();
    final MatrixAccount account = await storage.openAccount(httpClient: server);
    addTearDown(() async {
      await account.close();
      storage.delete();
    });
    await account.signInTo(server);
    await account.receiveChat(
      server,
      [encryption(), text('begin', sender: _bob)],
      state: [
        for (final who in _people)
          if (who != userId) member(who, name: who.substring(1, 4)),
        event('m.room.power_levels', {
          'users': {_moderator: 50},
        }, stateKey: ''),
        {
          ...member(_gone, name: 'Gone'),
          'content': {'membership': 'leave'},
        },
      ],
    );
    server.pushAccountDataOfAll('m.ignored_user_list', {
      'ignored_users': {_ignored: <String, Object?>{}},
    });
    final timeline = await account.openTimeline(roomId);
    final sessions = {
      for (final who in _people)
        if (who != userId) who: FakeDevice(who, 'PHONE').shareSession(server),
    };

    final random = Random(20261225);
    T one<T>(List<T> from) => from[random.nextInt(from.length)];
    var ended = 0, changed = 0, late = 0, taken = 0;
    for (var round = 0; round < 250; round++) {
      final isClearPoll = random.nextInt(3) == 0;
      final sent = <SeenEvent>[];
      final json = <String, Map<String, Object?>>{};

      SeenEvent send(
        String kind,
        String sender,
        int time,
        Map<String, Object?> content, {
        Map<String, Object?>? relation,
        required bool isClear,
        required bool isStable,
      }) {
        final type = isStable ? 'm.poll.$kind' : '$_old.$kind';
        final session = isClear ? null : sessions[sender];
        final made = {
          ...session == null
              ? event(type, {
                  ...content,
                  'm.relates_to': ?relation,
                }, sender: sender)
              : session.hide(type, content, sender: sender, relation: relation),
          'origin_server_ts': _start + time * 1000,
        };
        final id = made['event_id']! as String;
        json[id] = made;
        final seen = SeenEvent(id, sender, type, _start + time * 1000, {
          ...content,
          'm.relates_to': ?relation,
        }, isClear: session == null);
        sent.add(seen);
        return seen;
      }

      Map<String, Object?> pollContent(String question) {
        final isStable = random.nextBool();
        return {
          isStable ? 'm.poll' : '$_old.start': {
            'question': isStable
                ? {
                    'm.text': [
                      {'body': question},
                    ],
                  }
                : {_text: question},
            'kind': one(['m.disclosed', '$_old.disclosed']),
            if (random.nextInt(4) > 0) 'max_selections': 1 + random.nextInt(4),
            'answers': [
              for (final id in ['a', 'b', 'c'].take(1 + random.nextInt(3)))
                isStable
                    ? {
                        'm.id': id,
                        'm.text': [
                          {'body': 'Answer $id'},
                        ],
                      }
                    : {'id': id, _text: 'Answer $id'},
            ],
          },
        };
      }

      final isStableStart = random.nextInt(4) == 0;
      final poll = send(
        'start',
        _bob,
        0,
        pollContent('First $round?'),
        isClear: isClearPoll,
        isStable: isStableStart,
        relation: random.nextInt(4) > 0
            ? null
            : {'rel_type': 'm.thread', 'event_id': r'$root'},
      );
      final about = {'rel_type': 'm.reference', 'event_id': poll.id};
      // Encrypted ones to a clear poll as well, from after the encryption.
      bool isClear() => random.nextInt(4) == 0;
      for (var i = 0; i < random.nextInt(14); i++) {
        final isStable = random.nextBool();
        final chosen = one<Object?>([
          for (var n = 0; n < 6; n++)
            [
              for (var m = 0; m < random.nextInt(4); m++)
                one(['a', 'a', 'b', 'b', 'c', 'x']),
            ],
          'a',
          [1],
          null,
        ]);
        send(
          'response',
          one(_people),
          3 + random.nextInt(10),
          isStable
              ? {'m.selections': chosen}
              : {
                  '$_old.response': {'answers': chosen},
                },
          relation: about,
          isClear: isClear(),
          isStable: isStable,
        );
      }
      for (var i = 0; i < random.nextInt(4); i++) {
        send(
          'end',
          one([_bob, _bob, _moderator, _carol, _ignored]),
          6 + random.nextInt(8),
          {'$_old.end': <String, Object?>{}},
          relation: about,
          isClear: isClear(),
          isStable: random.nextBool(),
        );
      }
      final changes = [
        for (var i = 0; i < random.nextInt(3); i++)
          send(
            'start',
            one([_bob, _bob, _bob, _carol]),
            1 + random.nextInt(7),
            {'m.new_content': pollContent('Change $i of $round?')},
            relation: {'rel_type': 'm.replace', 'event_id': poll.id},
            isClear: isClearPoll || isClear(),
            isStable: isStableStart,
          ),
      ];

      final deleted = {
        for (final event in sent.skip(1))
          if (random.nextInt(8) == 0) event.id,
      };
      // Some only by the sync, some only when asked for, some both ways.
      final others = sent.skip(1).toList()..shuffle(random);
      final synced = <SeenEvent>[], named = <SeenEvent>[];
      for (final event in others) {
        final way = random.nextInt(3);
        if (way < 2 || changes.contains(event)) synced.add(event);
        if (way > 0 && !changes.contains(event)) named.add(event);
      }
      final size = 1 + random.nextInt(5);
      server.overrides[_relations] = (call) {
        final from = int.parse(call.url.queryParameters['from'] ?? '0');
        // Pages may overlap.
        final page = named
            .skip(max(0, from - 1))
            .take(size + 1)
            .where((e) => !deleted.contains(e.id));
        return (
          200,
          {
            'chunk': [for (final event in page) json[event.id]],
            if (from + size < named.length) 'next_batch': '${from + size}',
          },
        );
      };
      final cut = random.nextInt(synced.length + 1);
      server
        ..pushRoom(
          timeline: [
            json[poll.id]!,
            for (final event in synced.take(cut)) json[event.id]!,
          ],
        )
        ..pushRoom(
          timeline: [
            for (final event in synced.skip(cut)) json[event.id]!,
            for (final event in synced)
              if (deleted.contains(event.id))
                redaction(event.id, sender: event.sender),
            text('round $round', sender: _bob),
          ],
        );
      await timeline.message('round $round');
      PollContent shown() =>
          timeline.state.messages.firstWhere((m) => m.id == poll.id).content
              as PollContent;
      timeline.polls.loadVotes(poll.id);
      await timeline.shows(
        (_) => shown().tally!.votes == PollVotesState.complete,
      );

      final right = expected(
        poll,
        sent.skip(1),
        deleted: deleted,
        ignored: {_ignored},
        moderators: {_moderator},
      );
      // An edit is shown when the sync that brought it is read to its end.
      for (var i = 0; i < 100 && shown().question != right.question; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final content = shown();
      final tally = content.tally!;
      final reason =
          'round $round: ${[for (final e in sent) '${e.type.split('.').last} '
                '${e.sender} ${(e.time - _start) / 1000} '
                '${e.isClear ? 'clear' : ''} '
                '${deleted.contains(e.id) ? 'deleted' : ''} ${e.content}'].join('\n')}';
      expect(content.question, right.question, reason: reason);
      expect(content.wasChangedLate, right.changedLate, reason: reason);
      expect(tally.endedAt?.millisecondsSinceEpoch, right.endedAt);
      expect(tally.voterCount, right.voters, reason: reason);
      expect(
        {
          for (final MapEntry(:key, :value) in tally.voters.entries)
            key: value.toSet(),
        },
        {
          for (final MapEntry(:key, :value) in right.votes.entries)
            if (value.isNotEmpty) key: value,
        },
        reason: reason,
      );
      expect(tally.winners, right.winners, reason: reason);
      expect(tally.unreadable, 0);
      if (tally.isEnded) ended++;
      if (content.question.startsWith('Change')) changed++;
      if (content.wasChangedLate) late++;
      if (deleted.isNotEmpty) taken++;
    }
    // Each case has really come up.
    expect([ended, changed, late, taken], everyElement(greaterThan(25)));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
