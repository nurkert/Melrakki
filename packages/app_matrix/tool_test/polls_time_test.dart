// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How long the interface stands still when a vote comes to a poll that has
// 5,000. Not part of the normal tests, because it needs a machine that does
// nothing else. Run with: flutter test tool_test/polls_time_test.dart
import 'dart:async';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/support/fake_server.dart';
import '../test/support/storage.dart';

const _bob = '@bob:example.test';
const _poll = 'org.matrix.msc3381.poll';
const _text = 'org.matrix.msc1767.text';

void main() {
  setUpAll(loadLibrary);

  test('a vote among 5,000 is counted within a frame', () async {
    final server = FakeServer();
    final storage = await Storage.temporary();
    final account = await storage.openAccount(httpClient: server);
    addTearDown(() async {
      await account.close();
      storage.delete();
    });
    final start = event('$_poll.start', {
      '$_poll.start': {
        'question': {_text: 'Lunch?'},
        'kind': '$_poll.disclosed',
        'answers': [
          {'id': 'a', _text: 'Soup'},
          {'id': 'b', _text: 'Bread'},
        ],
      },
    }, sender: _bob);
    final id = '${start['event_id']}';
    Map<String, Object?> vote(String sender, String answer) =>
        event('$_poll.response', {
          'm.relates_to': {'rel_type': 'm.reference', 'event_id': id},
          '$_poll.response': {
            'answers': [answer],
          },
        }, sender: sender);
    final votes = [
      for (var i = 0; i < 5000; i++)
        vote('@p$i:example.test', i.isEven ? 'a' : 'b'),
    ];
    server.overrides['/rooms/${Uri.encodeComponent(roomId)}/relations/'] =
        (call) {
          final from = int.parse(call.url.queryParameters['from'] ?? '0');
          return (
            200,
            {
              'chunk': votes.skip(from).take(100).toList(),
              if (from + 100 < votes.length) 'next_batch': '${from + 100}',
            },
          );
        };
    await account.signInTo(server);
    await account.receiveChat(server, [start], state: [member(_bob)]);
    final timeline = await account.openTimeline(roomId);
    int count() => timeline.state.messages
        .map((m) => m.content)
        .whereType<PollContent>()
        .single
        .tally!
        .voterCount;

    /// The longest time in which nothing else had its turn.
    Future<int> pauseOf(void Function() act, int votes) async {
      final watch = Stopwatch()..start();
      var longest = 0;
      var last = 0;
      void beat() {
        final now = watch.elapsedMicroseconds;
        longest = max(longest, now - last);
        last = now;
      }

      final timer = Timer.periodic(
        const Duration(milliseconds: 1),
        (_) => beat(),
      );
      act();
      await timeline.shows((_) => count() == votes);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      timer.cancel();
      return longest;
    }

    final loading = await pauseOf(() => timeline.polls.loadVotes(id), 5000);
    final pauses = [
      for (var i = 1; i <= 20; i++)
        await pauseOf(
          () => server.pushRoom(timeline: [vote('@q$i:example.test', 'a')]),
          5000 + i,
        ),
    ]..sort();
    // ignore: avoid_print
    print('loading: $loading us; a new vote: $pauses us');
    expect(pauses[10], lessThan(16000));
  });
}
