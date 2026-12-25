// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// Which lanes are shown. A view of the open chat, never stored.
final class LaneFilter {
  const LaneFilter.all() : _lanes = const {}, _isOnly = false;
  LaneFilter.only(LaneId lane) : _lanes = {lane}, _isOnly = true;
  const LaneFilter._(this._lanes, this._isOnly);

  /// The shown ones with [_isOnly], otherwise the hidden ones.
  final Set<LaneId> _lanes;

  /// Whether a lane that comes later is hidden.
  final bool _isOnly;

  bool get isAll => !_isOnly && _lanes.isEmpty;

  bool shows(LaneId lane) => _lanes.contains(lane) == _isOnly;

  /// Hides or shows [lane]. One of [all], the lanes with a tab, always stays:
  /// hiding the last one changes nothing.
  LaneFilter toggle(LaneId lane, Iterable<LaneId> all) {
    final lanes = {..._lanes};
    if (!lanes.remove(lane)) lanes.add(lane);
    final next = LaneFilter._(lanes, _isOnly);
    if (!all.any(next.shows)) return this;
    return all.every(next.shows) ? const LaneFilter.all() : next;
  }

  /// The same with the names that [change] gives the lanes.
  LaneFilter renamed(LaneId Function(LaneId lane) change) =>
      isAll ? this : LaneFilter._(_lanes.map(change).toSet(), _isOnly);

  @override
  bool operator ==(Object other) =>
      other is LaneFilter &&
      other._isOnly == _isOnly &&
      other._lanes.length == _lanes.length &&
      other._lanes.containsAll(_lanes);

  @override
  int get hashCode => Object.hash(_isOnly, Object.hashAllUnordered(_lanes));
}
