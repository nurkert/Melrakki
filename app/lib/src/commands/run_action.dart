// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';

/// Who had the keyboard before something was laid above the screen, so that a
/// command that is chosen there means the same as before.
final class LastFocus {
  LastFocus() : _node = _now();

  final FocusNode? _node;

  static FocusNode? _now() {
    final node = FocusManager.instance.primaryFocus;
    // A scope says only that nothing in it has the keyboard.
    return node is FocusScopeNode ? null : node;
  }

  bool get _isBack => _node == null || _node.hasPrimaryFocus;

  /// Waits until the screen can be used again. False if the keyboard is not
  /// where it was.
  Future<bool> comesBack() async {
    for (var i = 0; i < _patience && !_isBack; i++) {
      await _frame();
    }
    // The screen says what is possible with the frame after that.
    await _frame();
    return _isBack;
  }

  /// Runs [action] as if its keys had been pressed before. False if that is
  /// not possible any more.
  Future<bool> run(ActionRegistry registry, AppAction action) async {
    final isBack = await comesBack();
    // Another message than the one that was meant.
    if (!isBack && action.group == ActionGroup.message) return false;
    return runSoon(registry, action);
  }
}

/// Frames until a closed dialog has given everything back.
const _patience = 12;

/// Runs [action] once the screen that offers it can be used again. False if
/// that does not happen.
Future<bool> runSoon(ActionRegistry registry, AppAction action) async {
  for (var i = 0; i < _patience && !registry.canRun(action); i++) {
    await _frame();
  }
  return registry.run(action);
}

Future<void> _frame() {
  WidgetsBinding.instance.scheduleFrame();
  return WidgetsBinding.instance.endOfFrame;
}
