// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show VoidCallback;

import '../start/local_store.dart';

/// What the text in the field is for, if it is not simply a new message.
typedef DraftTarget = ({DraftUse use, String messageId});

enum DraftUse { reply, edit }

/// The unsent text in the field of each chat, and what it answers or changes.
///
/// While a message is edited, the text that stood in the field before waits
/// behind it.
final class Drafts {
  Drafts(this._store);

  static const _text = 'draft:';
  static const _use = 'draftFor:';
  static const _behind = 'draftBehind:';
  static const _behindUse = 'draftBehindFor:';
  final LocalStore _store;
  final _changes = StreamController<String>.broadcast(sync: true);

  String of(String chatId) => _store['$_text$chatId'] ?? '';
  void keep(String chatId, String text) => _store['$_text$chatId'] = text;

  /// Every text that waits somewhere.
  List<String> get all => [..._store.all(_text), ..._store.all(_behind)];

  /// The chats whose draft was changed by something else than typing.
  Stream<String> get changes => _changes.stream;

  void _tell(String chatId) {
    if (!_changes.isClosed) _changes.add(chatId);
  }

  DraftTarget? targetOf(String chatId) {
    if (_store['$_use$chatId']?.split(' ') case [final use, final id]) {
      return (use: DraftUse.values.byName(use), messageId: id);
    }
    return null;
  }

  void _setTarget(String chatId, DraftTarget? target) =>
      _store['$_use$chatId'] = target == null
      ? null
      : '${target.use.name} ${target.messageId}';

  void reply(String chatId, String messageId) {
    if (targetOf(chatId)?.use == DraftUse.edit) _stopEditing(chatId);
    _setTarget(chatId, (use: DraftUse.reply, messageId: messageId));
    _tell(chatId);
  }

  /// Takes the text of a message into the field.
  void edit(String chatId, String messageId, String text) {
    if (targetOf(chatId)?.use != DraftUse.edit) {
      _store['$_behind$chatId'] = of(chatId);
      _store['$_behindUse$chatId'] = _store['$_use$chatId'];
    }
    _setTarget(chatId, (use: DraftUse.edit, messageId: messageId));
    keep(chatId, text);
    _tell(chatId);
  }

  void _stopEditing(String chatId) {
    keep(chatId, _store['$_behind$chatId'] ?? '');
    _store['$_use$chatId'] = _store['$_behindUse$chatId'];
    _store['$_behind$chatId'] = null;
    _store['$_behindUse$chatId'] = null;
  }

  /// Without an answer the text stays. After editing, the text from before
  /// comes back.
  void clearTarget(String chatId) {
    final target = targetOf(chatId);
    if (target == null) return;
    target.use == DraftUse.edit
        ? _stopEditing(chatId)
        : _setTarget(chatId, null);
    _tell(chatId);
  }

  /// Whether somebody has changed the text of the message that is edited.
  bool hasChange(String chatId, String? original) =>
      targetOf(chatId)?.use == DraftUse.edit && of(chatId) != original;

  /// Everything that is stored for a chat now, to come back to it.
  VoidCallback remember(String chatId) {
    final before = {
      for (final name in const [_text, _use, _behind, _behindUse])
        '$name$chatId': _store['$name$chatId'],
    };
    return () {
      before.forEach((name, value) => _store[name] = value);
      _tell(chatId);
    };
  }

  /// The message cannot be changed any more. What was written becomes a new
  /// one, after what waited behind it.
  void loseTarget(String chatId) {
    final target = targetOf(chatId);
    if (target == null) return;
    if (target.use == DraftUse.edit) {
      final text = of(chatId);
      _stopEditing(chatId);
      keep(chatId, [of(chatId), text].where((t) => t.isNotEmpty).join('\n'));
    } else {
      _setTarget(chatId, null);
    }
    _tell(chatId);
  }

  /// The message got its final ID.
  void moveTarget(String chatId, String messageId) =>
      _setTarget(chatId, (use: targetOf(chatId)!.use, messageId: messageId));

  /// [text] is a message now, so it is no draft any more. This is said where
  /// the message is stored, because the field may be gone by then: the chat was
  /// closed, or the app is locking.
  void onSent(String chatId, String text, DraftTarget? target) {
    if (target?.use == DraftUse.edit) {
      if (targetOf(chatId) == target) _stopEditing(chatId);
    } else {
      // Editing can have begun meanwhile.
      final isBehind = targetOf(chatId)?.use == DraftUse.edit;
      final textName = '${isBehind ? _behind : _text}$chatId';
      _store[textName] = withoutSent(_store[textName] ?? '', text);
      if (target != null) {
        final useName = '${isBehind ? _behindUse : _use}$chatId';
        if (_store[useName] == 'reply ${target.messageId}') {
          _store[useName] = null;
        }
      }
    }
    _tell(chatId);
  }

  Future<void> close() => _changes.close();
}

/// Somebody may have typed on while [sent] was being stored.
String withoutSent(String draft, String sent) =>
    draft.startsWith(sent) ? draft.substring(sent.length) : draft;
