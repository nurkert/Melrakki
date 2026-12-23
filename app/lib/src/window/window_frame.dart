// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/action_labels.dart';
import '../../l10n/generated/app_localizations.dart';
import 'window_channel.dart';

/// Connects [AppWindowFrame] with the runner, the actions and the texts.
/// Belongs below [ActionScope] and around everything else, also the lock.
class WindowFrame extends StatefulWidget {
  const WindowFrame({super.key, required this.child});

  final Widget child;

  @override
  State<WindowFrame> createState() => _WindowFrameState();
}

class _WindowFrameState extends State<WindowFrame> {
  final _window = WindowChannel();
  final _removers = <VoidCallback>[];
  ActionRegistry? _registry;
  (Color, double, bool)? _painted;
  bool _isWindow = false;

  @override
  void initState() {
    super.initState();
    _window.addListener(_onState);
  }

  /// The menu shows whether there is a window to close.
  void _onState() {
    if (_isWindow == _window.value.canDrag) return;
    _isWindow = !_isWindow;
    _registry?.changed();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _register(ActionScope.registryOf(context));
    final theme = AppTheme.of(context);
    final paint = (
      theme.colors.window,
      theme.radius(AppRadii.l).topLeft.x,
      theme.isDark,
    );
    if (paint == _painted) return;
    _painted = paint;
    // After the frame that shows the same colours, never before it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final (background, radius, isDark) = paint;
      if (mounted) {
        _window.paint(background: background, radius: radius, isDark: isDark);
      }
    });
  }

  void _register(ActionRegistry registry) {
    if (registry == _registry) return;
    _remove();
    _registry = registry;
    // Phones have no window to close.
    bool isWindow() => _window.value.canDrag;
    _removers.addAll([
      registry.register(
        AppAction.closeWindow,
        _window.close,
        isEnabled: isWindow,
      ),
      registry.register(
        AppAction.minimizeWindow,
        _window.minimize,
        isEnabled: isWindow,
      ),
      registry.register(
        AppAction.toggleFullScreen,
        _window.toggleFullScreen,
        isEnabled: isWindow,
      ),
    ]);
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
    _window.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    void run(AppAction action) => _registry!.run(action);
    return ValueListenableBuilder(
      valueListenable: _window,
      child: widget.child,
      builder: (context, state, child) => AppWindowFrame(
        state: state,
        commands: {
          AppWindowControl.minimize: (
            label: texts.action(AppAction.minimizeWindow),
            onPressed: () => run(AppAction.minimizeWindow),
          ),
          AppWindowControl.maximize: (
            label: state.isFullScreen
                ? texts.windowLeaveFullScreen
                : state.isMaximized
                ? texts.windowRestore
                : texts.windowMaximize,
            onPressed: state.isFullScreen
                ? () => run(AppAction.toggleFullScreen)
                : _window.maximize,
          ),
          AppWindowControl.close: (
            label: texts.action(AppAction.closeWindow),
            onPressed: () => run(AppAction.closeWindow),
          ),
        },
        onDrag: _window.drag,
        onClick: _window.click,
        child: child!,
      ),
    );
  }
}
