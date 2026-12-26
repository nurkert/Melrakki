// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

const _me = '@me:example.test';
const _ada = '@ada:example.test';
const _bob = '@bob:example.test';
const _cleo = '@cleo:example.test';

DateTime _at(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);

PollContent _poll({
  int options = 3,
  int most = 1,
  PollResults results = PollResults.visible,
}) => PollContent(
  question: 'Lunch?',
  options: [
    for (final id in 'abcdefghijklmnopqrst'.split('').take(options))
      PollOption(id, 'Answer $id'),
  ],
  maxChoices: most,
  results: results,
);

PollVote _vote(
  String who,
  int time,
  List<String>? chosen, {
  String? id,
  Protection protection = Protection.confirmed,
  bool isSent = true,
}) => PollVote(
  id: id ?? '\$$who-$time',
  senderId: who,
  time: _at(time),
  optionIds: chosen,
  protection: protection,
  isSent: isSent,
);

PollEnd _end(
  int time, {
  String? id,
  bool isAllowed = true,
  Protection protection = Protection.confirmed,
}) => PollEnd(
  id: id ?? '\$end-$time',
  time: _at(time),
  isAllowed: isAllowed,
  protection: protection,
);

/// Counts in a hundred orders, which all have to say the same.
PollTally _count(
  List<PollVote> votes, {
  PollContent? poll,
  List<PollEnd> ends = const [],
  Protection ofPoll = Protection.confirmed,
  PollVotesState state = PollVotesState.complete,
}) {
  final random = Random(18);
  PollTally count(List<PollVote> votes, List<PollEnd> ends) => countPoll(
    poll ?? _poll(),
    ownId: _me,
    ofPoll: ofPoll,
    votes: votes,
    ends: ends,
    state: state,
  );
  final result = count(votes, ends);
  for (var i = 0; i < 100; i++) {
    final other = count(
      [...votes]..shuffle(random),
      [...ends]..shuffle(random),
    );
    expect(other, result);
    expect(other.winners, result.winners);
    expect(other.voters, result.voters);
  }
  return result;
}

DateTime? _lastChange(
  List<PollVote> votes, {
  List<PollEnd> ends = const [],
  Protection ofPoll = Protection.confirmed,
}) {
  final random = Random(18);
  DateTime? last() => lastChangeOfPoll(
    ofPoll: ofPoll,
    votes: [...votes]..shuffle(random),
    ends: [...ends]..shuffle(random),
  );
  final result = last();
  for (var i = 0; i < 100; i++) {
    expect(last(), result);
  }
  return result;
}

void main() {
  test('without votes nobody wins', () {
    final tally = _count(const []);
    expect(tally.voterCount, 0);
    expect(tally.winners, isEmpty);
    expect(tally.percentOf('a'), 0);
    expect(tally.isEnded, isFalse);
  });

  group('votes', () {
    test('only the newest vote of each person counts', () {
      final tally = _count([
        _vote(_ada, 10, ['a']),
        _vote(_ada, 30, ['b']),
        _vote(_ada, 20, ['c']),
        _vote(_bob, 5, ['b']),
      ]);
      expect(tally.voters, {
        'b': [_bob, _ada],
      });
      expect(tally.voterCount, 2);
    });

    test('at the same time the smaller ID counts', () {
      final tally = _count([
        _vote(_ada, 10, ['a'], id: r'$2'),
        _vote(_ada, 10, ['b'], id: r'$1'),
        _vote(_ada, 10, ['c'], id: r'$3'),
      ]);
      expect(tally.voters, {
        'b': [_ada],
      });
    });

    test('an unknown answer spoils the whole vote, also the newest', () {
      final tally = _count([
        _vote(_ada, 10, ['a']),
        _vote(_ada, 20, ['b', 'unknown']),
        _vote(_bob, 10, ['']),
        _vote(_cleo, 10, ['b']),
      ], poll: _poll(most: 2));
      expect(tally.voters, {
        'b': [_cleo],
      });
      expect(tally.voterCount, 1);
      expect(tally.rejected, 2);
    });

    test('an empty vote takes the one before back', () {
      final tally = _count([
        _vote(_ada, 10, ['a']),
        _vote(_ada, 20, []),
      ]);
      expect(tally.voters, isEmpty);
      expect(tally.voterCount, 0);
      expect(tally.rejected, 0);
    });

    test('too many choices are cut before they are looked at', () {
      final tally = _count([
        _vote(_ada, 10, ['a', 'b', 'c']),
        _vote(_bob, 10, ['a', 'b', 'unknown']),
        _vote(_cleo, 10, ['unknown', 'a', 'b']),
        _vote(_me, 10, ['c', 'c', 'a']),
      ], poll: _poll(most: 2));
      expect(tally.voters, {
        'a': [_ada, _bob],
        'b': [_ada, _bob],
        // The same one twice is one, and takes the place of another.
        'c': [_me],
      });
      expect(tally.rejected, 1);
      expect(tally.ownOptionIds, {'c'});
    });

    test('more choices than answers are cut where the author said', () {
      // Three can be chosen of two. What comes third still has to be right.
      final poll = _poll(options: 2, most: 3);
      expect(poll.choices, 2);
      final tally = _count([
        _vote(_ada, 10, ['a', 'b', 'x']),
        _vote(_bob, 10, ['a', 'b', 'a', 'x']),
        _vote(_cleo, 10, ['a', 'a', 'b']),
      ], poll: poll);
      expect(tally.voters, {
        'a': [_bob, _cleo],
        'b': [_bob, _cleo],
      });
      expect(tally.rejected, 1);
    });

    test('shares are of the people, not of the choices', () {
      final tally = _count([
        _vote(_ada, 10, ['a', 'b']),
        _vote(_bob, 10, ['a']),
        _vote(_cleo, 10, ['a', 'c']),
      ], poll: _poll(most: 3));
      expect(tally.voterCount, 3);
      expect(tally.countOf('a'), 3);
      expect(tally.percentOf('a'), 100);
      expect(tally.percentOf('b'), 33);
      expect(tally.percentOf('c'), 33);
    });

    test('a third stays a third', () {
      final tally = _count([
        _vote(_ada, 1, ['a']),
        _vote(_bob, 1, ['b']),
        _vote(_cleo, 1, ['c']),
      ]);
      expect(
        [for (final id in 'abc'.split('')) tally.percentOf(id)],
        [33, 33, 33],
      );
    });

    test('all with the most votes win', () {
      final tally = _count([
        _vote(_ada, 1, ['a']),
        _vote(_bob, 1, ['b']),
      ]);
      expect(tally.winners, {'a', 'b'});
      expect(
        _count([
          _vote(_ada, 1, ['a']),
          _vote(_bob, 1, ['b']),
          _vote(_cleo, 1, ['b']),
        ]).winners,
        {'b'},
      );
    });

    test('an own vote on its way replaces the one before at once', () {
      final tally = _count([
        // The clock of this device is slow, and somebody has a fast one.
        _vote(_me, 5, ['b'], isSent: false),
        _vote(_me, 1000, ['a']),
      ]);
      expect(tally.ownOptionIds, {'b'});
      expect(tally.isOwnSending, isTrue);
      expect(tally.voters.keys, ['b']);
      expect(_count([_vote(_me, 1, const [])]).isOwnSending, isFalse);
    });
  });

  group('why an own vote does not count', () {
    OwnVoteProblem? problem(
      List<PollVote> votes, {
      PollResults results = PollResults.visible,
    }) => _count(
      [
        _vote(_ada, 9, ['x']),
        _vote(_ada, 60, ['a']),
        _vote(_bob, 9, null),
        _vote(_cleo, 9, ['a'], protection: Protection.none),
        ...votes,
      ],
      poll: _poll(results: results),
      ends: [if (results == PollResults.visible) _end(50)],
    ).ownProblem;

    final right = _vote(_me, 20, ['a']);

    test('is said only of the own one', () {
      expect(problem(const []), isNull);
      expect(problem([right]), isNull);
    });

    test('is said of each kind, and only of the newest', () {
      for (final (expected, vote) in [
        (OwnVoteProblem.invalid, (int time) => _vote(_me, time, ['x'])),
        (OwnVoteProblem.unreadable, (int time) => _vote(_me, time, null)),
        (
          OwnVoteProblem.unencrypted,
          (int time) => _vote(_me, time, ['a'], protection: Protection.none),
        ),
      ]) {
        for (final results in PollResults.values) {
          expect(problem([vote(30)], results: results), expected);
          expect(problem([right, vote(30)], results: results), expected);
          expect(problem([right, vote(10)], results: results), isNull);
        }
      }
      expect(problem([right, _vote(_me, 60, const [])]), OwnVoteProblem.late);
      PollVote clear(int time) =>
          _vote(_me, time, ['a'], protection: Protection.none);
      expect(
        problem([clear(10), right, clear(30)]),
        OwnVoteProblem.unencrypted,
      );
    });

    test('a clear vote after the end is not worth a word', () {
      final tally = _count(
        [
          _vote(_ada, 60, ['a'], protection: Protection.none),
        ],
        ends: [_end(50)],
      );
      expect((tally.unencrypted, tally.rejected), (0, 0));
    });
  });

  group('the end', () {
    final votes = [
      _vote(_ada, 10, ['a']),
      _vote(_bob, 20, ['b']),
      _vote(_cleo, 21, ['b']),
      _vote(_ada, 25, ['b']),
      _vote(_me, 30, ['c']),
    ];

    test('later votes do not count, one at the same time does', () {
      final tally = _count(votes, ends: [_end(20)]);
      expect(tally.endedAt, _at(20));
      expect(tally.voters, {
        'a': [_ada],
        'b': [_bob],
      });
      expect(tally.rejected, 3);
      expect(tally.ownProblem, OwnVoteProblem.late);
      expect(tally.ownOptionIds, isEmpty);
    });

    test('the earliest that counts is the end', () {
      final tally = _count(
        votes,
        ends: [
          _end(5, isAllowed: false),
          _end(7, protection: Protection.none),
          _end(25),
          _end(20, id: r'$b'),
          _end(20, id: r'$a'),
        ],
      );
      expect(tally.endedAt, _at(20));
      expect(tally.hasFalseEnd, isFalse);
    });

    test('nobody else can end it', () {
      final tally = _count(votes, ends: [_end(5, isAllowed: false)]);
      expect(tally.isEnded, isFalse);
      expect(tally.hasFalseEnd, isTrue);
      expect(tally.voterCount, 4);
      expect(_count(votes).hasFalseEnd, isFalse);
    });

    test('an own vote that waits is too late', () {
      final tally = _count(
        [
          _vote(_me, 10, ['a']),
          _vote(_me, 1, ['b'], isSent: false),
        ],
        ends: [_end(20)],
      );
      expect(tally.ownProblem, OwnVoteProblem.late);
      expect(tally.isOwnSending, isFalse);
      expect(tally.ownOptionIds, {'a'});
    });

    test('an end from long ago takes all votes, and that is said', () {
      final tally = _count(votes, ends: [_end(-1000000)]);
      expect(tally.voterCount, 0);
      expect(tally.rejected, 4);
    });

    test('is safe only with nothing missing', () {
      final ends = [_end(50)];
      expect(_count(votes, ends: ends).isFinal, isTrue);
      expect(_count(votes, ends: ends).isWinner('b'), isTrue);
      expect(_count(votes, ends: ends).isWinner('a'), isFalse);
      expect(_count(votes).isFinal, isFalse);
      expect(_count(votes).isWinner('b'), isFalse);
      for (final state in [PollVotesState.waiting, PollVotesState.missing]) {
        expect(_count(votes, ends: ends, state: state).isFinal, isFalse);
      }
      expect(
        _count([...votes, _vote('@x:x', 9, null)], ends: ends).isFinal,
        isFalse,
      );
    });
  });

  group('protection', () {
    // The table of the plan: how the vote or the end came, whether it counts,
    // and whether it is named.
    for (final ofPoll in Protection.values) {
      for (final protection in Protection.values) {
        test('a vote: ${protection.name}, the poll: ${ofPoll.name}', () {
          final counts =
              ofPoll == Protection.none || protection != Protection.none;
          final tally = _count([
            _vote(_ada, 10, ['a']),
            _vote(_ada, 20, ['b'], protection: protection),
          ], ofPoll: ofPoll);
          expect(tally.voters.keys, [counts ? 'b' : 'a']);
          expect(tally.unencrypted, counts ? 0 : 1);
          expect(
            tally.unconfirmed,
            protection == Protection.unconfirmed ? 1 : 0,
          );
        });

        test('an end: ${protection.name}, the poll: ${ofPoll.name}', () {
          final counts = switch ((ofPoll, protection)) {
            (Protection.none, _) => true,
            (_, Protection.none) => false,
            (Protection.unconfirmed, _) => true,
            (_, Protection.unconfirmed) => false,
            (Protection.restored, _) => true,
            (Protection.confirmed, _) => protection == Protection.confirmed,
          };
          final tally = _count(
            [
              _vote(_ada, 10, ['a']),
            ],
            ends: [_end(5, protection: protection)],
            ofPoll: ofPoll,
          );
          expect(tally.isEnded, counts);
          expect(tally.hasFalseEnd, !counts);
          expect(tally.voterCount, counts ? 0 : 1);
        });
      }
    }

    test('clear votes and ends change nothing in an encrypted poll', () {
      final honest = [
        _vote(_ada, 10, ['a']),
        _vote(_bob, 20, ['b']),
      ];
      final before = _count(honest);
      final after = _count(
        [
          ...honest,
          for (final (i, who) in [_ada, _bob, _cleo, _me].indexed)
            for (var n = 0; n < 5; n++)
              _vote(who, 100 * i + n, ['c'], protection: Protection.none),
          _vote(_ada, 30, null, protection: Protection.none),
          _vote(_ada, 40, const [], protection: Protection.none),
        ],
        ends: [_end(1, protection: Protection.none)],
      );
      expect(after.voters, before.voters);
      expect(after.winners, before.winners);
      expect(after.endedAt, isNull);
      expect(after.unreadable, 0);
      expect(after.ownOptionIds, isEmpty);
      // Of people, or one could make any number of it.
      expect(after.unencrypted, 4);
      expect(after.hasFalseEnd, isTrue);
    });

    test('votes from before the encryption still count', () {
      final tally = _count(
        [
          _vote(_ada, 10, ['a'], protection: Protection.none),
          _vote(_bob, 20, ['a']),
        ],
        ends: [_end(30)],
        ofPoll: Protection.none,
      );
      expect(tally.countOf('a'), 2);
      expect(tally.unencrypted, 0);
    });

    test('a vote that is taken back without certainty is named', () {
      final tally = _count([
        _vote(_ada, 10, ['a']),
        _vote(_ada, 20, const [], protection: Protection.unconfirmed),
      ]);
      expect(tally.voterCount, 0);
      expect(tally.unconfirmed, 1);
    });
  });

  group('what cannot be read', () {
    PollVote locked(String who, int time) =>
        _vote(who, time, null, protection: Protection.unconfirmed);

    test('is named once for each person, and the vote before counts', () {
      final tally = _count([
        _vote(_ada, 10, ['a']),
        locked(_ada, 20),
        locked(_ada, 21),
        locked(_bob, 5),
        _vote(_cleo, 30, ['b']),
        locked(_cleo, 29),
      ]);
      expect(tally.unreadable, 2);
      expect(tally.voters, {
        'a': [_ada],
        'b': [_cleo],
      });
      expect(tally.unconfirmed, 0);
      expect(tally.isComplete, isFalse);
    });

    test('is not missed after the end', () {
      final tally = _count([locked(_ada, 20)], ends: [_end(10)]);
      expect(tally.unreadable, 0);
      expect(tally.rejected, 0);
      expect(tally.isFinal, isTrue);
    });
  });

  test('a hidden poll holds nothing about others before its end', () {
    final poll = _poll(results: PollResults.hidden);
    final votes = [
      _vote(_me, 10, ['b']),
      _vote(_ada, 11, ['a']),
      _vote(_bob, 12, ['a', 'nothing']),
      _vote(_cleo, 13, null, protection: Protection.unconfirmed),
      _vote('@d:d', 13, ['a'], protection: Protection.unconfirmed),
      _vote('@e:e', 13, ['a'], protection: Protection.none),
      _vote('@f:f', 13, ['x']),
    ];
    final tally = _count(votes, poll: poll);
    // A change that came too late would say that somebody has voted.
    expect(poll.withVotes(tally, wasChangedLate: true).wasChangedLate, isFalse);
    // Equal to one that nobody else has voted in.
    expect(tally, _count([votes.first], poll: poll));
    expect(tally.isWithheld, isTrue);
    expect(tally.ownOptionIds, {'b'});
    expect(tally.voters, isEmpty);
    expect(tally.winners, isEmpty);
    expect(tally.voterCount, 0);
    expect(tally.countOf('b'), 0);

    // An end that does not count opens nothing.
    final still = _count(
      votes,
      poll: poll,
      ends: [
        _end(20, isAllowed: false),
        _end(20, protection: Protection.none),
      ],
    );
    expect(still.isWithheld, isTrue);
    expect(still.voters, isEmpty);
    expect(still.hasFalseEnd, isTrue);

    final ended = _count(votes, poll: poll, ends: [_end(20)]);
    expect(ended.isWithheld, isFalse);
    expect(ended.voterCount, 4);
    expect(poll.withVotes(ended, wasChangedLate: true).wasChangedLate, isTrue);
  });

  group('the last moment to change a poll', () {
    test('is the first vote or the end', () {
      expect(_lastChange(const []), isNull);
      expect(
        _lastChange([
          _vote(_ada, 20, ['a']),
          _vote(_bob, 10, null),
          _vote(_cleo, 12, ['']),
        ]),
        _at(10),
      );
      expect(
        _lastChange(
          [
            _vote(_ada, 20, ['a']),
          ],
          ends: [_end(15), _end(5, isAllowed: false)],
        ),
        _at(15),
      );
    });

    test('is not moved by what the server can write', () {
      final clear = [
        _vote(_ada, 5, ['a'], protection: Protection.none),
      ];
      final ends = [_end(6, protection: Protection.none)];
      expect(_lastChange(clear, ends: ends), isNull);
      expect(_lastChange(clear, ends: ends, ofPoll: Protection.none), _at(5));
      expect(
        _lastChange([
          _vote(_me, 5, ['a'], isSent: false),
        ]),
        isNull,
      );
    });
  });

  test('any mix of votes and ends counts as by the slow way', () {
    final random = Random(3381);
    T one<T>(List<T> from) => from[random.nextInt(from.length)];
    for (var round = 0; round < 300; round++) {
      final poll = _poll(
        options: 1 + random.nextInt(5),
        most: 1 + random.nextInt(3),
      );
      final ofPoll = one(Protection.values);
      final votes = [
        for (var i = 0; i < random.nextInt(30); i++)
          _vote(
            one([_me, _ada, _bob, _cleo]),
            random.nextInt(8),
            random.nextInt(6) == 0
                ? null
                : [
                    for (var n = 0; n < random.nextInt(4); n++)
                      one(['a', 'b', 'c', 'x']),
                  ],
            id: '\$$i',
            protection: one(Protection.values),
          ),
      ];
      final ends = [
        for (var i = 0; i < random.nextInt(3); i++)
          _end(
            random.nextInt(8),
            id: '\$e$i',
            isAllowed: random.nextBool(),
            protection: one(Protection.values),
          ),
      ];
      final tally = _count(votes, poll: poll, ends: ends, ofPoll: ofPoll);

      final valid = [
        for (final end in ends)
          if (end.isAllowed &&
              (ofPoll == Protection.none ||
                  end.protection.index >= ofPoll.index))
            end.time,
      ]..sort();
      expect(tally.endedAt, valid.firstOrNull);
      final voters = <String, Set<String>>{};
      for (final who in [_me, _ada, _bob, _cleo]) {
        final own = [
          for (final vote in votes)
            if (vote.senderId == who &&
                vote.optionIds != null &&
                (valid.isEmpty || !vote.time.isAfter(valid.first)) &&
                (ofPoll == Protection.none ||
                    vote.protection != Protection.none))
              vote,
        ];
        PollVote? last;
        for (final vote in own) {
          if (own.every(
            (o) =>
                o.time.isBefore(vote.time) ||
                o.time == vote.time && o.id.compareTo(vote.id) >= 0,
          )) {
            last = vote;
          }
        }
        final chosen = last?.optionIds!.take(poll.maxChoices).toSet() ?? {};
        if (chosen.every((id) => poll.options.any((o) => o.id == id))) {
          for (final id in chosen) {
            (voters[id] ??= {}).add(who);
          }
        }
      }
      expect({
        for (final MapEntry(:key, :value) in tally.voters.entries)
          key: value.toSet(),
      }, voters);
    }
  });

  test('a tally is equal only if all it says is', () {
    final all = [
      PollTally(),
      PollTally(
        voters: const {
          'a': [_ada],
        },
      ),
      PollTally(
        voters: const {
          'a': [_bob],
        },
      ),
      PollTally(
        voters: const {
          'b': [_ada],
        },
      ),
      PollTally(voterCount: 1),
      PollTally(ownOptionIds: const {'a'}),
      PollTally(ownOptionIds: const {'b'}),
      PollTally(endedAt: _at(1)),
      PollTally(isWithheld: true),
      PollTally(isOwnSending: true),
      PollTally(isEnding: true),
      for (final problem in OwnVoteProblem.values)
        PollTally(ownProblem: problem),
      PollTally(unreadable: 1),
      PollTally(unconfirmed: 1),
      PollTally(unencrypted: 1),
      PollTally(rejected: 1),
      PollTally(hasFalseEnd: true),
      PollTally(leavesOutIgnored: true),
      PollTally(votes: PollVotesState.missing),
    ];
    for (final (i, a) in all.indexed) {
      for (final (j, b) in all.indexed) {
        expect(a == b, i == j, reason: '$i and $j');
      }
    }
    final poll = _poll();
    expect(poll.withVotes(all[1]), isNot(poll));
    expect(poll.withVotes(all[1]), poll.withVotes(all[1]));
    expect(poll.withVotes(null, wasChangedLate: true), isNot(poll));
    expect(poll.withVotes(all[1]).withVotes(null), poll);
  });

  test('a new poll is read as it will be seen', () {
    final poll = NewPoll(
      question: '  Lunch\n\ttoday? ',
      options: ['Soup', '', ' \u200B ', 'Bread\u202E'],
    );
    expect(poll.question, 'Lunch today?');
    expect(poll.options, ['Soup', 'Bread']);
    expect((poll.maxChoices, poll.results), (1, PollResults.visible));
    expect(poll.problem, isNull);
    for (final (most, expected) in [
      (null, 3),
      (0, 1),
      (1, 1),
      (2, 2),
      (3, 3),
      (9, 3),
    ]) {
      final several = NewPoll(
        question: 'q',
        options: 'abc'.split(''),
        most: most,
      );
      expect(several.maxChoices, expected, reason: '$most');
    }
  });

  test('what is wrong with a new poll is known before it is sent', () {
    PollProblem? of(String question, List<String> options) =>
        NewPoll(question: question, options: options).problem;
    const two = ['a', 'b'];
    final many = [for (var i = 0; i < 20; i++) '$i'];
    expect(of('', two), PollProblem.noQuestion);
    expect(of(' \u200B', two), PollProblem.noQuestion);
    expect(of('q' * 340, two), isNull);
    expect(of('q' * 341, two), PollProblem.questionTooLong);
    // One sign that people see, two for a computer.
    expect(of('\u{1F355}' * 340, two), isNull);
    expect(of('q', ['a', ' ']), PollProblem.tooFew);
    expect(of('q', many), isNull);
    expect(of('q', [...many, 'x']), PollProblem.tooMany);
    expect(of('q', ['a' * 240, 'b']), isNull);
    expect(of('q', ['a' * 241, 'b']), PollProblem.optionTooLong);
    expect(of('q', ['a  b', ' a b']), PollProblem.twice);
    // In German these are two words.
    expect(of('q', ['Weg', 'weg']), isNull);
  });

  test('an end that waits stops the voting, but is no end', () {
    PollTally count({bool isEnded = false, PollResults? results}) => countPoll(
      _poll(results: results ?? PollResults.visible),
      ownId: _me,
      ofPoll: Protection.confirmed,
      votes: [
        _vote(_ada, 1, ['a']),
      ],
      ends: [if (isEnded) _end(5)],
      isEnding: true,
    );
    expect((count().isEnding, count().isEnded), (true, false));
    expect(count(results: PollResults.hidden).isEnding, isTrue);
    expect(
      (count(isEnded: true).isEnding, count(isEnded: true).isEnded),
      (false, true),
    );
  });

  test('five thousand votes take less than a frame', () {
    final votes = [
      for (var i = 0; i < 5000; i++)
        _vote('@person${i % 4000}:example.test', i, [
          'abcdefghijklmnopqrst'[i % 20],
          'a',
        ], protection: Protection.values[1 + i % 3]),
    ]..shuffle(Random(1));
    final ends = [for (var i = 0; i < 100; i++) _end(4900 + i)];
    final poll = _poll(options: 20, most: 20);
    final times = <int>[];
    for (var i = 0; i < 30; i++) {
      final watch = Stopwatch()..start();
      final tally = countPoll(
        poll,
        ownId: _me,
        ofPoll: Protection.unconfirmed,
        votes: votes,
        ends: ends,
      );
      times.add(watch.elapsedMicroseconds);
      expect(tally.voterCount, greaterThan(3900));
    }
    times.sort();
    printOnFailure('$times');
    // A busy machine must not decide, so the quickest is taken.
    expect(times.first, lessThan(16000));
  });
}
