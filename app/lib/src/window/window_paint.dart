// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const _channel = MethodChannel('app/window');

/// Gives the title bar of macOS the ground and brightness of the app, which
/// may differ from those of the system.
class WindowPaint extends StatefulWidget {
  const WindowPaint({super.key, required this.child});

  final Widget child;

  @override
  State<WindowPaint> createState() => _WindowPaintState();
}

class _WindowPaintState extends State<WindowPaint> {
  (int, bool)? _painted;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    final theme = AppTheme.of(context);
    final paint = (theme.colors.window.toARGB32(), theme.isDark);
    if (paint == _painted) return;
    _painted = paint;
    unawaited(_paint(paint.$1, isDark: paint.$2));
  }

  static Future<void> _paint(int background, {required bool isDark}) async {
    try {
      await _channel.invokeMethod<void>('paint', {
        'background': background,
        'dark': isDark,
      });
    } on MissingPluginException {
      // In a test. The bar then stays as the system draws it.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
