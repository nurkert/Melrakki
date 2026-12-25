// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show VoidCallback;

import 'package:app_core/app_core.dart' show AccountFailure;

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

  /// Why a text could not be sent, by its chat and the message it changes.
  /// Only as long as the app is unlocked: later nobody knows what they did.
  final _failures = <(String, String?), AccountFailure>{};

  static String? _edited(DraftTarget? target) =>
      target?.use == DraftUse.edit ? target!.messageId : null;

  /// Why the text in the field could not be sent the last time. It belongs to
  /// that text: another one that takes its place for a while has none.
  AccountFailure? failureOf(String chatId) =>
      _failures[(chatId, _edited(targetOf(chatId)))];

  void onFailed(String chatId, DraftTarget? target, AccountFailure failure) {
    _failures[(chatId, _edited(target))] = failure;
    // Somebody may have deleted it while it was being stored.
    if (of(chatId).trim().isEmpty) forgetFailure(chatId);
    _tell(chatId);
  }

  /// There is nothing left that could be sent again.
  void forgetFailure(String chatId) {
    final key = (chatId, _edited(targetOf(chatId)));
    if (_failures.remove(key) != null) _tell(chatId);
  }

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
    // Begun anew, whatever came of it before.
    _failures.remove((chatId, messageId));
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
      if (_failures.remove((chatId, target.messageId)) case final failure?) {
        _failures[(chatId, null)] = failure;
      }
      final text = of(chatId);
      _stopEditing(chatId);
      keep(chatId, [of(chatId), text].where((t) => t.isNotEmpty).join('\n'));
    } else {
      _setTarget(chatId, null);
    }
    _tell(chatId);
  }

  /// The message got its final ID.
  void moveTarget(String chatId, String messageId) {
    final before = targetOf(chatId)!;
    _setTarget(chatId, (use: before.use, messageId: messageId));
    if (before.use != DraftUse.edit) return;
    if (_failures.remove((chatId, before.messageId)) case final failure?) {
      _failures[(chatId, messageId)] = failure;
    }
  }

  /// [text] is a message now, so it is no draft any more. This is said where
  /// the message is stored, because the field may be gone by then: the chat was
  /// closed, or the app is locking.
  void onSent(String chatId, String text, DraftTarget? target) {
    _failures.remove((chatId, _edited(target)));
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
