// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'local_store.dart';

const _text = 'draft:';
const _use = 'draftFor:';
const _behind = 'draftBehind:';
const _behindUse = 'draftBehindFor:';

/// Gives the drafts that earlier versions kept in [store] to [move], which is
/// [ChatAccount.moveDrafts], and deletes them here once they are stored there.
///
/// The two lie in different files. Whenever this is stopped, the drafts are in
/// at least one of them, and the next start goes on. If [move] fails, they stay
/// here. Kept recordings are no text and stay in [store].
Future<void> moveFormerDrafts(
  LocalStore store,
  Future<void> Function(Map<String, Draft> drafts) move,
) async {
  final names = [
    for (final prefix in const [_text, _use, _behind, _behindUse])
      ...store.namesWith(prefix),
  ];
  if (names.isEmpty) return;
  // No name holds a colon before the ID of its chat.
  final chatIds = {
    for (final name in names) name.substring(name.indexOf(':') + 1),
  };
  await move({
    for (final chatId in chatIds) chatId: _read((n) => store['$n$chatId']),
  });
  for (final name in names) {
    store[name] = null;
  }
  // If this fails, the next start deletes them: they are not moved again.
  await store.flush();
}

Draft _read(String? Function(String name) valueOf) {
  final text = valueOf(_text) ?? '';
  final behind = Draft(
    valueOf(_behind) ?? '',
    replyTo: _idIn(valueOf(_behindUse), 'reply'),
  );
  final editOf = _idIn(valueOf(_use), 'edit');
  if (editOf != null) {
    return Draft(text, editOf: editOf, behind: behind.isEmpty ? null : behind);
  }
  return Draft(
    // Nothing should wait here without an edit. If it does, it is not lost.
    [behind.text, text].where((t) => t.isNotEmpty).join('\n'),
    replyTo: _idIn(valueOf(_use), 'reply') ?? behind.replyTo,
  );
}

/// The ID in a value such as "reply $id".
String? _idIn(String? value, String use) => switch (value?.split(' ')) {
  [final name, final id] when name == use && id.isNotEmpty => id,
  _ => null,
};
