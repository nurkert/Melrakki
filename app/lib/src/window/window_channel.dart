// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Talks to the window code in the runners. Systems without it, such as
/// Android, keep the default state and ignore the commands.
final class WindowChannel extends ValueNotifier<AppWindowState> {
  WindowChannel() : super(const AppWindowState()) {
    _channel.setMethodCallHandler(_onCall);
    unawaited(_connect());
    unawaited(
      WidgetsBinding.instance.waitUntilFirstFrameRasterized.then(
        (_) => _send('ready'),
      ),
    );
  }

  static const _channel = MethodChannel('app/window');

  bool _isDisposed = false;
  bool _hasReport = false;

  /// The answer can arrive after reports that are newer than it.
  Future<void> _connect() async {
    final answer = await _send('state');
    if (!_hasReport) _update(answer);
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'state') return;
    _hasReport = true;
    _update(call.arguments);
  }

  void _update(Object? answer) {
    if (_isDisposed || answer is! Map<Object?, Object?>) return;
    value = AppWindowState.fromMap(answer);
  }

  Future<Object?> _send(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('Window: $method failed (${error.code})');
      return null;
    }
  }

  void drag() => unawaited(_send('drag'));
  void click(AppWindowClick click) => unawaited(_send('click', click.name));
  void minimize() => unawaited(_send('minimize'));

  /// Maximises or restores.
  void maximize() => unawaited(_send('maximize'));
  void toggleFullScreen() => unawaited(_send('fullScreen'));

  /// Asks the window to close, the same way as the system does.
  void close() => unawaited(_send('close'));

  /// What lies behind the content while the window grows, and before the first
  /// frame. The runners know no design values of their own.
  void paint({
    required Color background,
    required double radius,
    required bool isDark,
  }) => unawaited(
    _send('paint', {
      'background': background.toARGB32(),
      'radius': radius,
      'dark': isDark,
      'captionWidth': AppSizes.windowCaptionWidth,
      'captionHeight': AppSizes.windowCaptionHeight,
    }),
  );

  @override
  void dispose() {
    _isDisposed = true;
    _channel.setMethodCallHandler(null);
    super.dispose();
  }
}
