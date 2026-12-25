// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// Brings a database from one version to the next. One that was merged is never
/// changed: databases exist that have taken it already.
typedef SchemaStep = Future<void> Function(Transaction t);

/// Brings a database to the version `steps.length`, all in one transaction.
/// Throws [AccountFailure.startFailed] for a newer one and changes nothing in
/// it. If the newer app was killed, SQLite may still move its journal into the
/// file when the database closes: other bytes, the same content.
Future<void> takeSteps(Database db, List<SchemaStep> steps) async {
  final version =
      (await db.rawQuery('PRAGMA user_version')).single.values.single! as int;
  // No version of ours is negative. Such a file is not one to work on.
  if (version < 0 || version > steps.length) {
    throw const AccountException(AccountFailure.startFailed);
  }
  if (version == steps.length) return;
  await db.transaction((t) async {
    for (final step in steps.skip(version)) {
      await step(t);
    }
    await t.execute('PRAGMA user_version = ${steps.length}');
  });
}

/// Moves the journal of [db] into its file and empties it. Otherwise the old
/// pages, with what was deleted, stay there for a while. Fails if something
/// else keeps the database from that.
Future<void> emptyJournal(Database db) async {
  final result = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  if (result.firstOrNull?['busy'] != 0) {
    throw const AccountException(AccountFailure.unexpected);
  }
}
