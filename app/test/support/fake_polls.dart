// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_core/app_core.dart';

import 'fake_timeline.dart';

/// The polls of a [FakeTimeline]. A vote leaves at once: that it waits for a
/// second is a matter of app_matrix.
final class FakePolls implements ChatPolls {
  FakePolls(this._timeline);

  final FakeTimeline _timeline;

  /// What was sent, in this order.
  final changed = <NewPoll>[];

  /// Stands against every change.
  PollBarrier? barrier;

  @override
  void loadVotes(String pollId) => _timeline.calls.add('votes $pollId');

  @override
  Future<void> vote(String pollId, Set<String> optionIds) =>
      _timeline.vote(pollId, optionIds);

  @override
  Future<void> end(String pollId) => _timeline.endPoll(pollId);

  @override
  PollBarrier? changeBarrier(String pollId) => barrier;

  @override
  Future<void> edit(String pollId, NewPoll poll) async {
    require(barrier == null);
    await _timeline.changePoll(pollId, poll);
    changed.add(poll);
  }

  @override
  Future<Map<String, Person>> votersOf(String pollId) async => {
    for (final message in _timeline.state.messages)
      if (message.content case PollContent(:final tally?)
          when message.id == pollId)
        for (final ids in tally.voters.values)
          for (final id in ids) id: person(id),
  };
}

/// A [poll] as it stands in the conversation of its author.
PollContent pollOf(NewPoll poll) => PollContent(
  question: poll.question,
  options: [
    for (final (i, text) in poll.options.indexed)
      PollOption(String.fromCharCode(97 + i), text),
  ],
  maxChoices: poll.maxChoices,
  results: poll.results,
).withVotes(PollTally(isWithheld: poll.results == PollResults.hidden));

extension FakeVotes on PollContent {
  /// Anna chooses exactly [chosen].
  PollContent withOwn(Set<String> chosen, {bool isSending = false}) =>
      _with(tally!, chosen: chosen, isSending: isSending);

  PollContent withEnd({required bool isSent}) => _with(
    tally!,
    chosen: tally!.ownOptionIds,
    isSending: tally!.isOwnSending,
    isEnding: !isSent,
    endedAt: isSent ? DateTime.now() : null,
  );

  PollContent _with(
    PollTally before, {
    required Set<String> chosen,
    required bool isSending,
    bool isEnding = false,
    DateTime? endedAt,
  }) {
    final voters = before.isWithheld
        ? const <String, List<String>>{}
        : {
            for (final option in options)
              option.id: [
                ...?before.voters[option.id]?.where((id) => id != anna),
                if (chosen.contains(option.id)) anna,
              ],
          };
    voters.removeWhere((_, ids) => ids.isEmpty);
    final most = voters.values.fold(0, (n, ids) => math.max(n, ids.length));
    return withVotes(
      PollTally(
        voters: voters,
        ownOptionIds: chosen,
        winners: {
          for (final MapEntry(:key, :value) in voters.entries)
            if (value.length == most) key,
        },
        voterCount: {for (final ids in voters.values) ...ids}.length,
        endedAt: endedAt ?? before.endedAt,
        isWithheld: before.isWithheld && endedAt == null,
        isOwnSending: isSending,
        isEnding: isEnding,
        votes: before.votes,
      ),
    );
  }
}
