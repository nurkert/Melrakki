// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'key_combo_reader.dart';

/// Runs actions from the keyboard for the whole app and gives the widgets
/// below access to the registry. There is exactly one, at the root.
class ActionScope extends StatefulWidget {
  const ActionScope({
    super.key,
    required this.registry,
    required this.keymap,
    this.enabled = true,
    required this.child,
  });

  final ActionRegistry registry;
  final Keymap keymap;

  /// False while the app is locked or a new combination is being recorded.
  final bool enabled;
  final Widget child;

  static ActionRegistry registryOf(BuildContext context) =>
      _scope(context).registry;

  /// The current bindings. Rebuilds the caller when one changes.
  static Keymap keymapOf(BuildContext context) => _scope(context).keymap;

  static _ActionData _scope(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ActionData>()!;

  @override
  State<ActionScope> createState() => _ActionScopeState();
}

class _ActionScopeState extends State<ActionScope> {
  @override
  void initState() {
    super.initState();
    // Before the focused widget, because text fields use some of the same keys.
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (!widget.enabled || event is KeyUpEvent) return KeyEventResult.ignored;
    final combo = readKeyCombo(event);
    if (combo == null || !combo.isAssignable) return KeyEventResult.ignored;
    final action = widget.keymap.actionFor(combo);
    if (action == null || !widget.registry.canRun(action)) {
      return KeyEventResult.ignored;
    }
    // Holding the keys down must not run the action again or type a character.
    if (event is KeyDownEvent) widget.registry.run(action);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => _ActionData(
    registry: widget.registry,
    keymap: widget.keymap,
    child: widget.child,
  );
}

class _ActionData extends InheritedWidget {
  const _ActionData({
    required this.registry,
    required this.keymap,
    required super.child,
  });

  final ActionRegistry registry;
  final Keymap keymap;

  @override
  bool updateShouldNotify(_ActionData old) =>
      registry != old.registry || keymap != old.keymap;
}
