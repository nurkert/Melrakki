// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_key_cap.dart';

/// Names a control without a text while the pointer rests on it, and teaches
/// its shortcut. Screen readers get the name from the control itself.
///
/// Flutter's own [RawTooltip] cannot be used with version 3.50.2. It ties the
/// name to the control in the tree for screen readers. If the control leaves
/// that tree first, because a dialog opens or it fades, the desktop refuses the
/// update, no longer tells screen readers of changes until the app starts again,
/// and can crash (flutter/flutter#197102). This one is not in that tree at all.
class AppTooltip extends StatefulWidget {
  const AppTooltip({
    super.key,
    required this.text,
    this.shortcut = const [],
    required this.child,
  });

  final String text;
  final List<String> shortcut;
  final Widget child;

  @override
  State<AppTooltip> createState() => _AppTooltipState();
}

class _AppTooltipState extends State<AppTooltip>
    with SingleTickerProviderStateMixin {
  /// At most one is shown at a time.
  static _AppTooltipState? _shown;

  late final _fade = AnimationController(vsync: this)
    ..addStatusListener(_onStatus);
  Timer? _timer;
  OverlayEntry? _entry;

  /// Whether the pointer has moved since it is over the control. One that comes
  /// up below a resting pointer was not asked for.
  bool _isMeant = false;

  @override
  void initState() {
    super.initState();
    // Any press ends it, also one beside the control.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = AppTheme.of(context);
    _fade
      ..duration = theme.duration(AppDurations.fast)
      ..reverseDuration = theme.duration(AppDurations.press);
    // A page that is covered moves nothing, so the name could not fade.
    if (!TickerMode.valuesOf(context).enabled) _remove();
  }

  @override
  void didUpdateWidget(AppTooltip old) {
    super.didUpdateWidget(old);
    if (_entry == null) return;
    // The overlay is above and cannot change while this is built.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _entry?.markNeedsBuild(),
    );
  }

  @override
  void deactivate() {
    _timer?.cancel();
    _remove();
    super.deactivate();
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _fade.dispose();
    super.dispose();
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) _hide();
  }

  void _show() {
    _timer?.cancel();
    if (_shown != this) {
      _shown?._remove();
      _insert();
    }
    unawaited(_fade.forward());
  }

  void _hide() {
    _timer?.cancel();
    if (_entry != null) unawaited(_fade.reverse());
  }

  void _after(Duration delay, VoidCallback next) {
    _timer?.cancel();
    _timer = Timer(delay, next);
  }

  void _insert() {
    _shown = this;
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    final entry = _entry = OverlayEntry(builder: _build);
    Overlay.of(context).insert(entry);
  }

  void _remove() {
    final entry = _entry;
    if (entry == null) return;
    _entry = null;
    _shown = null;
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    entry
      ..remove()
      ..dispose();
    _fade.value = 0;
  }

  void _onStatus(AnimationStatus status) {
    if (status.isDismissed) _remove();
  }

  void _onHover(PointerHoverEvent _) {
    if (_isMeant) return;
    _isMeant = true;
    _shown == null ? _after(AppDurations.hint, _show) : _show();
  }

  /// Escape takes only the name away, not the dialog below it. See
  /// [AppOwnEscape].
  KeyEventResult _onKey(KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_fade.isForwardOrCompleted) {
      return KeyEventResult.ignored;
    }
    _hide();
    final focus = FocusManager.instance.primaryFocus?.context;
    return focus?.findAncestorWidgetOfExactType<AppOwnEscape>() == null
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  Widget _build(BuildContext _) {
    if (!mounted) return const SizedBox();
    final control = context.findRenderObject();
    final area = Overlay.of(context).context.findRenderObject();
    if (control is! RenderBox || !control.hasSize || area is! RenderBox) {
      return const SizedBox();
    }
    final target = control.localToGlobal(
      control.size.center(Offset.zero),
      ancestor: area,
    );
    final theme = AppTheme.of(context);
    return ExcludeSemantics(
      child: IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: _Place(target, control.size.height / 2 + 6),
          child: FadeTransition(
            opacity: _fade,
            child: InheritedTheme.captureAll(
              context,
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 8),
                padding: const EdgeInsets.fromLTRB(11, 6, 11, 6),
                decoration: BoxDecoration(
                  color: theme.colors.dialog,
                  borderRadius: theme.radius(AppRadii.s),
                  boxShadow: theme.shadow(theme.colors.floatingShadow),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        widget.text,
                        style: theme.text(AppTextSizes.small),
                      ),
                    ),
                    if (widget.shortcut.isNotEmpty) ...[
                      const SizedBox(width: 9),
                      AppKeyCaps(widget.shortcut),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (Overlay.maybeOf(context) == null) return widget.child;
    return MouseRegion(
      onEnter: (_) => _isMeant = false,
      onHover: _onHover,
      onExit: (_) => _after(AppDurations.press, _hide),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.unknown,
        },
        onLongPress: () {
          unawaited(Feedback.forLongPress(context));
          _show();
        },
        onLongPressUp: () => _after(AppDurations.hint * 3, _hide),
        child: widget.child,
      ),
    );
  }
}

/// While the keyboard is in here, Escape means what it means here, also if a name
/// is shown. For what must not go on because of a pointer that rests somewhere,
/// such as a microphone.
class AppOwnEscape extends StatelessWidget {
  const AppOwnEscape({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Below the control, or above it where there is no room.
class _Place extends SingleChildLayoutDelegate {
  _Place(this.target, this.distance);

  final Offset target;
  final double distance;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) => positionDependentBox(
    size: size,
    childSize: childSize,
    target: target,
    verticalOffset: distance,
    preferBelow: true,
  );

  @override
  bool shouldRelayout(_Place old) =>
      target != old.target || distance != old.distance;
}
