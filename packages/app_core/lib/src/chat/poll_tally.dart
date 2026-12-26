// SPDX-License-Identifier: AGPL-3.0-or-later
part of 'message.dart';

/// What one event says about somebody's choice in a poll.
final class PollVote {
  const PollVote({
    required this.id,
    required this.senderId,
    required this.time,
    required this.optionIds,
    this.protection = Protection.confirmed,
    this.isSent = true,
  });

  final String id;
  final String senderId;

  /// By the clock of the server of the sender, who can set it as they like.
  final DateTime time;

  /// In the order of the vote. Empty if it takes back the one before. An ID
  /// that the poll does not have spoils the vote. Null if it cannot be read.
  final List<String>? optionIds;
  final Protection protection;

  /// False for an own one that waits. It counts as the newest.
  final bool isSent;
}

/// Somebody says that a poll is over.
final class PollEnd {
  const PollEnd({
    required this.id,
    required this.time,
    required this.isAllowed,
    this.protection = Protection.confirmed,
  });

  final String id;
  final DateTime time;

  /// Whether the sender is the author of the poll or may now delete the
  /// messages of others. What they were allowed to do then is not known.
  final bool isAllowed;
  final Protection protection;

  /// Whether it ends a poll that is as safe as [ofPoll]. Otherwise the server
  /// could end an encrypted one.
  bool counts(Protection ofPoll) =>
      isAllowed && protection.index >= ofPoll.index;
}

/// Whether all votes are here that the server knows.
enum PollVotesState {
  /// They are being asked for, or will be once somebody looks at the poll.
  waiting,
  complete,

  /// They could not be fetched, or there are too many.
  missing,
}

/// Why the newest own vote is not in the result.
enum OwnVoteProblem {
  /// It came after the end.
  late,

  /// It names an answer that the poll does not have.
  invalid,

  /// It came without the encryption of the poll, so it may be of the server.
  unencrypted,

  /// There is no key for it here.
  unreadable,
}

/// The result of a poll as far as it is known here.
///
/// While [isWithheld] it holds nothing about the votes of others, not even that
/// there are some, so that no screen can give it away.
final class PollTally {
  PollTally({
    Map<String, List<String>> voters = const {},
    Set<String> ownOptionIds = const {},
    Set<String> winners = const {},
    this.voterCount = 0,
    this.endedAt,
    this.isWithheld = false,
    this.isOwnSending = false,
    this.isEnding = false,
    this.ownProblem,
    this.unreadable = 0,
    this.unconfirmed = 0,
    this.unencrypted = 0,
    this.rejected = 0,
    this.hasFalseEnd = false,
    this.leavesOutIgnored = false,
    this.votes = PollVotesState.complete,
  }) : voters = Map.unmodifiable(voters),
       ownOptionIds = Set.unmodifiable(ownOptionIds),
       winners = Set.unmodifiable(winners);

  /// By the ID of an option the people who chose it, the earliest first. Options
  /// that nobody chose are missing.
  final Map<String, List<String>> voters;

  /// What the user chose, as far as it counts. Also while [isWithheld].
  final Set<String> ownOptionIds;

  /// All options with the highest number above zero.
  final Set<String> winners;

  /// How many people have a valid vote. With several choices it is less than
  /// all numbers together.
  final int voterCount;

  /// Null while the poll is open.
  final DateTime? endedAt;

  /// The poll hides its result until the end.
  final bool isWithheld;

  /// The server does not have the own vote yet.
  final bool isOwnSending;

  /// The user has ended it, but the server does not know that yet. Until then
  /// others can vote.
  final bool isEnding;

  /// Null if the newest own vote counts, or if there is none. An older one can
  /// count all the same, see [ownOptionIds].
  final OwnVoteProblem? ownProblem;

  /// People whose newest vote cannot be read here. An older one of theirs
  /// counts meanwhile.
  final int unreadable;

  /// People whose vote is counted although nothing shows that they wrote it.
  /// Also one that takes a vote back.
  final int unconfirmed;

  /// People in whose name a vote without encryption came for an encrypted poll.
  /// None of these count.
  final int unencrypted;

  /// People of whom a vote does not count, because it came after the end or fits
  /// no option.
  final int rejected;

  /// Somebody said that the poll is over, but it stays open: they may not end
  /// it, or it is not certain that it was them.
  final bool hasFalseEnd;

  /// The user ignores somebody here. Their votes are missing whether there are
  /// some or not: a server does not even send them.
  final bool leavesOutIgnored;
  final PollVotesState votes;

  bool get isEnded => endedAt != null;

  /// Whether no vote is known to be missing.
  bool get isComplete => votes == PollVotesState.complete && unreadable == 0;

  /// Whether nothing is known that could still change it.
  bool get isFinal => isEnded && isComplete;

  /// Whether an option has won. Nothing has while something could change it.
  bool isWinner(String optionId) => isFinal && winners.contains(optionId);

  int countOf(String optionId) => voters[optionId]?.length ?? 0;

  /// How many of all voters chose it, in whole percent. Together they can be
  /// more or less than 100.
  int percentOf(String optionId) =>
      voterCount == 0 ? 0 : (countOf(optionId) * 100 / voterCount).round();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PollTally &&
          other.voterCount == voterCount &&
          other.endedAt == endedAt &&
          other.isWithheld == isWithheld &&
          other.isOwnSending == isOwnSending &&
          other.isEnding == isEnding &&
          other.ownProblem == ownProblem &&
          other.unreadable == unreadable &&
          other.unconfirmed == unconfirmed &&
          other.unencrypted == unencrypted &&
          other.rejected == rejected &&
          other.hasFalseEnd == hasFalseEnd &&
          other.leavesOutIgnored == leavesOutIgnored &&
          other.votes == votes &&
          other.ownOptionIds.length == ownOptionIds.length &&
          other.ownOptionIds.containsAll(ownOptionIds) &&
          other.voters.length == voters.length &&
          voters.entries.every(
            (e) => sameItems(other.voters[e.key] ?? const [], e.value),
          );

  @override
  int get hashCode =>
      Object.hash(voterCount, endedAt, isWithheld, unreadable, votes);
}

/// Whether a vote is known not to be from its sender: it came without the
/// encryption that the poll has. The server could have written it.
bool _isForeign(PollVote vote, Protection ofPoll) =>
    vote.protection == Protection.none && ofPoll != Protection.none;

/// Of two votes of one person the one that counts. With equal time all devices
/// have to choose the same.
bool _isNewer(PollVote a, PollVote b) {
  if (a.isSent != b.isSent) return b.isSent;
  final order = a.time.compareTo(b.time);
  return order > 0 || order == 0 && a.id.compareTo(b.id) < 0;
}

/// The earliest of the [ends] that count.
PollEnd? _firstEnd(Iterable<PollEnd> ends, Protection ofPoll) {
  PollEnd? first;
  for (final end in ends) {
    if (!end.counts(ofPoll)) continue;
    final order = first == null ? -1 : end.time.compareTo(first.time);
    if (order < 0 || order == 0 && end.id.compareTo(first!.id) < 0) first = end;
  }
  return first;
}

/// Counts [votes] by the rules of MSC3381, in any order. It knows no clock and
/// asks nobody.
///
/// Everything is measured by the protection [ofPoll], not by that of the chat:
/// a poll from before the encryption keeps its votes.
PollTally countPoll(
  PollContent poll, {
  required String ownId,
  required Protection ofPoll,
  required Iterable<PollVote> votes,
  required Iterable<PollEnd> ends,
  bool leavesOutIgnored = false,
  bool isEnding = false,
  PollVotesState state = PollVotesState.complete,
}) {
  final end = _firstEnd(ends, ofPoll);
  final newest = <String, PollVote>{};
  final unreadable = <String, PollVote>{};
  final unencrypted = <String, PollVote>{};
  final late = <String>{};
  for (final vote in votes) {
    final person = vote.senderId;
    final isLate = end != null && (!vote.isSent || vote.time.isAfter(end.time));
    final optionIds = vote.optionIds;
    if (_isForeign(vote, ofPoll)) {
      if (isLate) continue;
      final before = unencrypted[person];
      if (before == null || _isNewer(vote, before)) unencrypted[person] = vote;
    } else if (isLate) {
      if (optionIds != null) late.add(person);
    } else {
      final known = optionIds == null ? unreadable : newest;
      final before = known[person];
      if (before == null || _isNewer(vote, before)) known[person] = vote;
    }
  }
  unreadable.removeWhere((person, vote) {
    final readable = newest[person];
    return readable != null && _isNewer(readable, vote);
  });

  final options = {for (final option in poll.options) option.id};
  final voters = <String, List<String>>{};
  final spoiled = <String>{};
  var own = const <String>{};
  var voterCount = 0;
  var unconfirmed = 0;
  final inOrder = newest.values.toList()
    ..sort((a, b) {
      final order = a.time.compareTo(b.time);
      return order != 0 ? order : a.senderId.compareTo(b.senderId);
    });
  for (final vote in inOrder) {
    if (vote.protection == Protection.unconfirmed) unconfirmed++;
    // What is too much is cut first, by the number its author wrote. What is
    // left has to be right as a whole.
    final chosen = {...vote.optionIds!.take(poll.maxChoices)};
    if (!options.containsAll(chosen)) {
      spoiled.add(vote.senderId);
      continue;
    }
    if (vote.senderId == ownId) own = chosen;
    if (chosen.isEmpty) continue;
    voterCount++;
    for (final id in chosen) {
      (voters[id] ??= []).add(vote.senderId);
    }
  }
  final isOwnSending = newest[ownId]?.isSent == false;
  final ownForeign = unencrypted[ownId];
  final ownProblem = late.contains(ownId)
      ? OwnVoteProblem.late
      : unreadable.containsKey(ownId)
      ? OwnVoteProblem.unreadable
      : ownForeign != null &&
            (newest[ownId] == null || _isNewer(ownForeign, newest[ownId]!))
      ? OwnVoteProblem.unencrypted
      : spoiled.contains(ownId)
      ? OwnVoteProblem.invalid
      : null;
  final hasFalseEnd = end == null && ends.isNotEmpty;
  if (end == null && poll.results == PollResults.hidden) {
    return PollTally(
      ownOptionIds: own,
      isWithheld: true,
      isOwnSending: isOwnSending,
      isEnding: isEnding,
      ownProblem: ownProblem,
      hasFalseEnd: hasFalseEnd,
      votes: state,
    );
  }
  final most = voters.values.fold(0, (most, v) => math.max(most, v.length));
  return PollTally(
    voters: voters,
    ownOptionIds: own,
    winners: {
      for (final MapEntry(:key, :value) in voters.entries)
        if (value.length == most) key,
    },
    voterCount: voterCount,
    endedAt: end?.time,
    isOwnSending: isOwnSending,
    isEnding: isEnding && end == null,
    ownProblem: ownProblem,
    unreadable: unreadable.length,
    unconfirmed: unconfirmed,
    unencrypted: unencrypted.length,
    rejected: late.union(spoiled).length,
    hasFalseEnd: hasFalseEnd,
    leavesOutIgnored: leavesOutIgnored,
    votes: state,
  );
}

/// Until when the author can change a poll: until the first vote or the end.
/// What they write later could turn a yes into a no. Null while there is
/// neither.
///
/// A vote that is spoiled or cannot be read counts here, because somebody has
/// looked at the poll. One that the server could have written does not.
DateTime? lastChangeOfPoll({
  required Protection ofPoll,
  required Iterable<PollVote> votes,
  required Iterable<PollEnd> ends,
}) {
  var first = _firstEnd(ends, ofPoll)?.time;
  for (final vote in votes) {
    if (!vote.isSent || _isForeign(vote, ofPoll)) continue;
    if (first == null || vote.time.isBefore(first)) first = vote.time;
  }
  return first;
}
