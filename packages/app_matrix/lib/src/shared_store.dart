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
  SharedStore._(this._db, this._rows, this._unreadable);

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

  /// The rows of known kinds that could not be read. They stay as they are
  /// until something new is put in their place.
  final Set<SharedPlace> _unreadable;

  /// The table is made by the steps of the database.
  ///
  /// A row that cannot be read is left out: one damaged text must not keep the
  /// account and all other texts away. So is a kind that only a newer version
  /// of the app knows.
  static Future<SharedStore> open(Database db) async {
    final rows = <SharedPlace, LocalRecord>{};
    final unreadable = <SharedPlace>{};
    final kinds = SharedKind.values.asNameMap();
    for (final row in await db.query('shared')) {
      if (row case {
        'account_id': final String accountId,
        'kind': final String kindName,
        'key': final String key,
      }) {
        final kind = kinds[kindName];
        if (kind == null) continue;
        final place = (accountId: accountId, kind: kind, key: key);
        try {
          rows[place] = _read(key, row);
        } on FormatException {
          unreadable.add(place);
        }
      }
    }
    return SharedStore._(db, rows, unreadable);
  }

  /// Throws a [FormatException] if the content cannot be read. Damage to what
  /// only merging needs takes no text away: at worst one is offered twice.
  static LocalRecord _read(String key, Map<String, Object?> row) {
    Object? json(String column) => switch (row[column]) {
      null => null,
      final String text => jsonDecode(text),
      _ => throw const FormatException('Not a text'),
    };
    T? tryJson<T>(String column) {
      try {
        return switch (json(column)) {
          final T value => value,
          _ => null,
        };
      } on FormatException {
        return null;
      }
    }

    Map<String, int> times(String column) => {
      for (final MapEntry(key: device, value: time)
          in (tryJson<Map<String, Object?>>(column) ?? const {}).entries)
        if (time is int) device: time,
    };

    if (row case {
      'changed_at': final int time,
      'device_id': final String device,
      'is_deleted': final int isDeleted,
    }) {
      final value = isDeleted == 1 ? null : json('value');
      if (isDeleted == 1 || value is Map<String, Object?>) {
        return LocalRecord(
          SharedRecord(
            key,
            Stamp(time, device),
            value as Map<String, Object?>?,
            seen: times('seen'),
            unknown: tryJson('unknown') ?? const {},
          ),
          shared: switch ((row['shared_at'], row['shared_by'])) {
            (final int time, final String device) => Stamp(time, device),
            _ => null,
          },
          others: [
            for (final other in tryJson<List<Object?>>('others') ?? const [])
              ?_tryRecord(other),
          ],
          known: times('known'),
        );
      }
    }
    // Without the content: errors may end up in a log.
    throw const FormatException('Not a shared row');
  }

  static SharedRecord? _tryRecord(Object? json) {
    try {
      return SharedRecord.fromJson(json);
    } on FormatException {
      return null;
    }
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
    _unreadable.remove(place);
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
    for (final place in [..._unreadable]) {
      if (place.kind != kind || place.key != key) continue;
      // Whatever it holds goes too.
      final first = LocalRecord.first(key, const {}, device: device, now: now);
      put(place, first.changed(null, device: device, now: now)).ignore();
    }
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

  /// Deletes the rows for which [goes] says so, and leaves nothing to tell
  /// others. Only for a device that shares nothing.
  Future<void> erase(
    bool Function(SharedPlace place, Stamp? stamp) goes,
  ) async {
    final places = [
      for (final place in {..._rows.keys, ..._unreadable})
        if (goes(place, _rows[place]?.record.stamp)) place,
    ];
    if (places.isEmpty) return;
    await flush(
      within: (t) async {
        for (final (:accountId, :kind, :key) in places) {
          await t.delete(
            'shared',
            where: 'account_id = ? AND kind = ? AND key = ?',
            whereArgs: [accountId, kind.name, key],
          );
        }
      },
    );
    // Only now: if it fails, the next time has to find them again.
    for (final place in places) {
      _rows.remove(place);
      _unreadable.remove(place);
      _unwritten.remove(place);
    }
    places.forEach(_changes.add);
  }

  /// Gives every record from after [now] this time. Only for a device that
  /// shares nothing: for others it would be an older version.
  Future<void> dateBack(DateTime now) async {
    final time = now.millisecondsSinceEpoch;
    for (final place in [..._rows.keys]) {
      final row = _rows[place]!;
      final SharedRecord(:key, :stamp, :value, :seen, :unknown) = row.record;
      if (stamp.time <= time) continue;
      final record = SharedRecord(
        key,
        Stamp(time, stamp.device),
        value,
        seen: seen,
        unknown: unknown,
      );
      put(
        place,
        LocalRecord(
          record,
          shared: row.shared,
          others: row.others,
          known: row.known,
        ),
      ).ignore();
    }
    await flush();
  }

  /// For when the account goes: nothing is left to share.
  Future<void> clear() async {
    _rows.clear();
    _unwritten.clear();
    _unreadable.clear();
    // Together with what is being written now.
    await flush(within: (t) => t.delete('shared'));
  }

  /// Writes the rest, also what is changed meanwhile. Nothing can be changed
  /// afterwards.
  Future<void> close() async {
    try {
      do {
        await flush();
      } while (_unwritten.isNotEmpty);
    } finally {
      _isClosed = true;
      _timer?.cancel();
      // Only after a failure is there somebody left who waits.
      _next
        ?..future.ignore()
        ..completeError(const AccountException(AccountFailure.wrongState));
      _next = null;
      unawaited(_changes.close());
    }
  }
}
