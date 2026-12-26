// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Votes on their way from the server into a poll. How they are counted is
// tested in app_core.
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';
const dave = '@dave:example.test';

const _old = 'org.matrix.msc3381.poll';
const _text = 'org.matrix.msc1767.text';
final _relations = '/rooms/${Uri.encodeComponent(roomId)}/relations/';

/// All times count from here.
final _start = DateTime.fromMillisecondsSinceEpoch(
  DateTime.now().millisecondsSinceEpoch - 3600000,
);

Map<String, Object?> _at(Map<String, Object?> event, int second) => {
  ...event,
  'origin_server_ts': _start
      .add(Duration(seconds: second))
      .millisecondsSinceEpoch,
};

Map<String, Object?> _pollContent({
  String question = 'Lunch?',
  String kind = 'disclosed',
  int most = 1,
}) => {
  '$_old.start': {
    'question': {_text: question},
    'kind': '$_old.$kind',
    'max_selections': most,
    'answers': [
      {'id': 'a', _text: 'Soup'},
      {'id': 'b', _text: 'Bread'},
    ],
  },
};

Map<String, Object?> _poll({String kind = 'disclosed', int most = 1}) => _at(
  event(
    '$_old.start',
    _pollContent(kind: kind, most: most),
    sender: bob,
  ),
  0,
);

Map<String, Object?> _about(Object? id) => {
  'rel_type': 'm.reference',
  'event_id': id,
};

Map<String, Object?> _vote(
  Object? poll,
  Object? answers, {
  String sender = carol,
  int at = 10,
}) => _at(
  event('$_old.response', {
    'm.relates_to': _about(poll),
    '$_old.response': {'answers': answers},
  }, sender: sender),
  at,
);

Map<String, Object?> _stableVote(
  Object? poll,
  Object? answers, {
  String sender = carol,
  int at = 10,
}) => _at(
  event('m.poll.response', {
    'm.relates_to': _about(poll),
    'm.selections': answers,
  }, sender: sender),
  at,
);

Map<String, Object?> _end(Object? poll, {String sender = bob, int at = 100}) =>
    _at(
      event('$_old.end', {
        'm.relates_to': _about(poll),
        '$_old.end': <String, Object?>{},
      }, sender: sender),
      at,
    );

Map<String, Object?> _change(Object? poll, String question, {int at = 5}) =>
    _at(
      event('$_old.start', {
        'm.new_content': _pollContent(question: question),
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': poll},
      }, sender: bob),
      at,
    );

void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    List<Map<String, Object?>> state = const [],
  }) async {
    final opened = account = await storage.openAccount(httpClient: server);
    await opened.signInTo(server);
    await opened.receiveChat(
      server,
      timeline,
      state: [
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        member(dave, name: 'Dave'),
        ...state,
      ],
    );
    return opened.openTimeline(roomId);
  }

  PollContent poll(ChatTimeline timeline, Object? id) =>
      timeline.state.messages.firstWhere((m) => m.id == id).content
          as PollContent;

  PollTally tally(ChatTimeline timeline, Object? id) =>
      poll(timeline, id).tally!;

  /// The server knows [votes], some on each page.
  void serve(List<Map<String, Object?>> votes, {int page = 100}) {
    server.overrides[_relations] = (call) {
      final from = int.parse(call.url.queryParameters['from'] ?? '0');
      return (
        200,
        {
          'chunk': votes.skip(from).take(page).toList(),
          if (from + page < votes.length) 'next_batch': '${from + page}',
        },
      );
    };
  }

  Future<PollTally> loaded(
    ChatTimeline timeline,
    Object? id, [
    PollVotesState state = PollVotesState.complete,
  ]) async {
    timeline.polls.loadVotes('$id');
    await timeline.shows((_) => tally(timeline, id).votes == state);
    return tally(timeline, id);
  }

  test('votes make no message, and both names count', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([
      start,
      _vote(id, ['a']),
      _stableVote(id, ['b'], sender: dave),
      _stableVote(id, ['b'], sender: userId, at: 12),
    ]);
    expect(timeline.state.messages, hasLength(1));
    expect(tally(timeline, id).votes, PollVotesState.waiting);
    final result = await loaded(timeline, id);
    expect(result.voters, {
      'a': [carol],
      'b': [dave, userId],
    });
    expect(result.ownOptionIds, {'b'});
    expect(result.isEnded, isFalse);
  });

  test('what others send as a vote is read as it is meant', () async {
    final start = _poll(most: 2);
    final id = start['event_id'];
    const spoiled = <Object?>[
      null,
      'a',
      5,
      {'a': 1},
      [5],
      [null, 'a'],
      ['A'],
    ];
    final people = [for (var i = 0; i < 20; i++) '@p$i:example.test'];
    final timeline = await chat([
      start,
      for (final (i, answers) in spoiled.indexed)
        _vote(id, answers, sender: people[i]),
      // Neither content, and only the text of another app.
      _at(
        event('$_old.response', {
          'm.relates_to': _about(id),
        }, sender: people[10]),
        1,
      ),
      // What is too much is cut, whatever it is.
      _vote(id, [
        'a',
        'b',
        for (var i = 0; i < 9000; i++) '$i',
      ], sender: people[11]),
      _vote(id, ['a', 'a'], sender: people[12]),
      // None of these is a vote.
      _at(
        event('$_old.response', {
          '$_old.response': {
            'answers': ['a'],
          },
        }, sender: people[13]),
        1,
      ),
      _at(
        event('$_old.response', {
          'm.relates_to': {'rel_type': 'm.annotation', 'event_id': id},
          '$_old.response': {
            'answers': ['a'],
          },
        }, sender: people[14]),
        1,
      ),
      {
        ..._vote(id, ['a'], sender: people[15]),
        'state_key': '',
      },
    ]);
    final result = await loaded(timeline, id);
    expect(result.voters, {
      'a': [people[11], people[12]],
      'b': [people[11]],
    });
    expect(result.rejected, spoiled.length + 1);
  });

  test('any order and any way of coming give the same result', () async {
    final start = _poll();
    final id = start['event_id'];
    final late = _vote(id, ['a'], sender: dave, at: 200);
    final others = [
      _vote(id, ['a'], at: 10),
      _stableVote(id, ['b'], at: 20),
      _vote(id, ['a'], sender: dave, at: 11),
      _vote(id, <Object?>[], sender: dave, at: 12),
      _vote(id, ['b'], sender: userId, at: 13),
      _vote(id, ['x'], sender: '@eve:example.test', at: 14),
      _end(id, at: 100),
      _end(id, at: 150),
      _end(id, at: 5, sender: carol),
      late,
    ];
    final random = Random(1);
    final timeline = await chat([start]);
    PollTally? first;
    for (var round = 0; round < 12; round++) {
      final mixed = [...others]..shuffle(random);
      // Some only by the sync, some only when asked, some both ways.
      final cut = random.nextInt(mixed.length + 1);
      serve(mixed.skip(max(0, cut - 2)).toList(), page: 1 + random.nextInt(4));
      server.pushRoom(
        timeline: [
          start,
          ...mixed.take(cut),
          text('$round', sender: bob),
        ],
        gapFrom: 'gap',
      );
      // The last one of the sync, so all before it are read.
      await timeline.message('$round');
      await timeline.shows((_) => tally(timeline, id).votes.index == 0);
      final result = await loaded(timeline, id);
      first ??= result;
      expect(result, first);
    }
    expect(first!.voters, {
      'b': [userId, carol],
    });
    expect(first.endedAt, _start.add(const Duration(seconds: 100)));
    expect(first.rejected, 2);
  });

  test('a page may be odd, and what is of elsewhere does not count', () async {
    final start = _poll();
    final id = start['event_id'];
    final deleted = _vote(id, ['a'], sender: dave);
    final timeline = await chat([start]);
    serve([
      {
        ..._vote(id, ['a']),
        'room_id': '!other:example.test',
      },
      _vote(r'$other', ['a']),
      {
        ...deleted,
        'unsigned': {
          'redacted_because': {'type': 'm.room.redaction'},
        },
      },
      {
        ..._vote(id, ['a']),
        'sender': 5,
      },
      {
        ..._vote(id, ['a']),
        'origin_server_ts': 'now',
      },
      {
        ..._vote(id, ['a']),
        'content': 'a',
      },
      {},
      _vote(id, ['b'], sender: dave, at: 9),
    ], page: 3);
    final result = await loaded(timeline, id);
    expect(result.voters, {
      'b': [dave],
    });
    // Not only of the right poll and room: asked for just these.
    expect(
      server.called(_relations).first.path,
      '$_relations${Uri.encodeComponent('$id')}/m.reference',
    );
    for (final chunk in <Object?>['none', 5, null]) {
      server.overrides[_relations] = (_) => (200, {'chunk': chunk});
      server.pushRoom(timeline: [start], gapFrom: 'gap');
      await timeline.shows((_) => tally(timeline, id).votes.index == 0);
      // No answer at all must not pass for one without votes.
      await loaded(timeline, id, PollVotesState.missing);
      expect(tally(timeline, id).voterCount, 1);
    }
  });

  test('the server cannot give an own vote or note with a vote', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start]);
    serve([
      {
        ..._vote(id, ['a']),
        'unsigned': {
          'transaction_id': 'x',
          'messageSendingStatus': -1,
          'deleted_edit': true,
        },
      },
    ]);
    expect((await loaded(timeline, id)).voterCount, 1);
  });

  test('a deleted vote and a deleted end are taken back', () async {
    final start = _poll();
    final id = start['event_id'];
    final here = _vote(id, ['a']);
    final far = _vote(id, ['a'], sender: dave);
    final end = _end(id);
    final farEnd = _end(id, at: 101);
    final timeline = await chat([start, here, end]);
    serve([far, farEnd, here]);
    expect((await loaded(timeline, id)).countOf('a'), 2);
    for (final (gone, count, isEnded) in [
      (here, 1, true),
      (far, 0, true),
      (end, 0, true),
      (farEnd, 0, false),
    ]) {
      server.pushRoom(
        timeline: [redaction(gone['event_id'], sender: '${gone['sender']}')],
      );
      await timeline.shows(
        (_) =>
            tally(timeline, id).countOf('a') == count &&
            tally(timeline, id).isEnded == isEnded,
      );
    }
    server.pushRoom(timeline: [redaction(id, sender: bob)]);
    await timeline.shows(
      (s) =>
          s.messages.firstWhere((m) => m.id == id).content is RedactedContent,
    );
  });

  test('the right to end a poll is the one of now', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start]);
    serve([_end(id, sender: carol)]);
    final result = await loaded(timeline, id);
    expect((result.isEnded, result.hasFalseEnd), (false, true));
    for (final (level, isEnded) in [(50, true), (10, false)]) {
      server.pushRoom(
        timeline: [
          event('m.room.power_levels', {
            'users': {carol: level},
          }, stateKey: ''),
        ],
      );
      await timeline.shows((_) => tally(timeline, id).isEnded == isEnded);
    }
  });

  test('those who left count, those who are ignored do not', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([
      start,
      _vote(id, ['a']),
    ]);
    serve([
      _vote(id, ['b'], sender: dave),
    ]);
    final result = await loaded(timeline, id);
    expect(result.voterCount, 2);
    expect(result.leavesOutIgnored, isFalse);
    server.pushRoom(
      timeline: [
        event(
          'm.room.member',
          {'membership': 'ban'},
          sender: bob,
          stateKey: carol,
        ),
        {
          ...member(dave),
          'content': {'membership': 'leave'},
        },
        text('gone', sender: bob),
      ],
    );
    await timeline.message('gone');
    expect(tally(timeline, id).voterCount, 2);
    server.pushAccountDataOfAll('m.ignored_user_list', {
      'ignored_users': {dave: <String, Object?>{}},
    });
    await timeline.shows((_) => tally(timeline, id).voterCount == 1);
    expect(tally(timeline, id).leavesOutIgnored, isTrue);
  });

  test('a hidden poll keeps its votes to itself until the end', () async {
    final start = _poll(kind: 'undisclosed');
    final id = start['event_id'];
    final timeline = await chat([
      start,
      _vote(id, ['a']),
      _vote(id, ['b'], sender: userId),
    ]);
    serve([
      _vote(id, ['a'], sender: dave),
    ]);
    final open = await loaded(timeline, id);
    expect(open.isWithheld, isTrue);
    expect(open.voters, isEmpty);
    expect(open.winners, isEmpty);
    expect(open.voterCount, 0);
    expect(open.ownOptionIds, {'b'});
    server.pushRoom(timeline: [_end(id)]);
    await timeline.shows((_) => tally(timeline, id).isEnded);
    expect(tally(timeline, id).countOf('a'), 2);
  });

  test('only an open conversation has a result', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([
      start,
      _vote(id, ['a']),
      event('m.room.pinned_events', {
        'pinned': [id],
      }, stateKey: ''),
    ]);
    expect((await loaded(timeline, id)).voterCount, 1);
    PollContent content(Message? message) => message!.content as PollContent;
    final chats = await until(
      account!.chatUpdates,
      () => account!.chats,
      (chats) => chats.isNotEmpty && chats.single.lastMessage != null,
    );
    expect(content(chats.single.lastMessage).tally, isNull);
    final pin = timeline.state.pins.single.message;
    expect(content(pin.message).tally, isNull);
    server.pushRoom(timeline: [reply(id, 'soon', sender: bob)]);
    final answer = await timeline.message('soon');
    expect(content(answer.replyTo!.message).tally, isNull);
  });

  test('its author can change a poll until somebody votes', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start, _change(id, 'Dinner?')]);
    // Everything after the poll is here, so there is no vote. Nobody waits for
    // the server to see a correction.
    expect(poll(timeline, id).question, 'Dinner?');
    expect(poll(timeline, id).wasChangedLate, isFalse);
    expect(server.called(_relations), isEmpty);
    await loaded(timeline, id);
    expect(poll(timeline, id).question, 'Dinner?');
    server.pushRoom(
      timeline: [
        _vote(id, ['a'], at: 10),
        _change(id, 'Shall I pay?', at: 11),
      ],
    );
    await timeline.shows((_) => poll(timeline, id).wasChangedLate);
    expect(poll(timeline, id).question, 'Dinner?');
    expect(timeline.versionsOf('$id'), hasLength(2));
    // An older vote comes to light.
    serve([
      _vote(id, ['a'], sender: dave, at: 3),
    ]);
    server.pushRoom(timeline: [start, _change(id, 'Dinner?')], gapFrom: 'gap');
    await timeline.shows((_) => tally(timeline, id).votes.index == 0);
    await loaded(timeline, id);
    expect(poll(timeline, id).question, 'Lunch?');
    expect(poll(timeline, id).wasChangedLate, isTrue);
  });

  test('a hidden poll does not say that a change came too late', () async {
    final start = _poll(kind: 'undisclosed');
    final id = start['event_id'];
    final timeline = await chat([
      start,
      _vote(id, ['a'], at: 3),
      _change(id, 'Dinner?', at: 5),
    ]);
    await loaded(timeline, id);
    // It would say that somebody has voted.
    final message = timeline.state.messages.single;
    expect(poll(timeline, id).question, 'Lunch?');
    expect(poll(timeline, id).wasChangedLate, isFalse);
    expect(message.edit, isNull);
    expect(timeline.versionsOf('$id'), hasLength(1));
    server.pushRoom(timeline: [_end(id)]);
    await timeline.shows((_) => tally(timeline, id).isEnded);
    expect(poll(timeline, id).wasChangedLate, isTrue);
  });

  group('a changed poll', () {
    String asked(MessageContent? content) => switch (content) {
      PollContent(:final question) => question,
      _ => '$content',
    };

    Future<String> inTheList(String expected) async {
      final chats = await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) =>
            chats.firstOrNull?.lastMessage != null &&
            asked(chats.single.lastMessage!.content) == expected,
      );
      return asked(chats.single.lastMessage!.content);
    }

    Future<List<String>> found(String words) async {
      await storage.isIndexed(account!);
      return [
        for (final hit in (await account!.search.find(SearchQuery(words))).hits)
          asked(hit.content),
      ];
    }

    test('is corrected in the list and in the search too', () async {
      final start = _poll();
      final id = start['event_id'];
      await chat([start]);
      await inTheList('Lunch?');
      server.pushRoom(timeline: [_change(id, 'Dinner?', at: 2)]);
      expect(await inTheList('Dinner?'), 'Dinner?');
      expect(await found('dinner'), ['Dinner?']);
      expect(await found('lunch'), isEmpty);
      // A vote that comes afterwards takes nothing back.
      server.pushRoom(
        timeline: [
          _vote(id, ['a'], at: 10),
        ],
      );
      server.pushRoom(timeline: [_change(id, 'Shall I pay?', at: 20)]);
      await storage.isIndexed(account!);
      expect(await found('pay'), isEmpty);
      expect(await found('dinner'), ['Dinner?']);
      expect(await inTheList('Dinner?'), 'Dinner?');
    });

    test('keeps its first version there after a vote', () async {
      final start = _poll();
      final id = start['event_id'];
      await chat([
        start,
        _vote(id, ['a'], at: 1),
        _change(id, 'Shall I pay?', at: 2),
      ]);
      expect(await inTheList('Lunch?'), 'Lunch?');
      expect(await found('pay'), isEmpty);
      expect(await found('lunch'), ['Lunch?']);
    });

    test(
      'keeps its first version in the search if a vote may be missed',
      () async {
        final start = _poll();
        final id = start['event_id'];
        // More than the search looks through.
        await chat([
          start,
          for (var i = 0; i < 210; i++) text('words $i', sender: bob),
          _vote(id, ['a'], at: 3),
          _change(id, 'Shall I pay?', at: 4),
        ]);
        expect(await found('pay'), isEmpty);
        expect(await found('lunch'), ['Lunch?']);
      },
    );

    test(
      'is corrected in the search too if only ignored people voted',
      () async {
        final start = _poll();
        final id = start['event_id'];
        await chat([text('words', sender: bob)]);
        server.pushAccountDataOfAll('m.ignored_user_list', {
          'ignored_users': {dave: <String, Object?>{}},
        });
        server.pushRoom(
          timeline: [
            start,
            _vote(id, ['a'], sender: dave, at: 3),
            _change(id, 'Dinner?', at: 4),
          ],
        );
        await inTheList('Dinner?');
        expect(await found('dinner'), ['Dinner?']);
      },
    );

    test('that is only pinned or answered is asked for its votes', () async {
      for (final hasVote in [false, true]) {
        final start = _poll();
        final id = start['event_id'];
        final change = _change(id, 'Dinner?', at: 5);
        server.overrides['/rooms/${Uri.encodeComponent(roomId)}/event/'] =
            (_) => (
              200,
              {
                ...start,
                'room_id': roomId,
                'unsigned': {
                  'm.relations': {'m.replace': change},
                },
              },
            );
        serve([
          if (hasVote) _vote(id, ['a'], at: 3),
        ]);
        final pinned = event('m.room.pinned_events', {
          'pinned': [id],
        }, stateKey: '');
        final timeline = hasVote
            ? account!.openTimeline(roomId)
            : chat([text('words', sender: bob), pinned]);
        final open = await timeline;
        if (hasVote) server.pushRoom(timeline: [pinned]);
        await open.shows((s) => s.pins.singleOrNull?.message.message?.id == id);
        await open.shows((_) => server.called(_relations).isNotEmpty);
        String shown() =>
            asked(open.state.pins.single.message.message!.content);
        if (hasVote) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(shown(), 'Lunch?');
        } else {
          await open.shows((_) => shown() == 'Dinner?');
        }
        await open.close();
        server.calls.clear();
      }
    });

    test('stays as it is while votes are asked for again', () async {
      final start = _poll();
      final id = start['event_id'];
      final change = _change(id, 'Dinner?');
      final timeline = await chat([start, change]);
      await loaded(timeline, id);
      final seen = <String>{};
      final watch = timeline.states.listen(
        (_) => seen.add(poll(timeline, id).question),
      );
      for (var i = 0; i < 3; i++) {
        server.pushRoom(timeline: [start, change], gapFrom: 'gap$i');
        await timeline.shows((_) => tally(timeline, id).votes.index == 0);
        await loaded(timeline, id);
      }
      await watch.cancel();
      expect(seen, {'Dinner?'});
    });
  });

  test('a change after a gap waits until the votes in it are known', () async {
    final start = _poll();
    final id = start['event_id'];
    server.overrides['/rooms/${Uri.encodeComponent(roomId)}/event/'] = (_) => (
      200,
      {
        ...start,
        'room_id': roomId,
        'unsigned': {
          'm.relations': {'m.replace': _change(id, 'Dinner?', at: 2)},
        },
      },
    );
    serve(const []);
    final timeline = await chat([
      event('m.room.pinned_events', {
        'pinned': [id],
      }, stateKey: ''),
      text('words', sender: bob),
    ]);
    PollContent? pinned() =>
        switch (timeline.state.pins.singleOrNull?.message.message?.content) {
          final PollContent poll => poll,
          _ => null,
        };
    await timeline.shows((_) => pinned()?.question == 'Dinner?');

    server.overrides[_relations] = (_) => (500, {'errcode': 'M_UNKNOWN'});
    server.calls.clear();
    server.pushRoom(
      timeline: [
        _change(id, 'Shall I pay?', at: 9),
        text('new', sender: bob),
      ],
      gapFrom: 'gap',
    );
    await timeline.message('new');
    await timeline.shows((_) => server.called(_relations).isNotEmpty);
    expect(pinned()!.question, 'Dinner?');
    serve([
      _vote(id, ['a'], at: 5),
    ]);
    await timeline.shows((_) => pinned()!.wasChangedLate);
    expect(pinned()!.question, 'Dinner?');
  });

  test('a vote that was deleted unseen is gone with the next answer', () async {
    final start = _poll();
    final id = start['event_id'];
    final votes = [
      _vote(id, ['a']),
      _vote(id, ['b'], sender: dave),
    ];
    serve(votes);
    final timeline = await chat([start]);
    expect((await loaded(timeline, id)).voterCount, 2);
    // Its deletion lies in the gap. The server names only what is left.
    serve([votes.first]);
    server.pushRoom(timeline: [start], gapFrom: 'gap');
    await timeline.shows((_) => tally(timeline, id).votes.index == 0);
    expect((await loaded(timeline, id)).voters, {
      'a': [carol],
    });
    // An answer that is not whole takes nothing away.
    server.overrides[_relations] = (_) =>
        (200, {'chunk': <Object?>[], 'next_batch': 'same'});
    server.pushRoom(timeline: [start], gapFrom: 'gap2');
    await timeline.shows((_) => tally(timeline, id).votes.index == 0);
    await loaded(timeline, id, PollVotesState.missing);
    expect(tally(timeline, id).voterCount, 1);
    // Nor does one that ends, but with something that could not be taken.
    serve([
      {..._vote(id, []), 'more': 'x' * 70000},
    ]);
    server.pushRoom(timeline: [start], gapFrom: 'gap3');
    await timeline.shows((_) => tally(timeline, id).votes.index == 0);
    await loaded(timeline, id, PollVotesState.missing);
    expect(tally(timeline, id).voterCount, 1);
  });

  test('one poll that fails does not hold up the others', () async {
    final polls = [for (var i = 0; i < 4; i++) _poll()];
    final timeline = await chat(polls);
    final bad = '${polls.first['event_id']}';
    server.overrides[_relations] = (call) =>
        call.url.path.contains(Uri.encodeComponent(bad))
        ? (500, {'errcode': 'M_UNKNOWN'})
        : (200, {'chunk': <Object?>[]});
    for (final start in polls) {
      timeline.polls.loadVotes('${start['event_id']}');
    }
    await timeline.shows(
      (_) => polls
          .skip(1)
          .every(
            (p) =>
                tally(timeline, p['event_id']).votes == PollVotesState.complete,
          ),
    );
    expect(tally(timeline, bad).votes, PollVotesState.missing);
    // Not once for each of the others.
    expect(
      server.called(_relations).where((c) => c.url.path.contains(bad)).length,
      lessThan(3),
    );
  });

  test('a server that says how long to wait is not asked before', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start]);
    server.overrides[_relations] = (_) =>
        (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 60000});
    await loaded(timeline, id, PollVotesState.missing);
    // Neither after a second nor because the connection comes back.
    server.isOnline = false;
    await account!.reaches(AccountState.offline);
    server.isOnline = true;
    await account!.reaches(AccountState.online);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(server.called(_relations), hasLength(1));
  });

  test('events larger than any can be are not kept', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start]);
    serve([
      _vote(id, ['a']),
      {
        ..._vote(id, ['b'], sender: dave),
        'more': [
          for (var i = 0; i < 700; i++) {'x' * 50: 'y' * 50},
        ],
      },
    ]);
    // It may have been a vote, so the result is not whole.
    expect((await loaded(timeline, id, PollVotesState.missing)).voters, {
      'a': [carol],
    });
  });

  test('pages that go round in a circle end at once', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start]);
    server.overrides[_relations] = (call) => (
      200,
      {
        'chunk': <Object?>[],
        'next_batch': call.url.queryParameters['from'] == 'a' ? 'b' : 'a',
      },
    );
    await loaded(timeline, id, PollVotesState.missing);
    expect(server.called(_relations), hasLength(3));
  });

  test('votes that cannot be fetched are missing until they can', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([
      start,
      _vote(id, ['a']),
    ]);
    var isBroken = true;
    server.overrides[_relations] = (call) => isBroken
        ? (500, {'errcode': 'M_UNKNOWN'})
        : (
            200,
            {
              'chunk': [
                _vote(id, ['b'], sender: dave),
              ],
            },
          );
    final result = await loaded(timeline, id, PollVotesState.missing);
    expect(result.voterCount, 1);
    expect(result.isComplete, isFalse);
    // It asks again by itself, but not at once.
    expect(server.called(_relations), hasLength(1));
    timeline.polls.loadVotes('$id');
    expect(server.called(_relations), hasLength(1));
    isBroken = false;
    await timeline.shows(
      (_) => tally(timeline, id).votes == PollVotesState.complete,
    );
    expect(tally(timeline, id).voterCount, 2);
  });

  test('a server that refuses is not asked again', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start]);
    server.overrides[_relations] = (_) => (404, {'errcode': 'M_UNRECOGNIZED'});
    await loaded(timeline, id, PollVotesState.missing);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(server.called(_relations), hasLength(1));
  });

  test('pages without an end end, and too many votes say so', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start]);
    // Always the same page.
    server.overrides[_relations] = (_) => (
      200,
      {
        'chunk': [
          _vote(id, ['a']),
        ],
        'next_batch': 'more',
      },
    );
    expect((await loaded(timeline, id, PollVotesState.missing)).voterCount, 1);
    expect(server.called(_relations), hasLength(2));
    // Always another empty one.
    var pages = 0;
    server.overrides[_relations] = (_) =>
        (200, {'chunk': <Object?>[], 'next_batch': '${pages++}'});
    server.pushRoom(timeline: [start], gapFrom: 'gap');
    await timeline.shows((_) => tally(timeline, id).votes.index == 0);
    await loaded(timeline, id, PollVotesState.missing);
    expect(pages, lessThan(300));
    // Exactly as many as are read, and one more.
    for (final (count, state) in [
      (5000, PollVotesState.complete),
      (5001, PollVotesState.missing),
    ]) {
      serve([
        for (var i = 0; i < count; i++)
          _vote(id, [i.isEven ? 'a' : 'b'], sender: '@p$i:example.test'),
      ], page: 1000);
      server.pushRoom(timeline: [start], gapFrom: 'gap$count');
      await timeline.shows((_) => tally(timeline, id).votes.index == 0);
      final result = await loaded(timeline, id, state);
      expect(result.voterCount, 5000);
    }
  });

  test('is asked only for a poll that is here, once', () async {
    final start = _poll();
    final id = start['event_id'];
    final words = text('no poll', sender: bob);
    final timeline = await chat([start, words]);
    timeline.polls
      ..loadVotes('${words['event_id']}')
      ..loadVotes(r'$nowhere')
      ..loadVotes('odd')
      ..loadVotes('$id')
      ..loadVotes('$id');
    await loaded(timeline, id);
    timeline.polls.loadVotes('$id');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.called(_relations), hasLength(1));
    await timeline.close();
    timeline.polls.loadVotes('$id');
  });

  test('nothing more is asked once the conversation is closed', () async {
    final start = _poll();
    final id = start['event_id'];
    final timeline = await chat([start]);
    Future<void>? closing;
    server.overrides[_relations] = (call) {
      final page = int.parse(call.url.queryParameters['from'] ?? '0') + 1;
      // As when the app locks or the chat is left.
      if (page == 3) closing = timeline.close();
      return (
        200,
        {
          'chunk': [
            _vote(id, ['a'], sender: '@p$page:example.test'),
          ],
          'next_batch': '$page',
        },
      );
    };
    timeline.polls.loadVotes('$id');
    while (closing == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await closing;
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(server.called(_relations), hasLength(3));
  });

  group('encrypted', () {
    late FakeDevice phone;

    Future<ChatTimeline> open(List<Map<String, Object?>> timeline) async {
      final result = await chat([
        ...timeline,
        encryption(),
        text('begin', sender: bob),
      ]);
      phone = FakeDevice(bob, 'BOBSPHONE');
      return result;
    }

    Map<String, Object?> hiddenVote(
      SharedSession session,
      Object? id,
      List<String> answers, {
      String sender = bob,
      int at = 10,
    }) => _at(
      session.hide(
        '$_old.response',
        {
          '$_old.response': {'answers': answers},
        },
        sender: sender,
        relation: _about(id),
      ),
      at,
    );

    test('clear votes and ends change nothing', () async {
      final timeline = await open(const []);
      final session = phone.shareSession(server);
      final start = _at(
        session.hide('$_old.start', _pollContent(), sender: bob),
        0,
      );
      final id = start['event_id'];
      final own = hiddenVote(session, id, ['a']);
      server.pushRoom(timeline: [start, own]);
      serve([
        own,
        _vote(id, ['b'], sender: bob, at: 20),
        _vote(id, ['b']),
        _end(id),
      ]);
      await timeline.shows(
        (s) => s.messages.any((m) => m.content is PollContent),
      );
      server.pushRoom(
        timeline: [
          _vote(id, ['b'], sender: dave),
          _end(id, at: 5),
          // A change by the server is none either.
          _change(id, 'Shall I pay?', at: 3),
        ],
      );
      await timeline.shows((_) => tally(timeline, id).unencrypted > 0);
      final result = await loaded(timeline, id);
      expect(result.voters, {
        'a': [bob],
      });
      expect(result.unencrypted, 3);
      expect((result.isEnded, result.hasFalseEnd), (false, true));
      expect(poll(timeline, id).question, 'Lunch?');
    });

    test('votes from before the encryption still count', () async {
      final start = _poll();
      final id = start['event_id'];
      final timeline = await open([
        start,
        _vote(id, ['a']),
      ]);
      final session = phone.shareSession(server);
      serve([
        _vote(id, ['b'], sender: dave),
      ]);
      server.pushRoom(
        timeline: [
          hiddenVote(session, id, ['b'], at: 30),
        ],
      );
      await timeline.shows((_) => tally(timeline, id).voterCount == 2);
      final result = await loaded(timeline, id);
      expect(result.voters, {
        'a': [carol],
        'b': [dave, bob],
      });
      expect(result.unencrypted, 0);
    });

    test('a vote without its key is missing until the key comes', () async {
      final timeline = await open(const []);
      final session = phone.shareSession(server);
      final secret = phone.newSession();
      final start = _at(
        session.hide('$_old.start', _pollContent(), sender: bob),
        0,
      );
      final id = start['event_id'];
      final far = [
        for (var i = 0; i < 60; i++) hiddenVote(secret, id, ['b'], at: 20 + i),
      ];
      server.pushRoom(
        timeline: [
          start,
          hiddenVote(session, id, ['a']),
          _at(
            session.hide(
              '$_old.end',
              {'$_old.end': <String, Object?>{}},
              sender: bob,
              relation: _about(id),
            ),
            500,
          ),
        ],
      );
      serve(far);
      // The end is read after the poll, though both come together.
      await timeline.shows(
        (s) =>
            s.messages.any((m) => m.content is PollContent) &&
            tally(timeline, id).isEnded,
      );
      final before = await loaded(timeline, id);
      expect(before.unreadable, 1);
      expect((before.isEnded, before.isFinal), (true, false));
      expect(before.isWinner('a'), isFalse);
      phone.share(secret, server);
      await timeline.shows((_) => tally(timeline, id).unreadable == 0);
      expect(tally(timeline, id).voters, {
        'b': [bob],
      });
      expect(tally(timeline, id).isWinner('b'), isTrue);
    });

    test('what turns out to be no vote is not missing', () async {
      final timeline = await open(const []);
      final session = phone.shareSession(server);
      final secret = phone.newSession();
      final start = _at(
        session.hide('$_old.start', _pollContent(), sender: bob),
        0,
      );
      final id = start['event_id'];
      serve([
        secret.hide(
          'org.example.note',
          {'about': 'the poll'},
          sender: bob,
          relation: _about(id),
        ),
      ]);
      server.pushRoom(timeline: [start]);
      await timeline.shows(
        (s) => s.messages.any((m) => m.content is PollContent),
      );
      expect((await loaded(timeline, id)).unreadable, 1);
      phone.share(secret, server);
      await timeline.shows((_) => tally(timeline, id).unreadable == 0);
      expect(tally(timeline, id).voterCount, 0);
    });
  });
}
