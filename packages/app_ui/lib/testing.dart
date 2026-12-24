// SPDX-License-Identifier: AGPL-3.0-or-later

/// For tests of the interface. The app never imports this.
library;

import 'dart:ui';

/// What Flutter's desktop part keeps for screen readers, and what makes it stop.
///
/// The framework sends only the nodes that changed. The macOS and Windows part
/// of Flutter 3.50.2 (`AccessibilityBridge::CommitUpdates`) refuses an update
/// that does not fit its tree, takes none after it and can crash. Widget tests
/// do not notice, so this follows the same rules. A test binding uses it with
///
///     SemanticsUpdateBuilder createSemanticsUpdateBuilder() => tree.builder();
final class ScreenReaderTree {
  final _children = <int, List<int>>{};

  /// Why the desktop would have refused an update, oldest first.
  final List<String> refusals = [];

  SemanticsUpdateBuilder builder() => _Recorder(this);

  /// Forgets everything, as when a screen reader is switched off.
  void clear() {
    _children.clear();
    refusals.clear();
  }

  Map<int, int> _parents() => {
    for (final MapEntry(:key, :value) in _children.entries)
      for (final child in value) child: key,
  };

  Set<int> _below(int id) => {
    id,
    for (final child in _children[id] ?? const <int>[]) ..._below(child),
  };

  void apply(Map<int, List<int>> update) {
    // A new root begins a new tree, for example with the next test.
    if (_children.isEmpty && !update.containsKey(0)) {
      return refusals.add('the first update has no root');
    }
    final problem = _problem(update);
    if (problem != null) refusals.add(problem);
    // It accepts this one, but still counts the child that is gone, and crashes
    // as soon as somebody reads (flutter/flutter#195399).
    if ((_children[0]?.isNotEmpty ?? false) && (update[0]?.isEmpty ?? false)) {
      refusals.add('the root loses its last child');
    }
    _children.addAll(update);
    final reachable = _reachable();
    _children.removeWhere((id, _) => !reachable.contains(id));
  }

  String? _problem(Map<int, List<int>> update) {
    final parents = _parents();
    final moved = <int, int>{};
    for (final MapEntry(key: parent, value: children) in update.entries) {
      if (children.toSet().length != children.length) {
        return 'node $parent has a child twice';
      }
      for (final child in children) {
        if (child == 0) return 'the root is a child of node $parent';
        if (parents[child] case final old? when old != parent) {
          moved[child] = old;
        }
      }
    }
    // Nodes that move are first taken from their parents, in any order.
    final taken = <int>{};
    for (final MapEntry(key: child, value: old) in moved.entries) {
      for (final other in moved.keys) {
        if (other != child && _below(other).contains(old)) {
          return 'node $child leaves node $old, which moves with node $other';
        }
      }
      taken.addAll(_below(child));
    }
    final before = _children.keys.toSet();
    final after = {..._children, ...update};
    final seen = <int>{};
    final open = [0];
    while (open.isNotEmpty) {
      final id = open.removeLast();
      if (!seen.add(id)) return 'node $id has two parents';
      final isKnown = before.contains(id) && !taken.contains(id);
      if (!isKnown && !update.containsKey(id)) return 'node $id is not sent';
      open.addAll(after[id] ?? const []);
    }
    for (final id in update.keys) {
      if (!seen.contains(id)) return 'node $id has no parent';
    }
    return null;
  }

  Set<int> _reachable() {
    final seen = <int>{};
    final open = [0];
    while (open.isNotEmpty) {
      final id = open.removeLast();
      if (seen.add(id)) open.addAll(_children[id] ?? const []);
    }
    return seen;
  }
}

/// Reads along and hands everything on.
final class _Recorder implements SemanticsUpdateBuilder {
  _Recorder(this._tree);

  final ScreenReaderTree _tree;
  final _update = <int, List<int>>{};
  final _inner = SemanticsUpdateBuilder();

  @override
  SemanticsUpdate build() {
    _tree.apply(_update);
    return _inner.build();
  }

  @override
  void noSuchMethod(Invocation invocation) {
    final values = invocation.namedArguments;
    if (invocation.memberName != #updateNode) {
      Function.apply(_inner.updateCustomAction, const [], values);
      return;
    }
    Function.apply(_inner.updateNode, const [], values);
    _update[values[#id] as int] = [
      ...values[#childrenInTraversalOrder] as List<int>,
    ];
  }
}
