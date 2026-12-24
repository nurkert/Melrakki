// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_providers.dart';

@immutable
final class ChatSettingsView {
  const ChatSettingsView({
    this.state,
    this.picture,
    this.problem,
    this.isLoadingMembers = false,
    this.membersProblem,
  });

  /// Null until it is open.
  final ChatSettingsState? state;

  /// Drawn again here, so nothing of the original file is decoded elsewhere.
  final Uint8List? picture;

  /// Why it could not be opened.
  final AccountException? problem;
  final bool isLoadingMembers;
  final AccountException? membersProblem;

  /// IDs of the members whose name another one has too.
  Set<String> get namesakes => namesakesAmong([
    for (final member in state?.members ?? const <ChatMember>[]) member.person,
  ]);
}

/// The IDs of those among [people] whose name does not say who they are,
/// because somebody else has it too.
Set<String> namesakesAmong(Iterable<Person> people) {
  final byName = <String, Set<String>>{};
  for (final person in {...people}) {
    (byName[comparableName(person.shownName)] ??= {}).add(person.id);
  }
  return {
    for (final ids in byName.values)
      if (ids.length > 1) ...ids,
  };
}

/// What a chat is and who is in it, as long as somebody looks at it.
final chatSettingsProvider = NotifierProvider.autoDispose
    .family<ChatSettingsController, ChatSettingsView, String>(
      ChatSettingsController.new,
    );

final class ChatSettingsController extends Notifier<ChatSettingsView> {
  ChatSettingsController(this.chatId);

  final String chatId;
  ChatSettings? _settings;
  StreamSubscription<void>? _updates;
  bool _isOpening = false;
  String? _pictureId;

  @override
  ChatSettingsView build() {
    ref.onDispose(() {
      unawaited(_updates?.cancel());
      unawaited(_settings?.close());
    });
    // Not before the first state is there.
    unawaited(Future(open));
    return const ChatSettingsView();
  }

  /// Also tries again after a failure.
  Future<void> open() async {
    if (!ref.mounted || _settings != null || _isOpening) return;
    _isOpening = true;
    final ChatSettings settings;
    try {
      settings = await ref.read(accountProvider).openSettings(chatId);
    } on AccountException catch (e) {
      if (ref.mounted) state = ChatSettingsView(problem: e);
      return;
    } finally {
      _isOpening = false;
    }
    if (!ref.mounted) return unawaited(settings.close());
    _settings = settings;
    _updates = settings.states.listen(_show);
    _show(settings.state);
  }

  void _show(ChatSettingsState next) {
    state = ChatSettingsView(
      state: next,
      picture: next.pictureId == _pictureId ? state.picture : null,
      isLoadingMembers: state.isLoadingMembers,
      membersProblem: state.membersProblem,
    );
    if (next.pictureId != _pictureId) {
      _pictureId = next.pictureId;
      if (next.pictureId != null) unawaited(_loadPicture(next.pictureId!));
    }
  }

  /// Without a word if it fails: the initials stay.
  Future<void> _loadPicture(String id) async {
    try {
      final file = await _settings!.loadPicture();
      if (file == null) return;
      final picture = await redrawnPicture(file, longest: 256);
      if (!ref.mounted || _pictureId != id) return;
      state = ChatSettingsView(
        state: state.state,
        picture: picture,
        isLoadingMembers: state.isLoadingMembers,
        membersProblem: state.membersProblem,
      );
    } on AccountException {
      return;
    }
  }

  Future<void> loadMembers() async {
    final settings = _settings;
    if (settings == null || state.isLoadingMembers) return;
    if (settings.state.hasAllMembers) return;
    void show({required bool isLoading, AccountException? problem}) =>
        state = ChatSettingsView(
          state: settings.state,
          picture: state.picture,
          isLoadingMembers: isLoading,
          membersProblem: problem,
        );
    show(isLoading: true);
    final problem = await problemIn(settings.loadMembers);
    if (ref.mounted) show(isLoading: false, problem: problem);
  }

  /// Returns why it failed, or null.
  Future<AccountException?> change(
    Future<void> Function(ChatSettings settings) action,
  ) async {
    final settings = _settings;
    if (settings == null) {
      return const AccountException(AccountFailure.wrongState);
    }
    return problemIn(() => action(settings));
  }
}
