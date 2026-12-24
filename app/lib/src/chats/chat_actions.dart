// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_providers.dart';

/// What has just been done from the list.
enum ChatNote {
  read,
  unread,
  muted,
  unmuted,

  /// Not muted any more, but only for mentions, as before.
  onlyMentions,
  declined,
  ignored,
  notDeleted,

  /// A command that was chosen cannot run any more.
  notPossible,
  failed,
}

@immutable
final class ChatToast {
  const ChatToast(this.note, {this.person, this.problem, this.onAction});

  final ChatNote note;

  /// Whom it is about, with [ChatNote.declined] and [ChatNote.ignored].
  final Person? person;

  /// With [ChatNote.failed].
  final AccountException? problem;

  /// Takes it back. After [ChatNote.declined] it ignores the person instead.
  /// Null only closes the toast.
  final Future<void> Function()? onAction;
}

/// Quick actions for a chat, and what is said about them for a moment.
final chatToastProvider = NotifierProvider<ChatActions, ChatToast?>(
  ChatActions.new,
);

final class ChatActions extends Notifier<ChatToast?> {
  Timer? _timer;

  @override
  ChatToast? build() {
    ref
      ..watch(userIdProvider)
      ..onDispose(() => _timer?.cancel());
    return null;
  }

  ChatAccount get _account => ref.read(accountProvider);

  void show(ChatToast? toast) {
    if (!ref.mounted) return;
    _timer?.cancel();
    state = toast;
    if (toast != null) _timer = Timer(AppDurations.undo, () => show(null));
  }

  /// Runs what the toast offers, and closes it.
  Future<void> act() async {
    final action = state?.onAction;
    show(null);
    if (action != null) await _try(action, null);
  }

  Future<void> _try(Future<void> Function() action, ChatToast? done) async {
    final problem = await problemIn(action);
    if (problem != null) {
      show(ChatToast(ChatNote.failed, problem: problem));
    } else if (done != null) {
      show(done);
    }
  }

  /// Whether the list shows [chat] as unread now.
  bool isUnread(Chat chat) =>
      chat.id != ref.read(watchedChatProvider) &&
      (chat.unread > 0 || chat.mentions > 0 || chat.isMarkedUnread);

  // Nobody is told before there is a setting for it.
  Future<void> _read(Chat chat) {
    ref.read(heldUnreadProvider.notifier).release(chat.id);
    return _account.markRead(chat.id, tellOthers: false);
  }

  Future<void> _unread(Chat chat) async {
    final held = ref.read(heldUnreadProvider.notifier);
    // Whoever still looks at it would read it again at once.
    if (ref.read(openChatProvider) == chat.id) held.hold(chat.id);
    try {
      await _account.markUnread(chat.id);
    } on AccountException {
      held.release(chat.id);
      rethrow;
    }
  }

  Future<void> toggleRead(Chat chat) => isUnread(chat)
      ? _try(
          () => _read(chat),
          ChatToast(ChatNote.read, onAction: () => _unread(chat)),
        )
      : markUnread(chat);

  Future<void> markUnread(Chat chat) => _try(
    () => _unread(chat),
    ChatToast(ChatNote.unread, onAction: () => _read(chat)),
  );

  /// What a muted chat goes back to is remembered here, because the server
  /// knows only what holds now.
  Future<void> setNotices(
    String chatId,
    ChatNotices now,
    ChatNotices next,
  ) async {
    final store = ref.read(localStoreProvider);
    await _account.setNotices(chatId, next);
    if (next != ChatNotices.none) {
      store['$_before$chatId'] = null;
    } else if (now != ChatNotices.none) {
      store['$_before$chatId'] = now.name;
    }
  }

  static const _before = 'notices_before:';

  Future<void> toggleMute(Chat chat) {
    final store = ref.read(localStoreProvider);
    final before = store['$_before${chat.id}'];
    final isMuted = chat.notices == ChatNotices.none;
    final next = !isMuted
        ? ChatNotices.none
        : before == ChatNotices.mentions.name
        ? ChatNotices.mentions
        : ChatNotices.all;
    return _try(
      () => setNotices(chat.id, chat.notices, next),
      ChatToast(
        switch (next) {
          ChatNotices.none => ChatNote.muted,
          ChatNotices.mentions => ChatNote.onlyMentions,
          ChatNotices.all => ChatNote.unmuted,
        },
        onAction: () async {
          await setNotices(chat.id, next, chat.notices);
          if (isMuted) store['$_before${chat.id}'] = before;
        },
      ),
    );
  }

  /// A message that was deleted is there again, and nobody is looking at it.
  void sayNotDeleted(AccountFailure? failure) {
    if (failure != null && failure != AccountFailure.wrongState) {
      show(const ChatToast(ChatNote.notDeleted));
    }
  }

  Future<void> ignore(Person person) => _try(
    () => _account.ignore(person.id),
    ChatToast(
      ChatNote.ignored,
      person: person,
      onAction: () => _account.stopIgnoring(person.id),
    ),
  );

  void declined(Person person) => show(
    ChatToast(
      ChatNote.declined,
      person: person,
      onAction: () => ignore(person),
    ),
  );
}

/// How the answer to an invitation or a request is going.
typedef Answer = ({bool isBusy, AccountException? problem});

const _open = (isBusy: false, problem: null);

/// By the ID of the chat.
final answersProvider = NotifierProvider<Answers, Map<String, Answer>>(
  Answers.new,
);

final class Answers extends Notifier<Map<String, Answer>> {
  @override
  Map<String, Answer> build() {
    ref.watch(userIdProvider);
    return const {};
  }

  ChatDirectory get _directory => ref.read(accountProvider).directory;

  Answer of(String chatId) => state[chatId] ?? _open;

  /// True if it worked.
  Future<bool> _run(String chatId, Future<void> Function() action) async {
    if (of(chatId).isBusy) return false;
    state = {...state, chatId: (isBusy: true, problem: null)};
    final problem = await problemIn(action);
    if (!ref.mounted) return false;
    state = {...state}..remove(chatId);
    if (problem != null) {
      state = {...state, chatId: (isBusy: false, problem: problem)};
    }
    return problem == null;
  }

  Future<bool> accept(Invitation invitation) =>
      _run(invitation.chatId, () async {
        final id = await _directory.accept(invitation.chatId);
        if (ref.mounted) ref.read(openChatProvider.notifier).open(id);
      });

  Future<bool> decline(
    Invitation invitation, {
    bool ignoresInviter = false,
  }) async {
    final isDone = await _run(
      invitation.chatId,
      () =>
          _directory.decline(invitation.chatId, ignoreInviter: ignoresInviter),
    );
    if (isDone && ref.mounted) {
      final toasts = ref.read(chatToastProvider.notifier);
      final account = ref.read(accountProvider);
      final inviter = invitation.inviter;
      ignoresInviter
          ? toasts.show(
              ChatToast(
                ChatNote.ignored,
                person: inviter,
                onAction: () => account.stopIgnoring(inviter.id),
              ),
            )
          : toasts.declined(inviter);
    }
    return isDone;
  }

  /// One after the other. Ends if the server does not answer; what is left
  /// stays as it is.
  Future<void> declineAll(List<Invitation> invitations) async {
    for (final invitation in invitations) {
      final id = invitation.chatId;
      if (!ref.mounted) return;
      final isDone = await _run(id, () => _directory.decline(id));
      if (!ref.mounted) return;
      if (!isDone && of(id).problem?.failure == AccountFailure.unreachable) {
        return;
      }
    }
  }

  Future<bool> withdraw(String chatId) =>
      _run(chatId, () => _directory.withdraw(chatId));

  Future<bool> dismiss(String chatId) =>
      _run(chatId, () => _directory.dismissEnding(chatId));
}
