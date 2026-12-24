// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../database/encrypted_database.dart';
import '../keys/device_key_holder.dart';
import '../keys/key_slots.dart';
import '../keys/new_recovery_key.dart';
import '../keys/slot.dart';
import '../lock/auto_lock.dart';
import '../search/encrypted_search_index.dart';

/// The open vault. Owns the vault key and every open database, so that
/// [lock] can take both away.
final class VaultSession implements LockTarget {
  VaultSession({
    required this.directory,
    required this._key,
    required this._slots,
    required this._deviceKeys,
    required this._cost,
  });

  static const mainDatabase = 'app.db';

  /// How long unfinished work and each later step may delay the lock.
  static const patience = Duration(seconds: 2);

  final Directory directory;
  final SecureKey _key;
  final KeySlots _slots;
  final DeviceKeyHolder? _deviceKeys;
  final PassphraseCost _cost;

  final _databases = <String, Future<Database>>{};
  final _unfinishedWork = <Future<void> Function()>[];
  final _afterLock = <Future<void> Function()>[];
  final _keyUses = <Future<void>>{};
  Future<void> _filesClosed = Future.value();
  final _released = Completer<void>();
  Future<void>? _closing;
  Future<void>? _locking;

  bool get isLocked => _locking != null;

  /// Completes after [lock], once every database is really closed and every
  /// copy of the key is destroyed. That is normally before the callbacks of
  /// [addAfterLock]. But SQLite cannot be stopped inside a statement, so one
  /// that runs longer than [patience] keeps its file and key until it ends.
  Future<void> get released => _released.future;

  /// Whether databases can be used: neither locked nor suspended.
  bool get isOpen => !isLocked && _closing == null;

  /// Called before the databases close, on lock and on suspension, for example
  /// to send what waits in the outbox. They use databases they already hold;
  /// [openDatabase] refuses by then. All of them together have [patience].
  /// Failures are ignored: what is not finished stays in the database.
  void addUnfinishedWork(Future<void> Function() finish) =>
      _unfinishedWork.add(finish);

  /// Called when the vault is locked, for example to clear caches or restart
  /// the process. Also limited to [patience]. See [released] for what a long
  /// statement can still hold then.
  void addAfterLock(Future<void> Function() clear) => _afterLock.add(clear);

  /// Opens a database file of this vault, or returns the open one. After
  /// [suspend] and [resume] it must be fetched again.
  Future<Database> openDatabase(String name) async {
    _requireOpen();
    return await (_databases[name] ??= _open(name));
  }

  Future<Database> _open(String name) async {
    try {
      final path = p.join(directory.path, name);
      return await _withKey((key) => EncryptedDatabase.open(path, key));
    } catch (_) {
      unawaited(_databases.remove(name));
      rethrow;
    }
  }

  /// Deletes a database file of this vault and opens an empty one in its place.
  /// Only for what can be made again, such as a search index. The old database
  /// is closed.
  Future<Database> replaceDatabase(String name) {
    _requireOpen();
    if (name == mainDatabase) throw ArgumentError('it cannot be made again');
    final old = _databases[name];
    // With its own copy of the key from the start: a lock waits for that.
    final next = _withKey((key) async {
      if (old != null) await _ignoring(old.then(EncryptedDatabase.close));
      final path = p.join(directory.path, name);
      for (final end in ['', '-wal', '-shm', '-journal']) {
        final file = File('$path$end');
        if (file.existsSync()) await file.delete();
      }
      return EncryptedDatabase.open(path, key);
    });
    _databases[name] = next;
    unawaited(
      next.then(
        (_) {},
        onError: (_) {
          if (identical(_databases[name], next)) {
            unawaited(_databases.remove(name));
          }
        },
      ),
    );
    return next;
  }

  /// Opens the search index [name], in a database file of its own.
  Future<SearchIndex> openSearchIndex(String name) => EncryptedSearchIndex.open(
    () => openDatabase(name),
    () => replaceDatabase(name),
  );

  /// Sets or replaces the passphrase. The vault key stays the same: whoever
  /// has an old copy of the slot and the old passphrase can still open it.
  Future<void> changePassphrase(String passphrase) {
    _requireOpen();
    if (passphrase.isEmpty) throw ArgumentError('the passphrase is empty');
    return _withKey(
      (key) => _slots.writePassphraseSlot(key, passphrase, cost: _cost),
    );
  }

  /// Gives [use] a copy of the key, because it takes a while and [lock] may
  /// destroy the key meanwhile. The lock waits for the copy to be gone.
  Future<T> _withKey<T>(Future<T> Function(SecureKey key) use) {
    final key = _key.copy();
    final result = use(key).whenComplete(key.dispose);
    final done = _ignoring(result);
    _keyUses.add(done);
    unawaited(done.then((_) => _keyUses.remove(done)));
    return result;
  }

  Future<void> replaceRecoveryKey(ConfirmedRecoveryKey recoveryKey) {
    _requireOpen();
    return _slots.writeRecoverySlot(_key, recoveryKey.text);
  }

  /// Creates the device slot, or creates it again after the enrolled
  /// biometrics changed. Asks for them once.
  Future<void> renewDeviceSlot() {
    _requireOpen();
    final holder = _deviceKeys;
    if (holder == null) throw StateError('no device slot on this system');
    return _slots.writeDeviceSlot(_key, holder);
  }

  /// Closes the databases but keeps the key, for a phone that puts the app to
  /// sleep. An open database file would get the app killed there.
  @override
  Future<void> suspend() => _closing ??= Future.microtask(_close);

  @override
  Future<void> resume() async {
    await _closing;
    if (!isLocked) _closing = null;
  }

  @override
  Future<void> lock() => _locking ??= Future.microtask(_lock);

  Future<void> _lock() async {
    await suspend();
    await _limited([..._keyUses]);
    _key.dispose();
    unawaited(
      Future.wait([_filesClosed, ..._keyUses]).whenComplete(_released.complete),
    );
    await _limited([for (final clear in _afterLock) Future.sync(clear)]);
  }

  Future<void> _close() async {
    await _limited([for (final finish in _unfinishedWork) Future.sync(finish)]);
    _filesClosed = Future.wait([
      _filesClosed,
      for (final database in _databases.values)
        _ignoring(database.then(EncryptedDatabase.close)),
    ]);
    _databases.clear();
    await _limited([_filesClosed]);
  }

  void _requireOpen() {
    if (!isOpen) throw StateError('the vault is locked');
  }

  static Future<void> _limited(List<Future<void>> work) =>
      Future.wait(work.map(_ignoring)).timeout(patience, onTimeout: () => []);

  static Future<void> _ignoring(Future<Object?> work) =>
      work.then((_) {}, onError: (_) {});
}
