// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../media/chosen_files.dart' show RefusedFiles;
import 'chat_actions.dart';
import 'deletions.dart';
import 'drafts.dart';
import 'session_providers.dart';
import 'timeline_rows.dart';

@immutable
final class TimelineView {
  const TimelineView._({
    required this.state,
    required this.rows,
    this.gone = const {},
    this.isOpen = false,
    this.isLoadingOlder = false,
    this.loadFailure,
    this.failure,
  });

  TimelineView.closed({this.loadFailure})
    : state = TimelineState(messages: const [], hasOlder: false, issues: []),
      rows = TimelineRows(const []),
      gone = const {},
      isOpen = false,
      isLoadingOlder = false,
      failure = null;

  final TimelineState state;
  final TimelineRows rows;

  /// IDs of messages that are shown as deleted while that can be undone.
  final Set<String> gone;

  /// False until the messages of this device are read.
  final bool isOpen;
  final bool isLoadingOlder;

  /// Why the messages, or older ones, could not be loaded.
  final AccountFailure? loadFailure;

  /// Why the last thing that was asked for was not accepted, such as a reaction.
  /// Null in between, so that the same twice is heard twice. For a text that was
  /// not sent there is [Drafts.failureOf].
  final AccountFailure? failure;

  /// Newest first.
  List<Message> get messages => state.messages;
  List<RecipientIssue> get issues => state.issues;
  bool get hasOlder => state.hasOlder;

  /// Names that several people in the chat have, see [comparableName].
  Set<String> get sharedNames => {
    for (final message in messages)
      if (message.isNameShared) comparableName(message.senderName),
  };

  /// People whose identity has changed. Nothing is sent until it is confirmed.
  Iterable<RecipientIssue> get changedIdentities =>
      issues.where((i) => i.problem == RecipientProblem.identityChanged);

  bool get canSend =>
      isOpen && state.rights.canSend && changedIdentities.isEmpty;

  /// By its ID, or by the key it keeps.
  Message? find(String? id) => id == null
      ? null
      : messages.where((m) => m.id == id || m.key == id).firstOrNull;

  bool canReply(Message m) => !gone.contains(m.id) && state.canReply(m);
  bool canReplyInThread(Message m) =>
      !gone.contains(m.id) && state.canReplyInThread(m);
  bool canEdit(Message m) =>
      !gone.contains(m.id) && canSend && state.canEdit(m);
  bool canReact(Message m) =>
      !gone.contains(m.id) && changedIdentities.isEmpty && state.canReact(m);
  bool canVote(Message m) =>
      !gone.contains(m.id) && changedIdentities.isEmpty && state.canVote(m);
  bool canEndPoll(Message m) =>
      !gone.contains(m.id) && changedIdentities.isEmpty && state.canEndPoll(m);
  bool canChangePoll(Message m) =>
      !gone.contains(m.id) &&
      changedIdentities.isEmpty &&
      state.canChangePoll(m);
  bool canPin(Message m) => !gone.contains(m.id) && state.canPin(m);
  bool canDelete(Message m) => !gone.contains(m.id) && state.canDelete(m);
  bool isPinned(Message m) => state.pins.any(
    (p) => p.message.id == m.id && p.pending?.delivery != Delivery.failed,
  );

  /// Messages and changes that were refused, the oldest first.
  List<String> get failed => [
    for (final m in messages.reversed) ...failedOf(m),
  ];

  static List<String> failedOf(Message m) => [
    if (m.delivery == Delivery.failed) m.id,
    for (final change in m.pending)
      if (change.delivery == Delivery.failed) change.id,
  ];

  TimelineView copyWith({
    TimelineState? state,
    TimelineRows? rows,
    Set<String>? gone,
    bool? isLoadingOlder,
    AccountFailure? Function()? loadFailure,
    AccountFailure? Function()? failure,
  }) => TimelineView._(
    state: state ?? this.state,
    rows: rows ?? this.rows,
    gone: gone ?? this.gone,
    isOpen: state != null || isOpen,
    isLoadingOlder: isLoadingOlder ?? this.isLoadingOlder,
    loadFailure: loadFailure == null ? this.loadFailure : loadFailure(),
    failure: failure == null ? this.failure : failure(),
  );
}

/// How the search for a message that is not loaded ended.
enum Search { found, missing, failed, stopped, tooFar }

/// Where something goes, and which answer of the draft is settled with it. What
/// is prepared for a while notes it when somebody presses Send: a tab that is
/// chosen meanwhile is about the next one.
typedef Destination = ({SendTarget target, DraftTarget? answer});

/// The messages of one chat, as long as somebody looks at it.
final timelineProvider = NotifierProvider.autoDispose
    .family<TimelineController, TimelineView, String>(TimelineController.new);

final class TimelineController extends Notifier<TimelineView> {
  TimelineController(this.chatId);

  final String chatId;
  ChatTimeline? _timeline;
  StreamSubscription<void>? _updates;
  Timer? _undoing;
  late Deletions _deletions;
  late ChatActions _toasts;

  /// What was deleted within the time to undo it.
  final _undoable = <String>{};

  /// Counts up, so that an older search notices that it is over.
  int _search = 0;

  @override
  TimelineView build() {
    _deletions = ref.read(deletionsProvider);
    _toasts = ref.read(chatToastProvider.notifier);
    ref.onDispose(() {
      _search++;
      _undoing?.cancel();
      unawaited(_updates?.cancel());
      final timeline = _timeline;
      _timeline = null;
      if (timeline != null) unawaited(_leave(timeline));
    });
    // Not before the first state is there.
    unawaited(Future(open));
    return TimelineView.closed();
  }

  /// Who leaves does not undo any more.
  Future<void> _leave(ChatTimeline timeline) async {
    final left = _deletions.of(chatId);
    if (left.isNotEmpty) {
      // Nobody looks at this chat any more, so it is said elsewhere.
      _toasts.sayNotDeleted(await _deletions.finish(chatId, timeline, left));
    }
    await timeline.close();
  }

  /// Also tries again after a failure.
  Future<void> open() async {
    if (!ref.mounted || _timeline != null) return;
    final account = ref.read(accountProvider);
    final ChatTimeline timeline;
    try {
      timeline = await account.openTimeline(chatId);
    } on AccountException catch (e) {
      if (ref.mounted) state = TimelineView.closed(loadFailure: e.failure);
      return;
    }
    if (!ref.mounted) return unawaited(timeline.close());
    _timeline = timeline;
    _updates = timeline.states.listen(_show);
    state = state.copyWith(
      state: timeline.state,
      rows: TimelineRows(timeline.state.messages),
      gone: _deletions.of(chatId).toSet(),
      loadFailure: () => null,
    );
    // From before the app was locked.
    if (state.gone.isNotEmpty) await _delete(state.gone);
  }

  /// Where whatever is sent now goes. Texts, files, voices and everything else
  /// ask here, and the field shows the same: see [Drafts.sendTargetOf].
  SendTarget get sendTarget => ref.read(draftsProvider).sendTargetOf(chatId);

  Destination get destination {
    final target = ref.read(draftsProvider).targetOf(chatId);
    return (
      target: sendTarget,
      answer: target?.use == DraftUse.reply ? target : null,
    );
  }

  /// Loads up to a message that this device has, without a word if it has not.
  Future<void> loadStored(String messageId) async {
    final timeline = _timeline;
    if (timeline == null || state.find(messageId) != null) return;
    await failureIn(
      () => timeline.loadUntil(messageId, isStopped: () => !ref.mounted),
    );
  }

  /// The files of the chat. Null until it is open.
  ChatAttachments? get attachments => _timeline?.attachments;

  /// The polls of the chat. Null until it is open.
  ChatPolls? get polls => _timeline?.polls;

  /// Whether all [files] are stored as messages. Only then the draft goes,
  /// whose text is the caption of the first one, see [Drafts.onSent].
  ///
  /// With [insteadOf] they take the place of own messages that were refused,
  /// and the draft stays as it is.
  Future<bool> sendFiles(
    List<NewAttachment> files,
    String draft, {
    required Destination to,
    RefusedFiles? insteadOf,
  }) async {
    if (insteadOf != null) {
      final isStored = await _change(
        (t) => t.attachments.send(files, target: insteadOf.target),
      );
      if (isStored) {
        for (final id in insteadOf.messageIds) {
          await cancel(id);
        }
      }
      return isStored;
    }
    final drafts = ref.read(draftsProvider);
    final isStored = await _change(
      (t) => t.attachments.send(files, target: to.target),
    );
    if (isStored) drafts.onSent(chatId, draft, to.answer);
    return isStored;
  }

  /// Stores a voice message. The text of the draft stays.
  Future<bool> sendVoice(NewAttachment voice, Destination to) =>
      sendFiles([voice], '', to: to);

  /// Stores something new that is neither text nor file, and says why if that
  /// fails. It answers what the draft answers, and the text of the draft stays.
  Future<AccountFailure?> sendNew(NewContent content) async {
    // This controller may be gone when it is stored.
    final drafts = ref.read(draftsProvider);
    final to = destination;
    final failure = await _ask((t) => t.sendNew(content, target: to.target));
    if (failure == null) drafts.onSent(chatId, '', to.answer);
    return failure;
  }

  Future<bool> vote(String pollId, Set<String> optionIds) =>
      _change((t) => t.polls.vote(pollId, optionIds));

  /// The failure is for the dialog that asks.
  Future<AccountFailure?> endPoll(String pollId) =>
      _ask((t) => t.polls.end(pollId));
  Future<AccountFailure?> changePoll(String pollId, NewPoll poll) =>
      _ask((t) => t.polls.edit(pollId, poll));

  /// The same for what has nothing to do with the draft of this chat: it answers
  /// nothing, and the draft stays as it is.
  Future<AccountFailure?> sendApart(NewContent content) =>
      _ask((t) => t.sendNew(content));

  void _show(TimelineState next) =>
      state = state.copyWith(state: next, rows: state.rows.next(next));

  Future<void> loadOlder() async {
    final timeline = _timeline;
    if (timeline == null || state.isLoadingOlder || !state.hasOlder) return;
    state = state.copyWith(isLoadingOlder: true, loadFailure: () => null);
    final failure = await failureIn(timeline.loadOlder);
    if (!ref.mounted) return;
    state = state.copyWith(isLoadingOlder: false, loadFailure: () => failure);
  }

  /// Loads older messages until [messageId] is among them, at once if this
  /// device has it. Otherwise only the server says when there are none left, so
  /// a search that nobody watches and can stop needs a limit of [pages].
  Future<Search> search(String messageId, {int? pages}) async {
    final search = ++_search;
    var loaded = 0;
    final timeline = _timeline;
    if (timeline != null && state.find(messageId) == null) {
      // If this fails, the pages below say why.
      await failureIn(
        () => timeline.loadUntil(
          messageId,
          isStopped: () => search != _search || !ref.mounted,
        ),
      );
      // The state with the new messages comes a moment later.
      await Future<void>.delayed(Duration.zero);
      if (!ref.mounted || search != _search) return Search.stopped;
    }
    while (state.find(messageId) == null) {
      if (!state.hasOlder) return Search.missing;
      final count = state.messages.length;
      if (state.isLoadingOlder) {
        // The page that somebody scrolled to comes first.
        await Future<void>.delayed(AppDurations.fast);
      } else {
        if (loaded++ == pages) return Search.tooFar;
        await loadOlder();
        if (search == _search && state.loadFailure != null) {
          return Search.failed;
        }
        // The state with the new messages comes a moment later.
        if (search == _search && state.messages.length == count) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (search != _search) return Search.stopped;
    }
    return Search.found;
  }

  void stopSearch() => _search++;

  /// Whether [text] is stored: as a new message, or in the place of the old
  /// text. Only then its draft goes, see [Drafts.onSent], and otherwise the
  /// draft knows why, see [Drafts.failureOf].
  Future<bool> send(String text) async {
    // This controller may be gone when the message is stored.
    final drafts = ref.read(draftsProvider);
    final target = drafts.targetOf(chatId);
    final sendTarget = this.sendTarget;
    final sent = text.trim();
    final failure = await _ask(
      (t) => switch (target?.use) {
        DraftUse.edit => t.edit(target!.messageId, sent),
        DraftUse.reply || null => t.send(sent, target: sendTarget),
      },
    );
    failure == null
        ? drafts.onSent(chatId, text, target)
        : drafts.onFailed(chatId, target, failure);
    return failure == null;
  }

  Future<bool> react(String messageId, String symbol) =>
      _change((t) => t.react(messageId, symbol));

  Future<bool> takeBackReaction(String messageId, String symbol) =>
      _change((t) => t.takeBackReaction(messageId, symbol));

  Future<bool> pin(String messageId) => _change((t) => t.pin(messageId));
  Future<bool> unpin(String messageId) => _change((t) => t.unpin(messageId));

  /// The failure is for the dialog that asks.
  Future<AccountFailure?> loadPins() => _ask((t) => t.loadPins());
  Future<AccountFailure?> report(String messageId, {String? reason}) =>
      _ask((t) => t.report(messageId, reason: reason));

  /// Only a courtesy: nobody has to know if it fails.
  void setTyping({required bool isTyping}) =>
      unawaited(_ask((t) => t.setTyping(isTyping)));

  /// Oldest first.
  List<MessageVersion> versionsOf(String messageId) =>
      _timeline?.versionsOf(messageId) ?? const [];

  /// Deletes a message at once for the eye, and for everybody when it can no
  /// longer be undone. One that nobody has got is simply taken back.
  Future<void> delete(Message message) async {
    if (message.isMine && message.delivery != Delivery.sent) {
      await _change((t) => t.delete(message.id));
      return;
    }
    _deletions.add(chatId, message.id);
    state = state.copyWith(gone: {...state.gone, message.id});
    _undoable.add(message.id);
    _undoing?.cancel();
    _undoing = Timer(AppDurations.undo, () {
      final ids = {..._undoable};
      _undoable.clear();
      unawaited(_delete(ids));
    });
  }

  /// With a reason. This was asked before, so there is no undo.
  Future<AccountFailure?> deleteNow(String messageId, {String? reason}) =>
      _ask((t) => t.delete(messageId, reason: reason));

  /// How many messages can be brought back now.
  int get undoable => _undoable.length;

  void undoDeletion() {
    _undoing?.cancel();
    final ids = {..._undoable};
    _undoable.clear();
    _deletions.remove(chatId, ids);
    state = state.copyWith(gone: state.gone.difference(ids));
  }

  Future<void> _delete(Set<String> ids) async {
    final timeline = _timeline;
    if (timeline == null) return;
    // Ends the time to undo it.
    state = state.copyWith(failure: () => null);
    final failure = await _deletions.finish(chatId, timeline, ids);
    if (!ref.mounted) return;
    // The new state is on its way.
    await Future<void>.delayed(Duration.zero);
    if (!ref.mounted) return;
    state = state.copyWith(
      gone: state.gone.difference(ids),
      failure: () => failure,
    );
  }

  /// For a message or one of its changes, see [Message.pending].
  Future<void> retry(String id) => _change((t) => t.retry(id));

  Future<void> cancel(String id) => _change((t) => t.cancel(id));

  /// Oldest first, so that they arrive in the order they were written.
  Future<void> retryFailed() async {
    for (final id in state.failed) {
      await retry(id);
    }
  }

  /// The message if nobody has got it, or what was refused about it.
  Future<void> cancelFailed(Message message) async {
    for (final id in TimelineView.failedOf(message)) {
      await cancel(id);
    }
  }

  /// Accepts exactly the identity that was shown.
  Future<AccountFailure?> confirm(RecipientIssue issue) => failureIn(
    () => ref
        .read(accountProvider)
        .confirmIdentity(issue.userId, issue.identity!),
  );

  Future<AccountFailure?> _ask(Future<void> Function(ChatTimeline) action) {
    final timeline = _timeline;
    return timeline == null
        ? Future.value(AccountFailure.wrongState)
        : failureIn(() => action(timeline));
  }

  Future<bool> _change(Future<void> Function(ChatTimeline) action) async {
    if (_timeline == null) return false;
    if (state.failure != null) state = state.copyWith(failure: () => null);
    final failure = await _ask(action);
    if (ref.mounted) state = state.copyWith(failure: () => failure);
    return failure == null;
  }
}
