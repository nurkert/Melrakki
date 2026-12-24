// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Matrix links that somebody opened in another app. The runners hand them
/// over; systems without this code never have one.
///
/// Only the last one is kept, in memory, until the app is unlocked. It is
/// untrusted like a link in a message.
final class SystemLinks extends ValueNotifier<String?> {
  SystemLinks() : super(null) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') _take(call.arguments);
    });
    unawaited(_connect());
  }

  /// Without the system, for tests.
  SystemLinks.silent() : super(null);

  static const _channel = MethodChannel('app/links');

  /// Longer ones are no honest link.
  static const _longest = 2000;

  void _take(Object? link) {
    if (link is String && link.length <= _longest) value = link;
  }

  /// One that opened the app was there before this.
  Future<void> _connect() async {
    try {
      _take(await _channel.invokeMethod<Object?>('take'));
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  /// The link that waits, once.
  String? take() {
    final link = value;
    value = null;
    return link;
  }
}
