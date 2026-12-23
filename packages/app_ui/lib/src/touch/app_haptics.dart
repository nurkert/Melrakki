// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../input/app_text_input.dart' show isTouchPlatform;

/// A tick that can be felt. A gesture has at most one, at the point from which
/// it counts.
abstract interface class AppHaptics {
  void mark();

  /// What [AppHapticsScope] provides, otherwise [SystemHaptics].
  static AppHaptics of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppHapticsScope>()?.haptics ??
      const SystemHaptics();
}

/// Phones play it themselves and stay still if their setting says so.
final class SystemHaptics implements AppHaptics {
  const SystemHaptics();

  @override
  void mark() {
    if (isTouchPlatform) unawaited(HapticFeedback.selectionClick());
  }
}

/// Replaces the haptics for everything below.
class AppHapticsScope extends InheritedWidget {
  const AppHapticsScope({
    super.key,
    required this.haptics,
    required super.child,
  });

  final AppHaptics haptics;

  @override
  bool updateShouldNotify(AppHapticsScope old) => haptics != old.haptics;
}
