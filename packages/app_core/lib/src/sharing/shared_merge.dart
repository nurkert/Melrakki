// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/values.dart';
import 'shared_record.dart';

/// How long a deletion is listed for devices that were away.
const deletionsKept = Duration(days: 90);

/// Merges the rows of one kind on [device] with the shared state [remote], an
/// empty one if there is none yet. The later version of each record wins.
///
/// Returns all rows, the unchanged ones as the same objects, and what is to be
/// written, or null if the server has everything.
///
/// The rows must be stored before anything is written. If one of them was
/// changed in the meantime, merge again first: a version may have got a later
/// time here, and a change made to the old row would lose against it unnoticed.
/// Once the server took it, tell [LocalRecord.arrived]. Another device may
/// still write over it at any time, which the next merge puts right.
/// A state of a newer version changes nothing and is not written over.
///
/// [keeps] says which values are worth being offered if they lose without
/// having been known to the winner. They stay in [LocalRecord.others] on the
/// device that made them, and on the one that made the winner if it sees them.
({List<LocalRecord> rows, SharedState? toWrite}) mergeShared(
  Iterable<LocalRecord> local,
  SharedState remote, {
  required String device,
  required DateTime now,
  bool Function(Map<String, Object?> value)? keeps,
}) {
  if (remote.version > SharedState.knownVersion) {
    return (rows: [...local], toWrite: null);
  }
  final rows = <LocalRecord>[];
  final records = {...remote.records};
  final added = {...remote.records};
  var mustWrite = false;

  for (final row in local) {
    final mine = row.record;
    final theirs = added.remove(mine.key);
    var record = mine;
    var shared = row.shared;
    SharedRecord? loser;
    var writes = false;
    if (theirs != null) {
      final order = mine.compareTo(theirs);
      if (order > 0) {
        writes = true;
        loser = theirs;
      } else {
        if (order < 0) {
          record = theirs;
          loser = mine;
        }
        shared = theirs.stamp;
      }
      if (loser != null &&
          (record.knew(loser.stamp) ||
              loser.stamp.time <= (row.known[loser.stamp.device] ?? 0))) {
        loser = null;
      }
    } else if (mine.isDeleted) {
      // Nobody needs to hear of a draft that was never shared, or of a
      // deletion that the horizon already tells.
      writes = shared != null && mine.stamp.time > remote.horizon;
    } else if (shared == mine.stamp && mine.stamp.time <= remote.horizon) {
      // Deleted long ago, or lost by the server: nobody can tell.
      record = SharedRecord(
        mine.key,
        mine.stamp,
        null,
        seen: mine.seen,
        unknown: mine.unknown,
      );
      loser = mine;
    } else {
      writes = true;
    }

    if (writes) {
      if (shared != mine.stamp &&
          mine.stamp.time <= remote.horizon &&
          remote.horizon < Stamp.latest) {
        // Must not be taken for something that was deleted long ago.
        record = SharedRecord(
          mine.key,
          Stamp(remote.horizon + 1, mine.stamp.device),
          mine.value,
          seen: mine.seen,
          unknown: mine.unknown,
        );
      }
      records[mine.key] = record;
      mustWrite = true;
    }

    final others = [
      ...row.others,
      if (loser case SharedRecord(:final value?)
          when mine.stamp.device == device &&
              (keeps?.call(value) ?? false) &&
              !row.others.any(loser.hasValueOf))
        loser,
    ]..removeWhere(record.hasValueOf);
    rows.add(
      identical(record, mine) &&
              shared == row.shared &&
              sameItems(others, row.others)
          ? row
          : LocalRecord(
              record,
              shared: shared,
              others: others,
              known: identical(record, theirs)
                  ? latestTimes([row.known, mine.seen])
                  : row.known,
            ),
    );
  }
  rows.addAll([
    for (final record in added.values)
      LocalRecord(record, shared: record.stamp),
  ]);
  if (!mustWrite) return (rows: rows, toWrite: null);

  // Only what others could already see.
  var horizon = remote.horizon;
  final oldest = now.subtract(deletionsKept).millisecondsSinceEpoch;
  for (final old in remote.records.values) {
    if (!old.isDeleted || old.stamp.time >= oldest) continue;
    if (!identical(records[old.key], old)) continue;
    records.remove(old.key);
    if (old.stamp.time > horizon) horizon = old.stamp.time;
  }
  return (
    rows: rows,
    toWrite: SharedState(
      horizon: horizon,
      records: records,
      unknown: remote.unknown,
    ),
  );
}
