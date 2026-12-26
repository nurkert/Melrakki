// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'fake_timeline.dart';

final _noon = DateTime.utc(2026, 1, 1, 12);

/// A poll whose answers have the IDs a, b, c and so on.
PollContent samplePoll(
  String question,
  List<String> answers, {
  int most = 1,
  PollResults results = PollResults.visible,
}) => PollContent(
  question: question,
  options: [
    for (final (i, answer) in answers.indexed)
      PollOption(String.fromCharCode(97 + i), answer),
  ],
  maxChoices: most,
  results: results,
);

PollVote sampleVote(
  String who,
  String chosen, {
  Protection protection = Protection.confirmed,
  bool isReadable = true,
  int minute = 0,
}) => PollVote(
  id: newId('v'),
  senderId: who,
  time: _noon.add(Duration(minutes: minute)),
  optionIds: isReadable ? chosen.split('') : null,
  protection: protection,
);

/// [counts] votes of people who are not here, for a, b, c and so on.
List<PollVote> someVotes(List<int> counts) => [
  for (final (i, count) in counts.indexed)
    for (var n = 0; n < count; n++)
      sampleVote('@guest$i-$n:example.org', String.fromCharCode(97 + i)),
];

extension Counted on PollContent {
  /// With [votes] as the app counts them for Anna.
  PollContent counted(
    List<PollVote> votes, {
    bool isEnded = false,
    bool hasFalseEnd = false,
    bool wasChangedLate = false,
    bool leavesOutIgnored = false,
    PollVotesState state = PollVotesState.complete,
  }) => withVotes(
    countPoll(
      this,
      ownId: anna,
      ofPoll: Protection.confirmed,
      votes: votes,
      ends: [
        if (isEnded || hasFalseEnd)
          PollEnd(
            id: newId('e'),
            time: _noon.add(const Duration(minutes: 30)),
            isAllowed: isEnded,
          ),
      ],
      leavesOutIgnored: leavesOutIgnored,
      state: state,
    ),
    wasChangedLate: wasChangedLate,
  );
}
