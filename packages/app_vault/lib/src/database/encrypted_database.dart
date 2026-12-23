// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

enum DatabaseFailure {
  /// The loaded SQLite library cannot encrypt. Nothing was written.
  notEncrypted,

  /// The key is wrong or the file is damaged.
  rejected,
}

/// The database did not open. Replaces the driver's exception, whose text
/// contains the SQL statement and with it the key.
final class DatabaseNotOpened implements Exception {
  const DatabaseNotOpened(this.failure);

  final DatabaseFailure failure;

  @override
  String toString() => 'DatabaseNotOpened(${failure.name})';
}

/// Opens SQLCipher databases with the vault key. There is deliberately no way
/// to open one without a key.
abstract final class EncryptedDatabase {
  static const _keyBytes = 32;

  static Future<Database> open(String path, SecureKey key) {
    if (key.length != _keyBytes) throw ArgumentError('needs 256 bits');
    return databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        singleInstance: false,
        onConfigure: (db) async {
          await _requireEncryption(db);
          await _unlock(db, key);
          await db.rawQuery('PRAGMA journal_mode = WAL');
          await db.execute('PRAGMA secure_delete = ON');
          await db.execute('PRAGMA temp_store = MEMORY');
        },
      ),
    );
  }

  static Future<void> _requireEncryption(Database db) async {
    final version = await db.rawQuery('PRAGMA cipher_version');
    if (version.isEmpty) {
      throw const DatabaseNotOpened(DatabaseFailure.notEncrypted);
    }
  }

  static Future<void> _unlock(Database db, SecureKey key) async {
    try {
      // The x'…' form is a raw key without PBKDF2: the vault key is already
      // random. PRAGMA key never fails for a wrong one; the first read does.
      final literal = key.runUnlockedSync(_hex);
      await db.rawQuery('PRAGMA key = "x\'$literal\'"');
      await db.rawQuery('SELECT count(*) FROM sqlite_master');
    } on DatabaseException {
      throw const DatabaseNotOpened(DatabaseFailure.rejected);
    }
  }

  static String _hex(Uint8List bytes) =>
      [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();
}
