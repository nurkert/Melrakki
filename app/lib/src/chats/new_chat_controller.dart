// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_providers.dart';

enum NewChatProblem { noPeople, invalidPerson, onlySelf, failed }

@immutable
final class NewChatState {
  const NewChatState({this.isBusy = false, this.problem, this.failure});

  final bool isBusy;
  final NewChatProblem? problem;

  /// With [NewChatProblem.failed].
  final AccountFailure? failure;
}

final newChatProvider =
    NotifierProvider.autoDispose<NewChatController, NewChatState>(
      NewChatController.new,
    );

final class NewChatController extends Notifier<NewChatState> {
  @override
  NewChatState build() => const NewChatState();

  /// Creates an encrypted chat and opens it. True if that worked.
  Future<bool> create(String people, {String name = ''}) async {
    if (state.isBusy) return false;
    final account = ref.read(accountProvider);
    final own = account.identity?.userId;
    if (own == null) return false;
    final ids = parsePeople(people, own);
    final problem = ids == null
        ? NewChatProblem.invalidPerson
        : ids.isEmpty
        ? NewChatProblem.noPeople
        : ids.contains(own)
        ? NewChatProblem.onlySelf
        : null;
    if (problem != null) {
      state = NewChatState(problem: problem);
      return false;
    }
    state = const NewChatState(isBusy: true);
    final link = ref.keepAlive();
    try {
      final title = name.trim();
      final id = await account.createChat([
        ...ids!,
      ], name: title.isEmpty ? null : title);
      if (!ref.mounted) return false;
      ref.read(openChatProvider.notifier).open(id);
      return true;
    } on AccountException catch (e) {
      if (ref.mounted) {
        state = NewChatState(
          problem: NewChatProblem.failed,
          failure: e.failure,
        );
      }
      return false;
    } finally {
      link.close();
    }
  }
}

final _userId = RegExp(r'^@[^\s:@]+:[^\s:@]+(:\d+)?$');

/// The Matrix IDs in [text], separated by spaces, commas or lines. A name
/// without a server is on the server of [own]. Null if one cannot be an ID.
Set<String>? parsePeople(String text, String own) {
  final server = own.substring(own.indexOf(':'));
  final ids = <String>{};
  for (final word in text.split(RegExp(r'[\s,;]+'))) {
    if (word.isEmpty) continue;
    var id = word.startsWith('@') ? word : '@$word';
    if (!id.contains(':')) id = '$id$server';
    if (!_userId.hasMatch(id)) return null;
    ids.add(id);
  }
  return ids;
}

/// What was typed for a new chat that nobody has created yet.
final newChatInputProvider = Provider((ref) {
  ref.watch(userIdProvider);
  return NewChatInput();
});

final class NewChatInput {
  String people = '';
  String name = '';
}
