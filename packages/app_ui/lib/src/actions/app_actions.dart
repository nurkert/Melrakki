// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';

import 'action_scope.dart';

/// Runs the given actions while it is on the screen. Null means that this part
/// of the app has the action, but it is not possible now.
class AppActions extends StatefulWidget {
  const AppActions({super.key, required this.handlers, required this.child});

  /// The set of actions stays the same for the life of the widget.
  final Map<AppAction, VoidCallback?> handlers;
  final Widget child;

  @override
  State<AppActions> createState() => _AppActionsState();
}

class _AppActionsState extends State<AppActions> {
  ActionRegistry? _registry;
  final _removers = <VoidCallback>[];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = ActionScope.registryOf(context);
    if (registry == _registry) return;
    _remove();
    _registry = registry;
    for (final action in widget.handlers.keys) {
      _removers.add(
        registry.register(
          action,
          () => widget.handlers[action]?.call(),
          isEnabled: () => widget.handlers[action] != null,
        ),
      );
    }
  }

  @override
  void didUpdateWidget(AppActions old) {
    super.didUpdateWidget(old);
    for (final MapEntry(:key, :value) in widget.handlers.entries) {
      if ((value == null) != (old.handlers[key] == null)) {
        return _registry?.changed();
      }
    }
  }

  void _remove() {
    for (final remove in _removers) {
      remove();
    }
    _removers.clear();
  }

  @override
  void dispose() {
    _remove();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
