// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/timeline_controller.dart';
import '../shared/chat_texts.dart';

/// The polls whose result somebody wanted to see before voting, by the key of
/// their message. Only until the app locks.
final shownResultsProvider = NotifierProvider<ShownResults, Set<String>>(
  ShownResults.new,
);

final class ShownResults extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void show(String messageKey) => state = {...state, messageKey};
}

/// Whether the result is there but not to be seen yet: numbers that come first
/// would lead people.
bool canShowResult(PollContent poll, {required bool isShown}) =>
    switch (poll.tally) {
      null => false,
      final tally =>
        !isShown &&
            !tally.isWithheld &&
            !tally.isEnded &&
            tally.ownOptionIds.isEmpty,
    };

/// Whether somebody may look now at who voted for what.
bool hasVotesToShow(PollContent poll, {required bool isShown}) =>
    (poll.tally?.voterCount ?? 0) > 0 && !canShowResult(poll, isShown: isShown);

/// How the card of a poll reacts.
typedef PollWays = ({
  bool canVote,

  /// Whether the user may not vote in this chat at all.
  bool lacksRight,

  /// The answer that the keyboard is at.
  int? answer,
});

/// What there is to know about the result of a [PollContent].
typedef PollRemarks = ({
  /// Why the own vote does not count.
  String? own,

  /// What is uncertain, the most important first.
  List<({String inShort, String text})> doubts,

  /// What only follows from the rules.
  List<String> rules,
});

/// Before the result [isShown], only what is about the poll itself.
PollRemarks remarksOn(
  AppLocalizations texts,
  PollContent poll, {
  required bool isShown,
}) {
  final tally = poll.tally;
  if (tally == null) return (own: null, doubts: const [], rules: const []);
  final hasResult = !tally.isWithheld && !canShowResult(poll, isShown: isShown);
  final problem = tally.ownProblem;
  // The own vote has its own words and is not counted a second time.
  int others(int count, Set<OwnVoteProblem> problems) =>
      !hasResult ? 0 : count - (problems.contains(problem) ? 1 : 0);
  final unreadable = others(tally.unreadable, {OwnVoteProblem.unreadable});
  final unconfirmed = others(tally.unconfirmed, const {});
  final unencrypted = others(tally.unencrypted, {OwnVoteProblem.unencrypted});
  final rejected = others(tally.rejected, {
    OwnVoteProblem.late,
    OwnVoteProblem.invalid,
  });
  ({String inShort, String text}) same(String text) =>
      (inShort: text, text: text);
  return (
    own: switch (problem) {
      null => null,
      OwnVoteProblem.late when tally.ownOptionIds.isNotEmpty =>
        texts.pollOwnChangeLate,
      OwnVoteProblem.late => texts.pollOwnLate,
      OwnVoteProblem.invalid => texts.pollOwnInvalid,
      OwnVoteProblem.unencrypted => texts.pollOwnUnencrypted,
      OwnVoteProblem.unreadable => texts.pollOwnUnreadable,
    },
    doubts: [
      if (hasResult && tally.votes == PollVotesState.missing)
        (inShort: texts.pollMayMiss, text: texts.pollMayMissWhy),
      if (unreadable > 0) same(texts.pollUnreadable(unreadable)),
      if (tally.hasFalseEnd)
        (inShort: texts.pollFalseEndShort, text: texts.pollFalseEnd),
      if (poll.wasChangedLate)
        (inShort: texts.pollChangedLateShort, text: texts.pollChangedLate),
      if (unconfirmed > 0) same(texts.pollUnconfirmed(unconfirmed)),
      if (unencrypted > 0) same(texts.pollUnencrypted(unencrypted)),
    ],
    rules: [
      if (rejected > 0) texts.pollRejected(rejected),
      if (hasResult && tally.leavesOutIgnored) texts.pollIgnored,
    ],
  );
}

/// Whether the card of a poll can have another height than [before].
bool changesHeight(PollContent before, PollContent now) {
  ({bool? isEnded, bool? hasOwn, bool? hasVotes, int notes}) of(
    PollContent poll,
  ) {
    final tally = poll.tally;
    return (
      isEnded: tally?.isEnded,
      hasOwn: tally?.ownOptionIds.isNotEmpty,
      hasVotes: (tally?.voterCount ?? 0) > 0,
      notes: Object.hash(
        tally?.isOwnSending,
        tally?.isEnding,
        tally?.ownProblem,
        tally?.votes,
        tally?.hasFalseEnd,
        tally?.leavesOutIgnored,
        poll.wasChangedLate,
        (tally?.unreadable ?? 0) > 0,
        (tally?.unconfirmed ?? 0) > 0,
        (tally?.unencrypted ?? 0) > 0,
        (tally?.rejected ?? 0) > 0,
      ),
    );
  }

  return before.question != now.question ||
      !sameItems(before.options, now.options) ||
      of(before) != of(now);
}

/// What stands in the bubble of a [message] with a [poll].
AppBubbleMedia pollMedia(
  Message message,
  PollContent poll, {
  required String chatId,
  required PollWays ways,
  required ValueChanged<String> onChoose,
  required VoidCallback onVotes,
  required VoidCallback onDetails,
  required SearchQuery? found,
}) => AppBubbleMedia(
  speaks: true,
  fades: true,
  width: (widest) => math.min(widest, AppPoll.width),
  builder: (context, _) => PollView(
    chatId: chatId,
    message: message,
    poll: poll,
    ways: ways,
    onChoose: onChoose,
    onVotes: onVotes,
    onDetails: onDetails,
    found: found,
  ),
);

/// One poll. As long as it is on the screen, its votes are asked for.
class PollView extends ConsumerStatefulWidget {
  const PollView({
    super.key,
    required this.chatId,
    required this.message,
    required this.poll,
    required this.ways,
    required this.onChoose,
    required this.onVotes,
    required this.onDetails,
    this.found,
  });

  final String chatId;
  final Message message;
  final PollContent poll;
  final PollWays ways;

  /// With the ID of the answer that was pressed.
  final ValueChanged<String> onChoose;

  /// Opens who voted for what.
  final VoidCallback onVotes;

  /// Opens the details of the message, with all [remarksOn] the result.
  final VoidCallback onDetails;
  final SearchQuery? found;

  @override
  ConsumerState<PollView> createState() => _PollViewState();
}

class _PollViewState extends ConsumerState<PollView> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PollView old) {
    super.didUpdateWidget(old);
    _load();
  }

  void _load() {
    if (widget.poll.tally?.votes != PollVotesState.waiting) return;
    // Not while the tree is built.
    scheduleMicrotask(() {
      if (!mounted) return;
      ref
          .read(timelineProvider(widget.chatId).notifier)
          .polls
          ?.loadVotes(widget.message.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final PollView(:poll, :message) = widget;
    final isShown = ref.watch(
      shownResultsProvider.select((shown) => shown.contains(message.key)),
    );
    final canShow = canShowResult(poll, isShown: isShown);
    // Without a word about the result there is nothing to be uncertain about.
    final tally = canShow ? null : poll.tally;
    final hasResult = tally != null && !tally.isWithheld;
    final remarks = remarksOn(texts, poll, isShown: isShown);
    final percent = NumberFormat.percentPattern(texts.localeName);
    final number = NumberFormat.decimalPattern(texts.localeName);
    List<TextRange> marks(String text) => [
      for (final mark in widget.found?.marksIn(text) ?? const <TextMark>[])
        TextRange(start: mark.start, end: mark.end),
    ];
    return AppPoll(
      question: poll.question,
      found: marks(poll.question),
      rule: poll.choices == 1
          ? texts.pollOneChoice
          : texts.pollUpToChoices(poll.choices),
      takesSeveral: poll.choices > 1,
      onAccent: message.isMine,
      options: [
        for (final (i, option) in poll.options.indexed)
          AppPollOption(
            text: option.text,
            found: marks(option.text),
            isOwn: poll.tally?.ownOptionIds.contains(option.id) ?? false,
            share: !hasResult
                ? null
                : (
                    text:
                        '${number.format(tally.countOf(option.id))} · '
                        '${percent.format(tally.percentOf(option.id) / 100)}',
                    part: tally.voterCount == 0
                        ? 0
                        : tally.countOf(option.id) / tally.voterCount,
                    isWinner: tally.isWinner(option.id),
                  ),
            label: [
              texts.pollSpokenOption(
                texts.said(option.text),
                i + 1,
                poll.options.length,
              ),
              if (poll.tally?.ownOptionIds.contains(option.id) ?? false)
                poll.tally!.isOwnSending
                    ? texts.pollSpokenOwnWaits
                    : texts.pollSpokenOwn,
              if (hasResult)
                texts.pollSpokenShare(
                  tally.countOf(option.id),
                  tally.voterCount,
                  percent.format(tally.percentOf(option.id) / 100),
                ),
              if (hasResult && tally.isWinner(option.id)) texts.pollSpokenMost,
            ].join(', '),
            isAt: widget.ways.answer == i,
            onPressed: widget.ways.canVote
                ? () => widget.onChoose(option.id)
                : null,
          ),
      ],
      status: _status(texts),
      isWaiting: poll.tally?.isOwnSending ?? false,
      votesLabel: texts.pollShowVotes,
      onVotes: hasVotesToShow(poll, isShown: isShown) ? widget.onVotes : null,
      ownNote: remarks.own,
      doubt: remarks.doubts.firstOrNull?.inShort,
      moreLabel: texts.menuDetails,
      onMore: remarks.doubts.isEmpty && remarks.rules.isEmpty
          ? null
          : widget.onDetails,
      showLabel: texts.pollShowResult,
      onShow: canShow
          ? () => ref.read(shownResultsProvider.notifier).show(message.key)
          : null,
    );
  }

  /// What waits stands in place of the number, so that the card keeps its
  /// height while a vote is on its way.
  String _status(AppLocalizations texts) {
    final tally = widget.poll.tally;
    if (tally == null) return '';
    final isOpen = !tally.isEnded;
    return [
      if (isOpen && tally.isEnding)
        texts.pollEnding
      else if (isOpen && tally.isOwnSending)
        texts.pollOwnSending
      else
        [
          if (tally.isEnded) texts.contentPollEnded,
          tally.isWithheld
              ? texts.pollWhenEnded
              : tally.votes == PollVotesState.complete
              ? texts.pollVotes(tally.voterCount)
              // Until all are here it must not look like the whole number.
              : texts.pollVotesAtLeast(tally.voterCount),
        ].join(' · '),
      if (isOpen && widget.ways.lacksRight) texts.pollNoRight,
    ].join('\n');
  }
}
