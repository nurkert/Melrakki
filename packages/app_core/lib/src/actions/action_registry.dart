// SPDX-License-Identifier: AGPL-3.0-or-later
import 'app_action.dart';

typedef ActionHandler = void Function();

/// Connects actions to the part of the app that can currently run them.
///
/// The most recent registration wins, so an open dialog can take over an
/// action and give it back when it closes.
final class ActionRegistry {
  final _handlers = <AppAction, List<_Registration>>{};

  /// Called when [canRun] may answer differently, for a menu that shows it.
  void Function()? onChanged;

  /// Whoever registered with `isEnabled` says that its answer has changed.
  void changed() => onChanged?.call();

  /// Registers [handler] and returns a function that removes it again.
  void Function() register(
    AppAction action,
    ActionHandler handler, {
    bool Function()? isEnabled,
  }) {
    final registration = _Registration(handler, isEnabled);
    final stack = _handlers.putIfAbsent(action, () => [])..add(registration);
    changed();
    return () {
      stack.remove(registration);
      changed();
    };
  }

  bool canRun(AppAction action) {
    final stack = _handlers[action];
    if (stack == null || stack.isEmpty) return false;
    return stack.last.isEnabled?.call() ?? true;
  }

  /// Whether some part of the app offers [action] now, possible or not.
  bool isRegistered(AppAction action) => _handlers[action]?.isNotEmpty ?? false;

  /// Every action that can run now, in the order of [AppAction].
  List<AppAction> get possible => [...AppAction.values.where(canRun)];

  /// Runs [action] if possible and reports whether it ran.
  bool run(AppAction action) {
    if (!canRun(action)) return false;
    _handlers[action]!.last.handler();
    return true;
  }
}

final class _Registration {
  const _Registration(this.handler, this.isEnabled);

  final ActionHandler handler;
  final bool Function()? isEnabled;
}
