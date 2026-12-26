// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'matrix_client.dart';
import 'message_index.dart';
import 'poll_event.dart';
import 'untrusted.dart';

/// Votes, ends and changes of the polls in one open conversation.
final class PollActions {
  PollActions(
    this._client,
    this._room,
    this._index,
    this._queue, {
    required this.state,
    required this.requireSendable,
    required this.publish,
  });

  /// How long a choice can change before it leaves.
  static const pause = Duration(seconds: 1);

  static const _refused = AccountException(AccountFailure.refused);

  final MatrixClient _client;
  final Room _room;
  final MessageIndex _index;
  final ActionQueue _queue;

  /// What is shown now.
  final TimelineState Function() state;

  /// Fails while nothing can be sent to the chat.
  final void Function() requireSendable;
  final void Function() publish;

  /// By the ID that the poll had when somebody chose.
  final _choices = <String, _Choice>{};

  /// What is written of them, one after the other.
  Future<void> _noted = Future.value();

  /// The choices that become events, one after the other: each has to know
  /// what the one before has left behind.
  Future<void> _sending = Future.value();

  Message _pollAt(String id, bool Function(Message) isPossible) {
    final now = _index.nowOf(id);
    final message = state().messages.where((m) => m.id == now).firstOrNull;
    if (message == null || message.content is! PollContent) throw _refused;
    if (!isPossible(message)) {
      throw const AccountException.refused(RefusalReason.notAllowed);
    }
    return message;
  }

  Future<void> vote(String pollId, Set<String> optionIds) {
    requireSendable();
    final poll = _pollAt(pollId, state().canVote).content as PollContent;
    // In the order of the poll: that of the presses is nobody's business.
    final chosen = [
      for (final option in poll.options)
        if (optionIds.contains(option.id)) option.id,
    ];
    if (chosen.length != optionIds.length || chosen.length > poll.choices) {
      throw _refused;
    }
    final before = _choiceOf(pollId);
    final id = before?.$1 ?? pollId;
    final choice = _choices[id] = _Choice(
      _client.generateUniqueTransactionId(),
      chosen,
    );
    before?.$2
      ?..timer?.cancel()
      ..done.complete();
    _index.choose(pollId, chosen);
    _note(() => _queue.holdVote(_room.id, choice.id, id, chosen));
    publish();
    choice.timer = Timer(pause, () => unawaited(_leave(id)));
    return choice.done.future;
  }

  void _note(Future<void> Function() write) =>
      // Without it the choice is only not safe from the end of the program.
      _noted = _noted.then((_) => write()).onError((_, _) {});

  /// A poll that was not sent when somebody chose has another ID meanwhile.
  (String, _Choice)? _choiceOf(String pollId) {
    final now = _index.nowOf(pollId);
    for (final MapEntry(:key, :value) in _choices.entries) {
      if (_index.nowOf(key) == now) return (key, value);
    }
    return null;
  }

  /// Stores the choice for the poll [id] as an event. With [isClosing] nobody
  /// could hear why that is not possible. Then it becomes one all the same: the
  /// client does not let it out, and the poll offers it again.
  Future<void> _leave(String id, {bool isClosing = false}) async {
    final choice = _choices.remove(id);
    if (choice == null) return;
    choice.timer?.cancel();
    final turn = _sending.then((_) => _send(id, choice, isClosing: isClosing));
    _sending = turn.onError((_, _) {});
    try {
      await turn;
      choice.done.complete();
    } catch (e, trace) {
      choice.done.completeError(e, trace);
    } finally {
      _note(() => _queue.dropVote(choice.id));
      // Another one can have begun meanwhile.
      if (_choiceOf(id) == null) _index.choose(id, null);
      publish();
    }
  }

  Future<void> _send(
    String id,
    _Choice choice, {
    required bool isClosing,
  }) async {
    final optionIds = choice.optionIds;
    final event = _index.messageEvent(id);
    if (event?.redacted ?? false) return; // deleted meanwhile
    // The answers can have got other words since somebody chose one.
    if (_index.message(id)?.content case PollContent(:final options)
        when !{for (final option in options) option.id}
            .containsAll(optionIds)) {
      throw _refused;
    }
    // After a gap in the sync the poll is not among the messages any more.
    final poll = event?.eventId ?? _index.nowOf(id);
    if (event == null && !isEventId(poll)) return; // taken back
    final waiting = _index.unsentVotes(id);
    final sent = _index.sentChoice(id);
    final isSame =
        sent != null &&
        sent.length == optionIds.length &&
        sent.containsAll(optionIds);
    if (!isSame) {
      // Also after the end, if that has come meanwhile: then everybody sees the
      // same, and the poll says that it was too late.
      if (!isClosing) requireSendable();
      await _client.post(
        _room,
        voteContentFor(poll, optionIds),
        type: PollEventContent.responseType,
        id: choice.id,
      );
    }
    // Afterwards: nothing is lost if the program ends in between.
    for (final vote in waiting) {
      await _client.cancel(_room, vote.eventId);
    }
    // Before the next one looks at what is there.
    publish();
  }

  Future<void> end(String pollId) async {
    requireSendable();
    final poll = _pollAt(pollId, state().canEndPoll);
    // An own vote that is still open would be late.
    if (_choiceOf(pollId) case (final id, _)?) await _leave(id);
    await _sending;
    final failed = _index.unsentEnd(poll.id);
    if (failed != null) {
      if (failed.status.isError) await _client.postAgain(failed);
      return;
    }
    await _client.post(
      _room,
      pollEndContentFor(_index.nowOf(poll.id)),
      type: PollEventContent.endType,
    );
    publish();
  }

  Future<void> edit(String pollId, NewPoll poll) async {
    requireSendable();
    final message = _pollAt(pollId, state().canChangePoll);
    final event = _index.messageEvent(pollId);
    if (event == null || poll.problem != null) throw _refused;
    final before = message.content as PollContent;
    if (event.status.isError) {
      // Nobody has the first version, nor a vote for it.
      final below = _index.unsentInThread(pollId);
      final about = _index.unsentRelations(pollId);
      await _client.postAgain(
        event,
        content: {
          for (final key in ['m.mentions', 'm.relates_to'])
            key: ?event.content[key],
          ...pollContentFor(poll),
        },
      );
      for (final other in about) {
        await _client.cancel(_room, other.eventId);
      }
      for (final other in below) {
        if (other.status.isError) await _client.postAgain(other);
      }
      return publish();
    }
    if (_index.changeBarrier(pollId) != null) throw _refused;
    final waiting = _index.unsentRelations(pollId, onlyEdits: true);
    final isSame =
        poll.question == before.question &&
        poll.results == before.results &&
        poll.maxChoices == before.choices &&
        sameItems(poll.options, [for (final o in before.options) o.text]);
    if (isSame && waiting.isEmpty) return;
    final content = pollContentFor(poll, before: before);
    // As Element does it: an app that knows no changes shows nothing of it.
    await _client.post(_room, {
      'm.mentions': <String, Object?>{},
      'm.new_content': {...content, 'm.mentions': ?event.content['m.mentions']},
      'm.relates_to': {
        'rel_type': RelationshipTypes.edit,
        'event_id': event.eventId,
      },
    }, type: PollEventContent.startType);
    for (final other in waiting) {
      await _client.cancel(_room, other.eventId);
    }
    publish();
  }

  /// Stores what is still open.
  Future<void> close() async {
    for (final MapEntry(key: id, value: choice) in _choices.entries.toList()) {
      // Nobody is there any more who could hear of a failure.
      choice.done.future.ignore();
      await _leave(id, isClosing: true);
    }
    await _sending;
    await _noted;
  }
}

/// What somebody chooses at this moment in one poll.
final class _Choice {
  _Choice(this.id, this.optionIds);

  /// Of the event that it becomes.
  final String id;
  final List<String> optionIds;
  final done = Completer<void>();
  Timer? timer;
}
