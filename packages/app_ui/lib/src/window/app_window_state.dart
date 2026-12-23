// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// A control that the app draws itself.
enum AppWindowControl { minimize, maximize, close }

/// How the drawn controls look.
enum AppWindowStyle {
  /// Circles that float in the corner.
  round,

  /// Wide areas that touch the corner, as people know them from Windows.
  caption,
}

/// What the system says about the window. The default is a system without
/// windows of its own, such as a phone.
@immutable
final class AppWindowState {
  const AppWindowState({
    this.left = const [],
    this.right = const [],
    this.style = AppWindowStyle.round,
    this.systemControls,
    this.isActive = true,
    this.isMaximized = false,
    this.isFullScreen = false,
    this.isRounded = false,
    this.canDrag = false,
    this.isMaximizeHovered = false,
    this.isMaximizePressed = false,
    this.doubleClickTime = const Duration(milliseconds: 400),
  });

  /// Reads what a runner sends. Unknown entries are left out.
  factory AppWindowState.fromMap(Map<Object?, Object?> map) {
    List<AppWindowControl> controls(String key) => [
      if (map[key] case final List<Object?> names)
        for (final name in names) ?AppWindowControl.values.asNameMap()[name],
    ];
    return AppWindowState(
      left: controls('left'),
      right: controls('right'),
      style:
          AppWindowStyle.values.asNameMap()[map['style']] ??
          AppWindowStyle.round,
      systemControls: switch (map['systemControls']) {
        [final num l, final num t, final num r, final num b] => Rect.fromLTRB(
          l.toDouble(),
          t.toDouble(),
          r.toDouble(),
          b.toDouble(),
        ),
        _ => null,
      },
      isActive: map['active'] != false,
      isMaximized: map['maximized'] == true,
      isFullScreen: map['fullScreen'] == true,
      isRounded: map['rounded'] == true,
      canDrag: map['drag'] == true,
      isMaximizeHovered: map['maximizeHovered'] == true,
      isMaximizePressed: map['maximizePressed'] == true,
      doubleClickTime: switch (map['doubleClick']) {
        final int ms when ms > 0 => Duration(milliseconds: ms),
        _ => const Duration(milliseconds: 400),
      },
    );
  }

  /// Controls to draw, from left to right.
  final List<AppWindowControl> left, right;
  final AppWindowStyle style;

  /// Where the system draws its own controls, measured from the upper left
  /// corner of the window. Null if it draws none.
  final Rect? systemControls;

  final bool isActive;
  final bool isMaximized;
  final bool isFullScreen;

  /// Whether the app rounds the corners of the window.
  final bool isRounded;

  /// Whether the free area at the top moves the window.
  final bool canDrag;

  /// Windows needs the area of this control for its snap layouts and reports
  /// the pointer itself.
  final bool isMaximizeHovered, isMaximizePressed;
  final Duration doubleClickTime;

  @override
  bool operator ==(Object other) =>
      other is AppWindowState &&
      listEquals(left, other.left) &&
      listEquals(right, other.right) &&
      style == other.style &&
      systemControls == other.systemControls &&
      isActive == other.isActive &&
      isMaximized == other.isMaximized &&
      isFullScreen == other.isFullScreen &&
      isRounded == other.isRounded &&
      canDrag == other.canDrag &&
      isMaximizeHovered == other.isMaximizeHovered &&
      isMaximizePressed == other.isMaximizePressed &&
      doubleClickTime == other.doubleClickTime;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(left),
    Object.hashAll(right),
    style,
    systemControls,
    isActive,
    isMaximized,
    isFullScreen,
    isRounded,
    canDrag,
    isMaximizeHovered,
    isMaximizePressed,
    doubleClickTime,
  );
}
