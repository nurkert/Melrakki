// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_providers.dart';

@immutable
final class NewChatState {
  const NewChatState({
    this.isBusy = false,
    this.personId,
    this.problem,
    this.notInvited = const {},
  });

  final bool isBusy;

  /// With whom a chat is being started.
  final String? personId;
  final AccountException? problem;

  /// Who is missing in the group that was just created, and why.
  final Map<String, AccountException> notInvited;
}

final newChatProvider =
    NotifierProvider.autoDispose<NewChatController, NewChatState>(
      NewChatController.new,
    );

final class NewChatController extends Notifier<NewChatState> {
  @override
  NewChatState build() => const NewChatState();

  Future<T?> _run<T>(String? personId, Future<T> Function() action) async {
    if (state.isBusy) return null;
    state = NewChatState(isBusy: true, personId: personId);
    // The chat opens even if the dialog was closed meanwhile.
    final link = ref.keepAlive();
    try {
      final result = await action();
      if (!ref.mounted) return null;
      state = const NewChatState();
      return result;
    } on AccountException catch (e) {
      if (ref.mounted) state = NewChatState(problem: e);
      return null;
    } finally {
      link.close();
    }
  }

  /// Opens the chat with somebody: the one there is, or a new encrypted one.
  /// True if that worked.
  Future<bool> startChat(String userId) async {
    final directory = ref.read(accountProvider).directory;
    final id = await _run(userId, () => directory.startChat(userId));
    if (id == null) return false;
    ref.read(openChatProvider.notifier).open(id);
    return true;
  }

  /// Creates a group and opens it. True if that worked, also if somebody could
  /// not be invited, see [NewChatState.notInvited].
  Future<bool> createGroup(NewGroup group) async {
    final directory = ref.read(accountProvider).directory;
    final created = await _run(null, () => directory.createGroup(group));
    if (created == null) return false;
    ref.read(openChatProvider.notifier).open(created.chatId);
    state = NewChatState(notInvited: created.notInvited);
    return true;
  }

  void clearProblem() {
    if (state.problem != null) state = const NewChatState();
  }
}

/// What was typed for a new chat that nobody has created yet.
final newChatInputProvider = Provider((ref) {
  ref.watch(userIdProvider);
  return NewChatInput();
});

final class NewChatInput {
  String search = '';
  String link = '';
  String peopleSearch = '';

  /// Whom to invite, in the order they were chosen.
  final people = <String, Person>{};
  String name = '';
  String topic = '';
  String address = '';
  ChatAccess access = ChatAccess.invited;

  /// For a private group. Off only by a deliberate choice.
  bool isEncrypted = true;

  /// For a public one. Null until the user has answered.
  bool? isPublicEncrypted;

  bool get isPublic => access == ChatAccess.everybody;

  /// Null while something is missing.
  NewGroup? get group {
    final title = name.trim();
    if (title.isEmpty) return null;
    final about = topic.trim().isEmpty ? null : topic.trim();
    if (!isPublic) {
      return NewGroup(
        name: title,
        topic: about,
        people: [...people.keys],
        canAsk: access == ChatAccess.askOrInvited,
        isEncrypted: isEncrypted,
      );
    }
    if (isPublicEncrypted == null) return null;
    final local = address.trim();
    return NewGroup.public(
      name: title,
      topic: about,
      people: [...people.keys],
      isEncrypted: isPublicEncrypted!,
      address: local.isEmpty ? null : local,
    );
  }

  void clear() {
    search = link = peopleSearch = name = topic = address = '';
    people.clear();
    access = ChatAccess.invited;
    isEncrypted = true;
    isPublicEncrypted = null;
  }
}
