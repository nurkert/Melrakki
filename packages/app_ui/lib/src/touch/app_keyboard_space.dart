// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import 'app_swipe.dart';

/// Lets the keyboard on the screen leave with a finger that drags an
/// [AppKeyboardHandle] down into it. Everything below reads the space that the
/// keyboard takes from [MediaQuery], as always.
///
/// On iPhone and iPad the keyboard follows the finger. Android offers that to
/// no Flutter app: there it closes when the finger reaches it.
class AppKeyboardSpace extends StatefulWidget {
  const AppKeyboardSpace({super.key, required this.child});

  final Widget child;

  @override
  State<AppKeyboardSpace> createState() => _AppKeyboardSpaceState();
}

class _AppKeyboardSpaceState extends State<AppKeyboardSpace>
    with SingleTickerProviderStateMixin {
  late final AnimationController _release = AnimationController.unbounded(
    vsync: this,
  )..addListener(() => setState(() => _space = math.max(0, _release.value)));

  int? _pointer;

  /// The height of the keyboard when the finger reached it.
  double? _full;

  /// What it takes while it follows, instead of what the system says. The
  /// system counts it as closed from the first moment on.
  double? _space;
  double _last = 0;
  bool _isClosing = false;

  /// The system needs less than this to say what became of the keyboard. After
  /// that it leads again, whatever it has decided.
  static const _patience = Duration(milliseconds: 800);
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    if (_pointer != null && _full != null) {
      // Nobody is left to hold the keyboard. Moving down means closing it.
      _tell('Move', _last + 1);
      _tell('Up', _last + 1);
    }
    // The finger still reports here, but no longer to anybody.
    _pointer = null;
    _release.dispose();
    super.dispose();
  }

  /// The system moves the keyboard along the whole screen, so the app has to
  /// fill it.
  bool get _follows {
    final view = View.of(context);
    return defaultTargetPlatform == TargetPlatform.iOS &&
        view.physicalSize.height == view.display.size.height;
  }

  void _onDown(PointerDownEvent event) {
    if (_pointer != null || event.kind != PointerDeviceKind.touch) return;
    _wait?.cancel();
    _release.stop();
    setState(() => _space = _full = null);
    if (MediaQuery.viewInsetsOf(context).bottom > 0) _pointer = event.pointer;
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final y = event.position.dy;
    final height = MediaQuery.sizeOf(context).height;
    final full = _full ?? MediaQuery.viewInsetsOf(context).bottom;
    // Slightly inside, so that the system counts it as reached as well.
    final edge = height - full + 0.5;
    if (_full == null && y <= edge) return;
    if (!_follows) {
      _pointer = null;
      return FocusManager.instance.primaryFocus?.unfocus();
    }
    if (_full == null) {
      // The system compares each place with the one before. Without this it
      // would know no direction after a flick with a single event in here.
      _full = full;
      _last = edge;
      _tell('Move', edge);
    }
    // Only sideways changes nothing about the direction.
    if (y == _last) return;
    _isClosing = y > _last;
    _last = y;
    setState(() => _space = (height - y).clamp(0, full));
    _tell('Move', y);
  }

  void _onUp(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    final full = _full;
    if (full == null) return;
    _tell('Up', _last);
    // The system decides in the same way.
    final to = _isClosing ? 0.0 : full;
    if (AppTheme.of(context).reduceMotion) {
      setState(() => _space = to);
      return _letSystemLead();
    }
    unawaited(
      _release
          .animateWith(
            swipeSpring(from: _space!, to: to, velocity: 0, extent: 1),
          )
          .then((_) => _letSystemLead()),
    );
  }

  void _letSystemLead() {
    setState(() {});
    _wait = Timer(_patience, () => setState(() => _space = _full = null));
  }

  /// Part of Flutter's engine for iOS, which has no other interface for it.
  void _tell(String what, double y) => unawaited(
    SystemChannels.textInput.invokeMethod<void>(
      'TextInput.onPointer${what}ForInteractiveKeyboard',
      {'pointerY': y},
    ),
  );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Once the system agrees, it leads again.
    if (_pointer == null &&
        !_release.isAnimating &&
        _full != null &&
        (media.viewInsets.bottom - (_isClosing ? 0 : _full!)).abs() < 1) {
      _space = _full = null;
    }
    final space = _space;
    return _KeyboardScope(
      state: this,
      child: MediaQuery(
        data: space == null
            ? media
            : media.copyWith(
                viewInsets: media.viewInsets.copyWith(bottom: space),
                padding: media.padding.copyWith(
                  bottom: math.max(0, media.viewPadding.bottom - space),
                ),
              ),
        child: widget.child,
      ),
    );
  }
}

class _KeyboardScope extends InheritedWidget {
  const _KeyboardScope({required this.state, required super.child});

  final _AppKeyboardSpaceState state;

  @override
  bool updateShouldNotify(_KeyboardScope old) => state != old.state;
}

/// What a finger can drag down to take the keyboard of the [AppKeyboardSpace]
/// around it along. Without one it does nothing.
class AppKeyboardHandle extends StatelessWidget {
  const AppKeyboardHandle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final space = context
        .dependOnInheritedWidgetOfExactType<_KeyboardScope>()
        ?.state;
    return Listener(
      onPointerDown: space?._onDown,
      onPointerMove: space?._onMove,
      onPointerUp: space?._onUp,
      onPointerCancel: space?._onUp,
      child: child,
    );
  }
}
