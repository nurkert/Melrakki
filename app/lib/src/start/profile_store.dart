// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// The profile of this device: one row in the vault, written in the same step
/// that creates it. Nothing outside the vault tells which one it is.
abstract final class ProfileStore {
  static const _personal = 'personal';
  static const _workplace = 'workplace';

  /// Only for a new vault, see `Vault.create`. A personal one gets its row as
  /// well, so that both look the same from outside.
  static Future<void> write(Database database, DeviceProfile profile) async {
    await database.execute(
      'CREATE TABLE profile (kind TEXT NOT NULL, days INTEGER)',
    );
    await database.insert('profile', switch (profile) {
      PersonalProfile() => {'kind': _personal},
      WorkplaceProfile(:final days) => {'kind': _workplace, 'days': days.days},
    });
  }

  /// A vault from before there were profiles has none and is personal. It stays
  /// as it is. Anything unknown throws: it must never be taken for personal.
  static Future<DeviceProfile> read(Database database) async {
    final tables = await database.query(
      'sqlite_master',
      columns: ['name'],
      where: "type = 'table' AND name = 'profile'",
    );
    if (tables.isEmpty) return const PersonalProfile();
    final rows = await database.query('profile', columns: ['kind', 'days']);
    if (rows case [{'kind': _personal, 'days': null}]) {
      return const PersonalProfile();
    }
    if (rows case [{'kind': _workplace, 'days': final int days}]) {
      for (final kept in KeptDays.values) {
        if (kept.days == days) return WorkplaceProfile(kept);
      }
    }
    throw const FormatException('unknown profile');
  }
}
