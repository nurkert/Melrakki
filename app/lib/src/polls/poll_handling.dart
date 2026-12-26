// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../media/file_sending.dart';
import '../messages/poll_view.dart';
import 'end_poll_dialog.dart';
import 'poll_dialog.dart';
import 'poll_drafts.dart';
import 'poll_texts.dart';
import 'votes_dialog.dart';

/// What can be done with polls in a conversation: from the clip, in the card and
/// from the menu of a message.
mixin PollHandling<T extends ConsumerStatefulWidget> on FileSending<T> {
  /// The answer that the keyboard is at, in the poll with this key.
  ({String key, int at})? _answer;

  TimelineView get _view => ref.read(timelineProvider(chatId));

  /// Whether a new poll can go where the field writes to.
  bool canStartPoll(TimelineView view) =>
      canAttach(view) && view.state.rights.canStartPoll;

  /// For the menu of the clip. Null where the chat takes no polls.
  AppContextMenuEntry? pollSource(AppLocalizations texts) =>
      !canStartPoll(_view)
      ? null
      : AppContextMenuEntry(
          ref.read(pollDraftsProvider).of(chatId) == null
              ? texts.actionNewPoll
              : texts.pollContinue,
          AppIcons.poll,
          startPoll,
        );

  void startPoll() => unawaited(_openForm());

  void changePoll(Message message) {
    final barrier = message.delivery == Delivery.failed
        ? null
        : ref
              .read(timelineProvider(chatId).notifier)
              .polls
              ?.changeBarrier(message.id);
    if (barrier == null) return unawaited(_openForm(changes: message.key));
    if (barrier != PollBarrier.unknown) {
      // Nobody could get at it any more.
      ref.read(pollDraftsProvider).keep(chatId, null, changes: message.key);
    }
    // Only now, or a hidden poll would tell its author that somebody voted.
    say(AppLocalizations.of(context).pollBarrierOf(barrier));
  }

  Future<void> _openForm({String? changes}) async {
    final drafts = ref.read(pollDraftsProvider);
    final texts = AppLocalizations.of(context);
    final discarded = await showAppDialog<PollDraft>(
      context,
      closeLabel: texts.close,
      builder: (_) => PollDialog(
        chatId: chatId,
        to: chatName,
        changes: changes,
        onStored: () {
          if (mounted) onStored();
        },
      ),
    );
    if (!mounted) return;
    void open() {
      say(null);
      unawaited(_openForm(changes: changes));
    }

    if (discarded != null) {
      say(
        texts.pollDiscarded,
        isFragile: false,
        undo: () {
          drafts.keep(chatId, discarded, changes: changes);
          open();
        },
      );
    } else if (drafts.of(chatId, changes: changes) != null) {
      say(texts.pollKept, way: (label: texts.pollKeptGo, go: open));
    }
  }

  /// How the card of the poll [message] reacts. Null for everything else.
  PollWays? pollWays(TimelineView view, Message message) =>
      message.content is! PollContent
      ? null
      : (
          canVote: view.canVote(message),
          lacksRight: view.state.isMember && !view.state.rights.canVote,
          answer: _answer?.key == message.key ? _answer!.at : null,
        );

  /// Chooses an answer, or takes it back.
  void chooseAnswer(Message message, String optionId) {
    // It may have changed since the card was built.
    final now = _view.find(message.key);
    final poll = now?.content;
    if (now == null || poll is! PollContent || !_view.canVote(now)) return;
    final own = poll.tally?.ownOptionIds ?? const <String>{};
    final isOwn = own.contains(optionId);
    if (!isOwn && poll.choices > 1 && own.length >= poll.choices) {
      return say(AppLocalizations.of(context).pollChoicesFull(poll.choices));
    }
    _vote(
      now,
      isOwn
          ? own.difference({optionId})
          : {if (poll.choices > 1) ...own, optionId},
    );
  }

  void _vote(Message message, Set<String> optionIds) => unawaited(
    ref.read(timelineProvider(chatId).notifier).vote(message.id, optionIds),
  );

  void showVotes(Message message) =>
      _open(VotesDialog(chatId: chatId, messageKey: message.key));

  void _open(Widget dialog) => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => dialog,
    ),
  );

  // The keyboard goes to the message first, and with the arrows on to its
  // answers.

  /// The answer [by] places further in the poll with [key]. Up from the first
  /// one leads back to the message. False for everything else.
  bool stepAnswer(String key, int by) {
    final message = _view.find(key);
    final poll = message?.content;
    if (poll is! PollContent || !_view.canVote(message!)) return false;
    final before = _answer?.key == key ? _answer!.at : -1;
    final at = (before + by).clamp(-1, poll.options.length - 1);
    if (at != before) {
      setState(() => _answer = at < 0 ? null : (key: key, at: at));
    }
    return before >= 0 || at >= 0;
  }

  /// Whether Enter or the space bar was about an answer.
  bool chooseHere(String key) {
    final answer = _answer;
    final message = _view.find(key);
    final poll = message?.content;
    if (answer?.key != key || poll is! PollContent) return false;
    // It can have ended meanwhile, or have fewer answers.
    if (!_view.canVote(message!) || answer!.at >= poll.options.length) {
      setState(() => _answer = null);
      return false;
    }
    chooseAnswer(message, poll.options[answer.at].id);
    return true;
  }

  /// The keyboard is at the row with [key] now, null for none.
  void leaveAnswers(String? key) {
    if (_answer?.key != key) _answer = null;
  }

  /// For the menu of a message. [focus] gives the keyboard to its row.
  List<AppContextMenuEntry> pollEntries(
    AppLocalizations texts,
    Message message, {
    required VoidCallback focus,
    required ValueChanged<String> show,
  }) {
    final view = _view;
    final content = message.content;
    if (content case PollEndedContent(:final pollId, isConfirmed: true)) {
      return [
        AppContextMenuEntry(texts.pollShow, AppIcons.poll, () => show(pollId)),
      ];
    }
    if (content is! PollContent) return const [];
    final isShown = ref.read(shownResultsProvider).contains(message.key);
    final canVote = view.canVote(message);
    return [
      if (canVote && !isTouchPlatform)
        AppContextMenuEntry(texts.pollByKeys, AppIcons.keys, () {
          final own = content.tally?.ownOptionIds ?? const {};
          final at = content.options.indexWhere((o) => own.contains(o.id));
          focus();
          // After the row has the focus.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() => _answer = (key: message.key, at: at < 0 ? 0 : at));
          });
        }),
      if (canVote && (content.tally?.ownOptionIds.isNotEmpty ?? false))
        AppContextMenuEntry(
          texts.pollTakeBack,
          AppIcons.retry,
          () => _vote(message, const {}),
        ),
      if (canShowResult(content, isShown: isShown))
        AppContextMenuEntry(
          texts.pollShowResult,
          AppIcons.eye,
          () => ref.read(shownResultsProvider.notifier).show(message.key),
        ),
      if (hasVotesToShow(content, isShown: isShown))
        AppContextMenuEntry(
          texts.pollShowVotes,
          AppIcons.group,
          () => showVotes(message),
        ),
      if (view.canChangePoll(message))
        AppContextMenuEntry(
          texts.pollChange,
          AppIcons.edit,
          () => changePoll(message),
        ),
      if (view.canEndPoll(message))
        AppContextMenuEntry(
          texts.pollEnd,
          AppIcons.check,
          () => _open(EndPollDialog(chatId: chatId, messageKey: message.key)),
        ),
    ];
  }
}
