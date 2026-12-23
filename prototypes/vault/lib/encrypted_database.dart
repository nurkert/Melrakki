// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Thrown instead of the driver's exception, whose text would contain the SQL
/// and its arguments and with them the key.
class DatabaseLocked implements Exception {
  const DatabaseLocked(this.reason);
  final String reason;
  @override
  String toString() => 'DatabaseLocked: $reason';
}

/// Opens [path] with SQLCipher and a raw 256-bit [key].
///
/// Refuses before the first write if the loaded library is not SQLCipher.
/// A null [key] opens a plain database; it exists only for the positive
/// control of the marker scan and for the speed comparison.
Future<Database> openDatabaseFile(
  String path, {
  required Uint8List? key,
  String journalMode = 'WAL',
}) => databaseFactoryFfi.openDatabase(
  path,
  options: OpenDatabaseOptions(
    singleInstance: false,
    onConfigure: (db) async {
      if (key != null) await _unlock(db, key);
      await db.rawQuery('PRAGMA journal_mode = $journalMode');
      await db.execute('PRAGMA secure_delete = ON');
      await db.execute('PRAGMA temp_store = MEMORY');
    },
  ),
);

Future<void> _unlock(Database db, Uint8List key) async {
  if (key.length != 32) throw ArgumentError('the key must have 256 bits');
  final version = await db.rawQuery('PRAGMA cipher_version');
  if (version.isEmpty) {
    throw const DatabaseLocked('the loaded SQLite library is not SQLCipher');
  }
  final hex = [for (final b in key) b.toRadixString(16).padLeft(2, '0')].join();
  try {
    // The x'…' form is a raw key: no PBKDF2, the vault key is already random.
    await db.rawQuery('PRAGMA key = "x\'$hex\'"');
  } on DatabaseException {
    throw const DatabaseLocked('the key was not accepted');
  }
  try {
    // PRAGMA key never fails for a wrong key; the first read does.
    await db.rawQuery('SELECT count(*) FROM sqlite_master');
  } on DatabaseException {
    throw const DatabaseLocked('wrong key or damaged file');
  }
}
