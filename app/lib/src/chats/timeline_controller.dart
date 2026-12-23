// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'drafts.dart';
import 'session_providers.dart';

@immutable
final class TimelineView {
  const TimelineView({
    this.messages = const [],
    this.issues = const [],
    this.hasOlder = false,
    this.isOpen = false,
    this.isLoadingOlder = false,
    this.loadFailure,
    this.sendFailure,
  });

  /// Newest first.
  final List<Message> messages;
  final List<RecipientIssue> issues;
  final bool hasOlder;

  /// False until the messages of this device are read.
  final bool isOpen;
  final bool isLoadingOlder;

  /// Why the messages, or older ones, could not be loaded.
  final AccountFailure? loadFailure;

  /// Why the last text was not accepted. It is back in the field.
  final AccountFailure? sendFailure;

  /// People whose identity has changed. Nothing is sent until it is confirmed.
  Iterable<RecipientIssue> get changedIdentities =>
      issues.where((i) => i.problem == RecipientProblem.identityChanged);

  bool get canSend => isOpen && changedIdentities.isEmpty;

  Iterable<Message> get failed =>
      messages.where((m) => m.delivery == Delivery.failed);

  TimelineView copyWith({
    bool? isLoadingOlder,
    AccountFailure? Function()? loadFailure,
    AccountFailure? Function()? sendFailure,
  }) => TimelineView(
    messages: messages,
    issues: issues,
    hasOlder: hasOlder,
    isOpen: isOpen,
    isLoadingOlder: isLoadingOlder ?? this.isLoadingOlder,
    loadFailure: loadFailure == null ? this.loadFailure : loadFailure(),
    sendFailure: sendFailure == null ? this.sendFailure : sendFailure(),
  );
}

/// The messages of one chat, as long as somebody looks at it.
final timelineProvider = NotifierProvider.autoDispose
    .family<TimelineController, TimelineView, String>(TimelineController.new);

final class TimelineController extends Notifier<TimelineView> {
  TimelineController(this.chatId);

  final String chatId;
  ChatTimeline? _timeline;
  StreamSubscription<void>? _updates;

  @override
  TimelineView build() {
    ref.onDispose(() {
      unawaited(_updates?.cancel());
      unawaited(_timeline?.close());
      _timeline = null;
    });
    // Not before the first state is there.
    unawaited(Future(open));
    return const TimelineView();
  }

  /// Also tries again after a failure.
  Future<void> open() async {
    if (!ref.mounted || _timeline != null) return;
    final account = ref.read(accountProvider);
    final ChatTimeline timeline;
    try {
      timeline = await account.openTimeline(chatId);
    } on AccountException catch (e) {
      if (ref.mounted) state = TimelineView(loadFailure: e.failure);
      return;
    }
    if (!ref.mounted) return unawaited(timeline.close());
    _timeline = timeline;
    _updates = timeline.states.listen(_show);
    _show(timeline.state);
  }

  void _show(TimelineState next) => state = TimelineView(
    messages: next.messages,
    issues: next.issues,
    hasOlder: next.hasOlder,
    isOpen: true,
    isLoadingOlder: state.isLoadingOlder,
    loadFailure: state.loadFailure,
    sendFailure: state.sendFailure,
  );

  Future<void> loadOlder() async {
    final timeline = _timeline;
    if (timeline == null || state.isLoadingOlder || !state.hasOlder) return;
    state = state.copyWith(isLoadingOlder: true, loadFailure: () => null);
    final failure = await failureIn(timeline.loadOlder);
    if (!ref.mounted) return;
    state = state.copyWith(isLoadingOlder: false, loadFailure: () => failure);
  }

  /// Whether [text] is stored. Only then its draft goes, see [Drafts.onSent].
  Future<bool> send(String text) async {
    // This controller may be gone when the message is stored.
    final drafts = ref.read(draftsProvider);
    final isStored = await _change((t) => t.send(text.trim()));
    if (isStored) drafts.onSent(chatId, text);
    return isStored;
  }

  Future<void> retry(String messageId) => _change((t) => t.retry(messageId));

  Future<void> cancel(String messageId) => _change((t) => t.cancel(messageId));

  /// Oldest first, so that they arrive in the order they were written.
  Future<void> retryFailed() async {
    for (final message in state.failed.toList().reversed) {
      await retry(message.id);
    }
  }

  Future<void> cancelLastFailed() async {
    final last = state.failed.firstOrNull;
    if (last != null) await cancel(last.id);
  }

  /// Accepts exactly the identity that was shown.
  Future<AccountFailure?> confirm(RecipientIssue issue) => failureIn(
    () => ref
        .read(accountProvider)
        .confirmIdentity(issue.userId, issue.identity!),
  );

  Future<bool> _change(Future<void> Function(ChatTimeline) action) async {
    final timeline = _timeline;
    if (timeline == null) return false;
    final failure = await failureIn(() => action(timeline));
    if (ref.mounted) state = state.copyWith(sendFailure: () => failure);
    return failure == null;
  }
}
