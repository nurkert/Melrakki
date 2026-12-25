// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

/// What the devices of one account share. Each kind is an entry of its own.
enum SharedKind { drafts, pins, shortcuts }

/// When and where a version was made. Orders all versions of a record in the
/// same way on every device.
final class Stamp implements Comparable<Stamp> {
  const Stamp(this.time, this.device);

  /// The largest number that JSON keeps everywhere, and later than every
  /// [DateTime]. Only a forged or damaged record gets there. Nothing follows
  /// it: a change to such a record gets the time of the clock and loses.
  static const latest = 9007199254740991;

  /// In milliseconds, from 1 to [latest]. Later than what it follows, so it is
  /// not always the time of a clock.
  final int time;
  final String device;

  @override
  int compareTo(Stamp other) => time == other.time
      ? device.compareTo(other.device)
      : time.compareTo(other.time);

  @override
  bool operator ==(Object other) =>
      other is Stamp && other.time == time && other.device == device;

  @override
  int get hashCode => Object.hash(time, device);
}

/// One version of a record: the draft of a chat, a pinned chat, a shortcut.
/// Never changed, and neither are its maps.
final class SharedRecord implements Comparable<SharedRecord> {
  const SharedRecord(
    this.key,
    this.stamp,
    this.value, {
    this.seen = const {},
    this.unknown = const {},
  });

  /// Throws a [FormatException] for everything that [toJson] does not write.
  factory SharedRecord.fromJson(Object? json) {
    if (json is Map<String, Object?>) {
      final key = json['k'];
      final time = json['t'];
      final device = json['d'];
      final value = json['v'];
      final seen = json['s'] ?? const <String, Object?>{};
      if (key is String &&
          _isTime(time) &&
          device is String &&
          seen is Map<String, Object?> &&
          seen.values.every(_isTime) &&
          (json.containsKey('x')
              ? json['x'] == 1 && !json.containsKey('v')
              : value is Map<String, Object?>)) {
        return SharedRecord(
          key,
          Stamp(time as int, device),
          value as Map<String, Object?>?,
          seen: seen.cast(),
          unknown: _without(json, const {'k', 't', 'd', 's', 'v', 'x'}),
        );
      }
    }
    // Without the content: errors may end up in a log.
    throw const FormatException('Not a shared record');
  }

  final String key;
  final Stamp stamp;

  /// Null once it is deleted.
  final Map<String, Object?>? value;

  /// The latest version of each other device that was known when this one was
  /// made. Tells a draft that was continued from one that was written without
  /// knowledge of the other.
  final Map<String, int> seen;

  /// Written by a newer version of the app, kept and written back.
  final Map<String, Object?> unknown;

  bool get isDeleted => value == null;

  /// Whether who made this version knew the one with the stamp [other].
  bool knew(Stamp other) =>
      other.time <=
      (other.device == stamp.device ? stamp.time : seen[other.device] ?? 0);

  /// The later one is greater. A device that only supposes a deletion gives it
  /// the stamp of what was deleted, so with equal stamps the value counts.
  @override
  int compareTo(SharedRecord other) {
    final order = stamp.compareTo(other.stamp);
    if (order != 0 || isDeleted == other.isDeleted) return order;
    return isDeleted ? -1 : 1;
  }

  /// A false "no" only offers a text twice.
  bool hasValueOf(SharedRecord other) =>
      jsonEncode(value) == jsonEncode(other.value);

  Map<String, Object?> toJson() => {
    ...unknown,
    'k': key,
    't': stamp.time,
    'd': stamp.device,
    if (seen.isNotEmpty) 's': seen,
    if (isDeleted) 'x': 1 else 'v': value,
  };
}

/// One kind as it lies on the server, before it is encrypted.
final class SharedState {
  const SharedState({
    this.version = knownVersion,
    this.horizon = 0,
    this.records = const {},
    this.unknown = const {},
  });

  /// Throws a [FormatException] for what is damaged, so that nobody takes it
  /// for empty. Of a newer version only the number is read.
  factory SharedState.fromJson(Object? json) {
    if (json case {'v': final int version} when version > knownVersion) {
      return SharedState(version: version);
    }
    if (json
        case <String, Object?>{
          'v': knownVersion,
          'horizon': final int horizon,
          'records': final List<Object?> list,
        }
        when horizon == 0 || _isTime(horizon)) {
      final records = {
        for (final record in list.map(SharedRecord.fromJson))
          record.key: record,
      };
      if (records.length == list.length) {
        return SharedState(
          horizon: horizon,
          records: records,
          unknown: _without(json, const {'v', 'horizon', 'records', 'pad'}),
        );
      }
    }
    throw const FormatException('Not a shared state');
  }

  static const knownVersion = 1;

  final int version;

  /// The time of the latest deletion that is no longer listed. A record that
  /// is missing may have been deleted only if it is not later than this.
  final int horizon;

  /// By their keys.
  final Map<String, SharedRecord> records;

  /// As in [SharedRecord.unknown].
  final Map<String, Object?> unknown;

  /// The filling "pad" is left to who encrypts it, and dropped when read.
  Map<String, Object?> toJson() => {
    ...unknown,
    'v': version,
    'horizon': horizon,
    'records': [for (final record in records.values) record.toJson()],
  };
}

/// A record on this device. Its row stays after a deletion.
final class LocalRecord {
  const LocalRecord(
    this.record, {
    this.shared,
    this.others = const [],
    this.known = const {},
  });

  /// The first version of a record that has no row here yet.
  factory LocalRecord.first(
    String key,
    Map<String, Object?> value, {
    required String device,
    required DateTime now,
  }) => LocalRecord(SharedRecord(key, _stamp(device, now, 0), value));

  final SharedRecord record;

  /// The stamp [record] had when it was last known to be in the shared state.
  /// An older one if it was changed since, null if it was never there.
  final Stamp? shared;

  /// Versions that lost against [record] although nobody who made it knew
  /// them, the latest loser last. Never shared. Only the user removes them.
  final List<SharedRecord> others;

  /// The latest version of each device that the user knew here and that
  /// [record] does not name: what was removed from [others], and what our
  /// version knew that lost against [record]. The server does not bring it back
  /// into [others]. Never shared itself: the next change takes it into
  /// [SharedRecord.seen].
  final Map<String, int> known;

  /// After the server took [written], a record of what was to be written. By
  /// now [record] may be a later version. Without this, a draft that was
  /// deleted elsewhere long ago would count as a new one.
  LocalRecord arrived(SharedRecord written) => shared == written.stamp
      ? this
      : LocalRecord(
          record,
          shared: written.stamp,
          others: others,
          known: known,
        );

  /// After the user changed it, or deleted it with null. Fields that [value]
  /// does not name stay as they are, because a newer version of the app may
  /// have written them: to empty a field, name it with null. A draft without
  /// any content is deleted, or it would be offered as an empty one.
  ///
  /// [keepsOld] is for a value that was written without having seen [record],
  /// such as when news arrive while somebody types: [record] is then one of
  /// the [others], and none of its fields are taken over. It does not count as
  /// seen, so the device that wrote it offers it too.
  LocalRecord changed(
    Map<String, Object?>? value, {
    required String device,
    required DateTime now,
    bool keepsOld = false,
  }) => keepsOld
      ? _next(value, const {}, others, device, now, old: record)
      : _next(
          value == null ? null : {...?record.value, ...value},
          record.unknown,
          others,
          device,
          now,
          from: [record],
        );

  /// After the user took [other], one of [others], in place of [record].
  LocalRecord swapped(
    SharedRecord other, {
    required String device,
    required DateTime now,
  }) => _next(
    other.value,
    other.unknown,
    _othersBut(other),
    device,
    now,
    old: record,
    from: [record, other],
  );

  /// After the user deleted [other], one of [others].
  LocalRecord without(SharedRecord other) => LocalRecord(
    record,
    shared: shared,
    others: _othersBut(other),
    known: latestTimes([known, _seenWith(other)]),
  );

  /// By the stamp, because [other] may have been read from the disk again.
  List<SharedRecord> _othersBut(SharedRecord other) => [
    for (final one in others)
      if (one.stamp != other.stamp) one,
  ];

  static Map<String, int> _seenWith(SharedRecord record) => {
    ...record.seen,
    record.stamp.device: record.stamp.time,
  };

  /// Offers [old] from now on. The user made the change knowing the versions
  /// [from].
  LocalRecord _next(
    Map<String, Object?>? value,
    Map<String, Object?> unknown,
    List<SharedRecord> others,
    String device,
    DateTime now, {
    SharedRecord? old,
    List<SharedRecord> from = const [],
  }) {
    final next = SharedRecord(
      record.key,
      _stamp(device, now, record.stamp.time),
      value,
      seen: latestTimes([record.seen, known, ...from.map(_seenWith)])
        ..remove(device),
      unknown: unknown,
    );
    return LocalRecord(
      next,
      shared: shared,
      others: [
        ...others,
        if (old != null && !old.isDeleted && !old.hasValueOf(next)) old,
      ],
    );
  }

  /// Later than what it follows, also where the clock is wrong. Otherwise the
  /// change would lose against what it changed.
  static Stamp _stamp(String device, DateTime now, int after) {
    final time = now.millisecondsSinceEpoch;
    return Stamp(
      time > after || after == Stamp.latest ? math.max(time, 1) : after + 1,
      device,
    );
  }
}

bool _isTime(Object? time) => time is int && time > 0 && time <= Stamp.latest;

Map<String, Object?> _without(Map<String, Object?> json, Set<String> known) => {
  for (final MapEntry(:key, :value) in json.entries)
    if (!known.contains(key)) key: value,
};

/// For each device the latest of all the times.
Map<String, int> latestTimes(Iterable<Map<String, int>> all) {
  final times = <String, int>{};
  for (final one in all) {
    for (final MapEntry(key: device, value: time) in one.entries) {
      times[device] = math.max(time, times[device] ?? 0);
    }
  }
  return times;
}
