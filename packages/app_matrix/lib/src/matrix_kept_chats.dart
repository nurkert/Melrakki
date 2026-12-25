// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'kept_days.dart';
import 'links.dart';
import 'matrix_client.dart';
import 'quiet.dart';
import 'trust_store.dart';
import 'work_store.dart' show ActionKind, StoredAction;
import 'workplace.dart';

/// The choice of chats on a workplace device.
///
/// What is chosen is written down first, and everything else follows from that.
/// If the program ends in between, a chat that was added is fetched after the
/// next start, and one that was taken out is deleted before it.
final class MatrixKeptChats implements KeptChats {
  MatrixKeptChats(
    this._limits,
    this._trust,
    this._sweep, {
    required this._signedIn,
    required this._queue,
    required this._close,
    required this._draftOf,
    required this._publish,
  });

  /// A server may take its time for the first answer about a large chat.
  static const _patience = Duration(minutes: 3);

  final WorkplaceLimits _limits;
  final TrustStore _trust;
  final KeptSweep _sweep;

  /// Fails while nobody is signed in.
  final MatrixClient Function() _signedIn;
  final ActionQueue? Function() _queue;

  /// Closes everything that shows a chat.
  final Future<void> Function(String chatId) _close;
  final Draft? Function(String chatId) _draftOf;

  /// Shows the chats as they are now.
  final void Function() _publish;
  final _changes = StreamController<Set<String>>.broadcast();

  /// Those who wait until a chat is there.
  final _adding = <String, Completer<void>>{};

  /// Chats that are being left from here, which ends with their removal.
  final _leaving = <String>{};
  Future<void> _turn = Future.value();
  var _isFetching = false;
  var _hasNewAnswer = false;

  void close() => unawaited(_changes.close());

  @override
  KeptDays get days => _limits.days;

  @override
  DateTime get oldest => _limits.oldest;

  @override
  Set<String> get chosen => _limits.chosen;

  @override
  Stream<Set<String>> get changes => _changes.stream;

  Future<T> _inTurn<T>(Future<T> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  void _choose(MatrixClient client, Set<String> chats) {
    _limits.choose(chats);
    client.onChoice();
    if (!_changes.isClosed) _changes.add(_limits.chosen);
  }

  @override
  Future<List<ChatName>> available() => quietly(() => _signedIn().chatNames());

  @override
  Future<void> add(String chatId) => quietly(() async {
    final client = _signedIn();
    // The SDK divides the names of its rows with this sign.
    if (!isChatId(chatId) || chatId.contains('|')) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    if (_trust.isFetched(chatId)) return;
    final arrival = _adding[chatId] ??= Completer()..future.ignore();
    try {
      await _enter(client, chatId);
      await arrival.future.timeout(_patience);
    } catch (_) {
      // What only came late is kept.
      if (!_trust.isFetched(chatId)) await _inTurn(() => _drop(chatId));
      rethrow;
    } finally {
      _adding.remove(chatId);
    }
  });

  /// Chooses a chat and has it fetched once the server answers for it.
  Future<void> _enter(MatrixClient client, String chatId) => _inTurn(() async {
    if (_limits.allows(chatId)) return;
    await _trust.keepChat(chatId, isFetched: false);
    _choose(client, {..._limits.chosen, chatId});
  });

  /// A chat that was created or joined from here is chosen by that.
  Future<void> onEntered(RoomId id) => _enter(_signedIn(), id);

  /// After each answer of the server. An answer that was asked for before a
  /// chat was chosen says nothing about it, and what was written meanwhile
  /// would be missed.
  void onAnswer() {
    if (_isFetching) {
      _hasNewAnswer = true;
      return;
    }
    _isFetching = true;
    unawaited(
      quietly(_fetchAdded).onError((_, _) {}).whenComplete(() {
        _isFetching = false;
        if (!_hasNewAnswer) return;
        _hasNewAnswer = false;
        onAnswer();
      }),
    );
  }

  /// Nobody waits for a server that does not answer.
  void onUnreachable() {
    for (final id in [..._adding.keys]) {
      _end(id, const AccountException(AccountFailure.unreachable));
    }
  }

  Future<void> _fetchAdded() async {
    final client = _signedIn();
    for (final id in [..._limits.chosen]) {
      if (_trust.isFetched(id) || !client.askedFor.contains(id)) continue;
      try {
        final isStored = await client.fetchChosen(id);
        if (isStored == null) {
          await _inTurn(() => _drop(id));
          throw const AccountException.refused(RefusalReason.notFound);
        }
        // The next answer tries again.
        if (!isStored) continue;
        await client.readLists();
        await _inTurn(() async {
          if (_limits.allows(id)) await _trust.keepChat(id, isFetched: true);
        });
        _publish();
        _end(id);
      } on Exception catch (e) {
        _end(id, e);
      }
    }
  }

  void _end(String chatId, [Exception? failure]) {
    final waiting = _adding[chatId];
    if (waiting == null || waiting.isCompleted) return;
    failure == null
        ? waiting.complete()
        : waiting.completeError(
            AccountException(failureOf(failure), reasonOf(failure)),
          );
  }

  @override
  Future<UnsentWork> unsentIn(String chatId) => quietly(() async {
    final messages = await _signedIn().store.unsentIds();
    return UnsentWork(
      messages: messages[RoomId(chatId)]?.length ?? 0,
      changes: [
        for (final action in _queue()?.of(chatId) ?? const <StoredAction>[])
          if (action.kind != ActionKind.read &&
              action.kind != ActionKind.markUnread)
            action,
      ].length,
      hasDraft: !(_draftOf(chatId)?.isEmpty ?? true),
    );
  });

  @override
  Future<void> remove(String chatId, {bool loseUnsent = false}) => quietly(
    () => _inTurn(() async {
      if (!_limits.allows(chatId)) return;
      if (!loseUnsent && !(await unsentIn(chatId)).isEmpty) {
        throw const AccountException(AccountFailure.unsentMessages);
      }
      await _drop(chatId);
    }),
  );

  /// Runs [leave], which needs the chat to be chosen until it is done.
  Future<void> leaving(String chatId, Future<void> Function() leave) async {
    _leaving.add(chatId);
    try {
      await leave();
    } finally {
      _leaving.remove(chatId);
    }
    await _inTurn(() => _drop(chatId));
  }

  /// Others have ended a chat, or the user has on another device.
  void onLeft(Iterable<String> chats) {
    for (final id in chats) {
      if (!_leaving.contains(id) && _limits.allows(id)) {
        unawaited(quietly(() => _inTurn(() => _drop(id))).onError((_, _) {}));
      }
    }
  }

  Future<void> _drop(String chatId) async {
    if (!_limits.allows(chatId)) return;
    final client = _signedIn();
    await _trust.dropChat(chatId);
    await _close(chatId);
    await client.forgetChosen(chatId);
    _choose(client, {..._limits.chosen}..remove(chatId));
    await client.cutLists();
    await _sweep.others();
    _publish();
  }
}
