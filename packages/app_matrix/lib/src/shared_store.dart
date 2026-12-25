// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// Where a record is. In [key] is the chat of a draft.
typedef SharedPlace = ({String accountId, SharedKind kind, String key});

/// What the devices of an account share, or may share one day. All of it is in
/// memory; changes hold there at once and are written a moment later.
///
/// A row stays after its record was deleted. Without it, the deletion could not
/// be told to other devices, and one of them could bring the record back.
final class SharedStore {
  SharedStore._(this._db, this._rows);

  /// While somebody types, not every letter is written at once.
  static const _pause = Duration(milliseconds: 400);

  final Database _db;
  final Map<SharedPlace, LocalRecord> _rows;
  final _changes = StreamController<SharedPlace>.broadcast();

  /// The ID of this device in the current session.
  String device = '';

  final _unwritten = <SharedPlace>{};
  Timer? _timer;

  /// Completes when everything that has changed by now is written.
  Completer<void>? _next;
  Future<void> _writing = Future.value();
  bool _isClosed = false;

  /// The table is made by the steps of the database.
  static Future<SharedStore> open(Database db) async => SharedStore._(db, {
    for (final row in await db.query('shared'))
      (
        accountId: row['account_id']! as String,
        kind: SharedKind.values.byName(row['kind']! as String),
        key: row['key']! as String,
      ): _read(
        row,
      ),
  });

  static LocalRecord _read(Map<String, Object?> row) {
    Map<String, Object?>? map(String column) => switch (row[column]) {
      final String text => jsonDecode(text) as Map<String, Object?>,
      _ => null,
    };
    return LocalRecord(
      SharedRecord(
        row['key']! as String,
        Stamp(row['changed_at']! as int, row['device_id']! as String),
        row['is_deleted'] == 1 ? null : map('value'),
        seen: map('seen')?.cast() ?? const {},
        unknown: map('unknown') ?? const {},
      ),
      shared: switch (row['shared_at']) {
        final int time => Stamp(time, row['shared_by']! as String),
        _ => null,
      },
      others: switch (row['others']) {
        final String text => [
          for (final other in jsonDecode(text) as List)
            SharedRecord.fromJson(other),
        ],
        _ => const [],
      },
      known: map('known')?.cast() ?? const {},
    );
  }

  /// The places whose record was changed by something else than typing.
  Stream<SharedPlace> get changes => _changes.stream;

  LocalRecord? operator [](SharedPlace place) => _rows[place];

  /// By their keys, also the deleted ones.
  Map<String, LocalRecord> of(String accountId, SharedKind kind) => {
    for (final MapEntry(key: place, value: row) in _rows.entries)
      if (place.accountId == accountId && place.kind == kind) place.key: row,
  };

  /// Takes the place of what was there. Completes once it is written, which can
  /// be together with a later one. [tells] about it in [changes].
  Future<void> put(SharedPlace place, LocalRecord row, {bool tells = false}) {
    if (_isClosed) throw const AccountException(AccountFailure.wrongState);
    _rows[place] = row;
    _unwritten.add(place);
    if (tells) _changes.add(place);
    return written();
  }

  /// Completes when what has changed is written. If that has failed before, it
  /// is tried again.
  Future<void> written() {
    if (_unwritten.isEmpty) return _writing;
    _timer ??= Timer(_pause, () => flush().ignore());
    return (_next ??= Completer()).future;
  }

  /// Writes now what has changed, in one transaction with [within]. If this
  /// fails, the next change or [flush] tries again, but without [within].
  Future<void> flush({Future<void> Function(Transaction t)? within}) {
    _timer?.cancel();
    _timer = null;
    final next = _next;
    _next = null;
    final writing = _writing
        .then((_) {}, onError: (_) {})
        .then((_) => _write(within));
    if (next != null) {
      writing.then(next.complete, onError: next.completeError).ignore();
      // Not everybody who changes something waits for it.
      next.future.ignore();
    }
    return _writing = writing..ignore();
  }

  Future<void> _write(Future<void> Function(Transaction t)? within) async {
    final places = {..._unwritten};
    if (places.isEmpty && within == null) return;
    _unwritten.clear();
    try {
      await _db.transaction((t) async {
        for (final place in places) {
          if (_rows[place] case final row?) await _writeRow(t, place, row);
        }
        await within?.call(t);
      });
    } catch (_) {
      _unwritten.addAll(places);
      rethrow;
    }
  }

  static Future<void> _writeRow(
    Transaction t,
    SharedPlace place,
    LocalRecord row,
  ) {
    String? json(Object value, {required bool isEmpty}) =>
        isEmpty ? null : jsonEncode(value);
    final LocalRecord(:record, :shared, :others, :known) = row;
    final values = {
      'value': record.isDeleted ? null : jsonEncode(record.value),
      'changed_at': record.stamp.time,
      'device_id': record.stamp.device,
      'is_deleted': record.isDeleted ? 1 : 0,
      'seen': json(record.seen, isEmpty: record.seen.isEmpty),
      'unknown': json(record.unknown, isEmpty: record.unknown.isEmpty),
      'shared_at': shared?.time,
      'shared_by': shared?.device,
      'others': json([
        for (final other in others) other.toJson(),
      ], isEmpty: others.isEmpty),
      'known': json(known, isEmpty: known.isEmpty),
    };
    return t.execute(
      'INSERT INTO shared (account_id, kind, key, version, '
      '${values.keys.join(', ')}) '
      'VALUES (?, ?, ?, 1${', ?' * values.length}) '
      'ON CONFLICT (account_id, kind, key) DO UPDATE SET '
      'version = version + 1, '
      '${values.keys.map((name) => '$name = excluded.$name').join(', ')}',
      [place.accountId, place.kind.name, place.key, ...values.values],
    );
  }

  /// Deletes the record [key] of every account, with all its other versions.
  /// Written with the next [flush].
  void deleteAll(SharedKind kind, String key, {required DateTime now}) {
    for (final place in [..._rows.keys]) {
      if (place.kind != kind || place.key != key) continue;
      var row = _rows[place]!;
      if (row.record.isDeleted && row.others.isEmpty) continue;
      for (final other in row.others) {
        row = row.without(other);
      }
      if (!row.record.isDeleted) {
        row = row.changed(null, device: device, now: now);
      }
      put(place, row, tells: true).ignore();
    }
  }

  /// For when the account goes: nothing is left to share.
  Future<void> clear() async {
    _rows.clear();
    _unwritten.clear();
    // Together with what is being written now.
    await flush(within: (t) => t.delete('shared'));
  }

  /// Writes the rest. Nothing can be changed afterwards.
  Future<void> close() async {
    try {
      await flush();
    } finally {
      _isClosed = true;
      _timer?.cancel();
      unawaited(_changes.close());
    }
  }
}
