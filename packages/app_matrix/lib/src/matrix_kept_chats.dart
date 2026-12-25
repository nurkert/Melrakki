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

  /// Chats that are being left or taken out from here.
  final _leaving = <String>{};
  Future<void> _turn = Future.value();
  var _isFetching = false;
  var _hasNewAnswer = false;

  /// Whether something of a chat that was taken out can still be stored.
  var _isUntidy = false;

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
    // After what was asked for before, which can be its removal.
    final arrival = await _inTurn(() async {
      if (_trust.isFetched(chatId)) return null;
      await _enter(client, chatId);
      return _adding[chatId] ??= Completer()..future.ignore();
    });
    if (arrival == null) return;
    try {
      await arrival.future.timeout(_patience);
    } catch (_) {
      await _inTurn(() async {
        // What only came late is kept, and what is asked for again as well.
        final isLast = (_adding[chatId] ?? arrival) == arrival;
        if (isLast && !_trust.isFetched(chatId)) await _drop(chatId);
      });
      rethrow;
    } finally {
      if (_adding[chatId] == arrival) _adding.remove(chatId);
    }
  });

  /// Chooses a chat, to be fetched once the server answers for it.
  Future<void> _enter(MatrixClient client, String chatId) async {
    if (_limits.allows(chatId)) return;
    await _trust.keepChat(chatId, isFetched: false);
    _choose(client, {..._limits.chosen, chatId});
  }

  /// A chat that was created or joined from here is chosen by that.
  Future<void> onEntered(RoomId id) => _inTurn(() => _enter(_signedIn(), id));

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
  void onUnreachable() => _endAll(AccountFailure.unreachable);

  /// Before the session ends here, which takes the choice out of the memory:
  /// what is deleted until then goes by it.
  Future<void> finish() async {
    _endAll(AccountFailure.cancelled);
    await _turn;
  }

  void _endAll(AccountFailure failure) {
    for (final id in [..._adding.keys]) {
      _end(id, AccountException(failure));
    }
  }

  Future<void> _fetchAdded() async {
    final client = _signedIn();
    if (_isUntidy) await _inTurn(_tidy);
    for (final id in [..._limits.chosen]) {
      if (_trust.isFetched(id) || !client.askedFor.contains(id)) continue;
      try {
        final isStored = await client.fetchChosen(id);
        if (isStored == null) {
          _end(id, const AccountException.refused(RefusalReason.notFound));
          await _inTurn(() => _drop(id));
          continue;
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
    final waiting = _adding.remove(chatId);
    if (waiting == null) return;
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
      if (!_limits.allows(chatId)) return _tidy();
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
    // From here on it is decided. Whatever fails now, the chat may not be
    // fetched again with the next answer.
    _isUntidy = true;
    _end(chatId, const AccountException(AccountFailure.cancelled));
    // The SDK tells of it as if the user had left, see [onLeft].
    _leaving.add(chatId);
    try {
      await _close(chatId);
      await client.forgetChosen(chatId);
    } finally {
      _leaving.remove(chatId);
      _choose(client, {..._limits.chosen}..remove(chatId));
      client.dropOthers();
      _publish();
    }
    await _tidy();
  }

  /// Deletes what is left of chats that are not chosen any more. If it fails,
  /// it is tried again: with the next answer of the server, when the user asks
  /// again, and at the next start.
  Future<void> _tidy() async {
    if (!_isUntidy) return;
    await _signedIn().cutLists();
    await _sweep.others();
    _isUntidy = false;
    _publish();
  }
}
