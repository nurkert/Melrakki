// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show VoidCallback;

import 'package:app_core/app_core.dart';

import '../start/local_store.dart';

/// What the text in the field is for, if it is not simply a new message.
typedef DraftTarget = ({DraftUse use, String messageId});

enum DraftUse { reply, edit }

/// The unsent text in the field of each chat, and what it answers or changes.
/// The account keeps it.
///
/// While a message is edited, the text that stood in the field before waits
/// behind it.
final class Drafts {
  /// [store] keeps the thread of a field without a text over a lock.
  Drafts(this._account, [this._store]) {
    _others = _account.draftChanges.listen(_tell);
    final chats = {for (final chat in _account.chats) chat.id};
    for (final name in _store?.namesWith(_thread) ?? const <String>[]) {
      final chatId = name.substring(_thread.length);
      final [threadId, ...] = _store![name]!.split(' ');
      chats.contains(chatId)
          ? _threads[chatId] = threadId
          : _store[name] = null;
    }
    _restored = {..._threads.keys};
  }

  static const _thread = 'thread:';

  final ChatAccount _account;
  final LocalStore? _store;
  late final StreamSubscription<String> _others;
  final _changes = StreamController<String>.broadcast(sync: true);

  /// The threads that the fields of the chats are for. A field without a text
  /// has no draft that could say it.
  final _threads = <String, String>{};

  /// The chats whose thread is still from before the app was locked.
  late final Set<String> _restored;

  void _keepThread(String chatId, String? threadId) {
    threadId == null ? _threads.remove(chatId) : _threads[chatId] = threadId;
    _store?['$_thread$chatId'] = threadId == null
        ? null
        : '$threadId ${DateTime.now().millisecondsSinceEpoch}';
  }

  /// For a workplace device: takes the threads out of [store] that were chosen
  /// before [oldest]. Their messages go as well.
  static void forgetBefore(LocalStore store, DateTime oldest) {
    for (final name in store.namesWith(_thread)) {
      final time = int.tryParse(store[name]!.split(' ').last) ?? 0;
      if (time < oldest.millisecondsSinceEpoch) store[name] = null;
    }
  }

  /// The user is not in the chat any more. Its draft is a matter of the account.
  void leaveChat(String chatId) => _keepThread(chatId, null);

  /// Whether the thread of the field was chosen before the app was locked. True
  /// only once.
  bool takeRestored(String chatId) => _restored.remove(chatId);

  Draft _of(String chatId) =>
      _account.draftOf(chatId) ?? Draft('', threadId: _threads[chatId]);

  /// The new message, whether it is in the field or waits behind an edit.
  Draft _newIn(String chatId) => switch (_of(chatId)) {
    Draft(editOf: null) && final draft => draft,
    Draft(:final behind) => behind ?? Draft('', threadId: _threads[chatId]),
  };

  void _save(String chatId, Draft draft, {bool isUrgent = false}) {
    if (draft.editOf == null) {
      _keepThread(chatId, draft.threadId);
    }
    // The text is still in memory if this fails, and the next change tries
    // again.
    _account.saveDraft(chatId, draft, isUrgent: isUrgent).ignore();
  }

  String of(String chatId) => _of(chatId).text;
  void keep(String chatId, String text) =>
      _save(chatId, _of(chatId).withText(text));

  /// Every text that waits somewhere.
  List<String> get all => [
    for (final draft in _account.drafts.values)
      for (final text in [draft.text, ?draft.behind?.text])
        if (text.isNotEmpty) text,
  ];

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

  DraftTarget? targetOf(String chatId) => switch (_of(chatId)) {
    Draft(:final editOf?) => (use: DraftUse.edit, messageId: editOf),
    Draft(:final replyTo?) => (use: DraftUse.reply, messageId: replyTo),
    _ => null,
  };

  /// The thread in which the next new message will stand. Null in the main
  /// lane.
  String? threadOf(String chatId) => _newIn(chatId).threadId;

  /// Whether something new was begun: a text, or the answer to a message.
  bool hasNew(String chatId) {
    final next = _newIn(chatId);
    return next.text.trim().isNotEmpty || next.replyTo != null;
  }

  /// Where something new goes now. While a message is edited, the answer that
  /// waits behind it is not meant.
  SendTarget sendTargetOf(String chatId) =>
      SendTarget(replyTo: _of(chatId).replyTo, threadId: threadOf(chatId));

  /// The text stays in the field and goes to another lane. What it answers may
  /// not stand there: then it does not [keepsAnswer].
  void setThread(String chatId, String? threadId, {bool keepsAnswer = true}) {
    final next = _newIn(chatId);
    _saveNew(
      chatId,
      Draft(
        next.text,
        replyTo: keepsAnswer ? next.replyTo : null,
        threadId: threadId,
      ),
    );
    _tell(chatId);
  }

  /// The first message of the thread got its final ID.
  void moveThread(String chatId, String threadId) {
    final next = _newIn(chatId);
    _saveNew(
      chatId,
      Draft(next.text, replyTo: next.replyTo, threadId: threadId),
    );
  }

  /// Leaves an edit in the field as it is.
  void _saveNew(String chatId, Draft next, {bool isUrgent = false}) {
    final now = _of(chatId);
    if (now.editOf == null) return _save(chatId, next, isUrgent: isUrgent);
    _keepThread(chatId, next.threadId);
    _save(
      chatId,
      Draft(
        now.text,
        editOf: now.editOf,
        behind: next == const Draft('') ? null : next,
      ),
      isUrgent: isUrgent,
    );
  }

  /// The answer goes to [threadId], where the message stands. Null is the main
  /// lane.
  void reply(String chatId, String messageId, {required String? threadId}) {
    _save(
      chatId,
      Draft(_newIn(chatId).text, replyTo: messageId, threadId: threadId),
    );
    _tell(chatId);
  }

  /// Takes the text of a message into the field.
  void edit(String chatId, String messageId, String text) {
    // Begun anew, whatever came of it before.
    _failures.remove((chatId, messageId));
    final next = _newIn(chatId);
    _save(
      chatId,
      Draft(
        text,
        editOf: messageId,
        behind: next == const Draft('') ? null : next,
      ),
    );
    _tell(chatId);
  }

  /// Without an answer the text stays. After editing, the text from before
  /// comes back.
  void clearTarget(String chatId) {
    final target = targetOf(chatId);
    if (target == null) return;
    final next = _newIn(chatId);
    _save(
      chatId,
      target.use == DraftUse.edit
          ? next
          : Draft(next.text, threadId: next.threadId),
    );
    _tell(chatId);
  }

  /// Whether somebody has changed the text of the message that is edited.
  bool hasChange(String chatId, String? original) =>
      targetOf(chatId)?.use == DraftUse.edit && of(chatId) != original;

  /// Everything that is stored for a chat now, to come back to it.
  VoidCallback remember(String chatId) {
    final before = _of(chatId);
    return () {
      _save(chatId, before);
      _tell(chatId);
    };
  }

  /// The message cannot be changed any more. What was written becomes a new
  /// one, after what waited behind it.
  void loseTarget(String chatId) {
    final target = targetOf(chatId);
    if (target == null) return;
    if (_failures.remove((chatId, _edited(target))) case final failure?) {
      _failures[(chatId, null)] = failure;
    }
    final next = _newIn(chatId);
    _save(
      chatId,
      target.use == DraftUse.edit
          ? next.withText(
              [next.text, of(chatId)].where((t) => t.isNotEmpty).join('\n'),
            )
          : Draft(next.text, threadId: next.threadId),
    );
    _tell(chatId);
  }

  /// The message got its final ID.
  void moveTarget(String chatId, String messageId) {
    final now = _of(chatId);
    final isEdit = now.editOf != null;
    final edited = isEdit ? messageId : null;
    if (_failures.remove((chatId, now.editOf)) case final failure?) {
      _failures[(chatId, edited)] = failure;
    }
    _save(
      chatId,
      Draft(
        now.text,
        replyTo: isEdit ? null : messageId,
        editOf: edited,
        threadId: now.threadId,
        behind: now.behind,
      ),
    );
  }

  /// [text] is a message now, so it is no draft any more. This is said where
  /// the message is stored, because the field may be gone by then: the chat was
  /// closed, or the app is locking. It is stored without a pause: if the app is
  /// killed now, the text must not wait in the field to be sent again.
  void onSent(String chatId, String text, DraftTarget? target) {
    _failures.remove((chatId, _edited(target)));
    final next = _newIn(chatId);
    if (target?.use == DraftUse.edit) {
      if (targetOf(chatId) == target) _save(chatId, next, isUrgent: true);
    } else {
      // Editing can have begun meanwhile.
      _saveNew(
        chatId,
        Draft(
          withoutSent(next.text, text),
          replyTo: next.replyTo == target?.messageId ? null : next.replyTo,
          threadId: next.threadId,
        ),
        isUrgent: true,
      );
    }
    _tell(chatId);
  }

  Future<void> close() async {
    await _others.cancel();
    await _changes.close();
  }
}

/// Somebody may have typed on while [sent] was being stored.
String withoutSent(String draft, String sent) =>
    draft.startsWith(sent) ? draft.substring(sent.length) : draft;
