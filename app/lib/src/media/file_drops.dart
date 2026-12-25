// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Files that somebody drags over the window and lets go there. The runners of
/// the computers report them; phones never do.
///
/// The value says whether something hangs over the window now. The runner takes
/// a file only while there is somebody who takes it here, so that the pointer
/// says the truth.
final class FileDrops extends ValueNotifier<bool> {
  FileDrops() : super(false) {
    _channel.setMethodCallHandler(_onCall);
  }

  /// Without the system, for tests.
  FileDrops.silent() : super(false);

  static const _channel = MethodChannel('app/files');

  void Function(List<String> paths)? _taker;

  /// Null while nothing can be taken.
  void Function(List<String> paths)? get taker => _taker;

  void take(void Function(List<String> paths) taker) {
    final wasTaken = _taker != null;
    _taker = taker;
    if (!wasTaken) unawaited(_tell(true));
  }

  /// Only by whoever takes them now: another chat may have come meanwhile.
  void leave(void Function(List<String> paths) taker) {
    if (_taker != taker) return;
    _taker = null;
    value = false;
    unawaited(_tell(false));
  }

  static Future<void> _tell(bool accepts) async {
    try {
      await _channel.invokeMethod<void>('accept', accepts);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  @visibleForTesting
  void drop(List<String> paths) {
    value = false;
    if (paths.isNotEmpty) _taker?.call(paths);
  }

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'over':
        value = _taker != null;
      case 'leave':
        value = false;
      case 'drop':
        drop([...(call.arguments as List).whereType<String>()]);
    }
  }
}
