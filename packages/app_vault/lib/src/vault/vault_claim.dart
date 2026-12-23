// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

/// Another running copy of the app uses this vault.
final class VaultInUse implements Exception {
  const VaultInUse();

  @override
  String toString() => 'VaultInUse';
}

/// Reserves a vault for this process, so that a second copy of the app cannot
/// take a vault that is just being created for the remains of one.
///
/// The system releases the claim when the process ends, however it ends. The
/// empty file stays: deleting it could let two processes in.
final class VaultClaim {
  VaultClaim(this._file);

  /// What the systems answer when another process holds the lock: EACCES on
  /// all, EAGAIN on Linux and macOS, ERROR_LOCK_VIOLATION on Windows.
  static const _taken = {13, 11, 35, 33};

  /// Referenced here, because a file that is no longer used gets closed.
  static final _held = <VaultClaim>{};

  final File _file;
  RandomAccessFile? _open;

  /// Throws [VaultInUse] if another process has the vault. Phones run an app
  /// only once and need no claim.
  Future<void> take() async {
    if (_open != null || Platform.isAndroid || Platform.isIOS) return;
    await _file.parent.create(recursive: true);
    final open = await _file.open(mode: FileMode.append);
    try {
      await open.lock();
    } on FileSystemException catch (error) {
      await open.close();
      if (_taken.contains(error.osError?.errorCode)) throw const VaultInUse();
      rethrow;
    }
    _open = open;
    _held.add(this);
  }

  Future<void> release() async {
    final open = _open;
    _open = null;
    _held.remove(this);
    await open?.close();
  }
}
