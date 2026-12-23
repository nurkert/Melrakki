// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_window_state.dart';

/// A click on the free area at the top that is not a drag.
enum AppWindowClick { twice, middle, right }

/// What a drawn control says and does. A null [onPressed] disables it.
typedef AppWindowCommand = ({String label, VoidCallback? onPressed});

/// Puts the window's controls into the app's own top area and lets the free
/// part of that area move the window. There is exactly one, around everything.
///
/// Everything below gets the space of the controls as [MediaQuery.paddingOf],
/// so no screen knows where they are. [AppWindowColumn], [AppWindowRow] and
/// [AppWindowSpace] are for layouts that want to use the space beside them.
///
/// The controls have no ground of their own that hides what scrolls below. A
/// screen fades it out down to [AppWindowSpace.bottom].
class AppWindowFrame extends StatelessWidget {
  const AppWindowFrame({
    super.key,
    required this.state,
    required this.commands,
    required this.onDrag,
    required this.onClick,
    required this.child,
  });

  final AppWindowState state;

  /// For every control that [state] can name.
  final Map<AppWindowControl, AppWindowCommand> commands;

  /// The pointer is down and has moved: the system takes over from here.
  final VoidCallback onDrag;
  final ValueChanged<AppWindowClick> onClick;
  final Widget child;

  static const _gap = 8.0;

  /// The room that [count] drawn controls take in a corner.
  static Size _extent(AppWindowStyle style, int count) => count == 0
      ? Size.zero
      : switch (style) {
          AppWindowStyle.round => Size(
            AppSizes.windowControlCentre +
                AppSizes.windowControl / 2 +
                (count - 1) * (AppSizes.windowControl + _gap),
            AppSizes.windowControlCentre + AppSizes.windowControl / 2,
          ),
          AppWindowStyle.caption => Size(
            count * AppSizes.windowCaptionWidth,
            AppSizes.windowCaptionHeight,
          ),
        };

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    final system = state.systemControls;
    // Not everybody knows the key that ends full screen.
    List<AppWindowControl> shown(List<AppWindowControl> controls) =>
        state.isFullScreen &&
            controls.contains(AppWindowControl.close) &&
            !state.left.contains(AppWindowControl.maximize) &&
            !state.right.contains(AppWindowControl.maximize)
        ? [AppWindowControl.maximize, ...controls]
        : controls;
    final left = shown(state.left);
    final right = shown(state.right);
    final space = _Space(
      left: system != null
          ? Size(system.right, system.bottom)
          : _extent(state.style, left.length),
      right: _extent(state.style, right.length),
      centre: system != null
          ? system.center.dy
          : media.padding.top +
                (state.style == AppWindowStyle.caption &&
                        left.length + right.length > 0
                    ? AppSizes.windowCaptionHeight / 2
                    : AppSizes.windowControlCentre),
      safeTop: media.padding.top,
    );
    Widget content = Stack(
      fit: StackFit.expand,
      children: [
        _WindowSpaceScope(
          space: space,
          child: MediaQuery(data: space.applyTo(media), child: child),
        ),
        if (left.isNotEmpty || right.isNotEmpty)
          // The names of the controls appear in it, above everything else.
          Overlay.wrap(
            child: Stack(
              children: [
                for (final (controls, isLeft) in [(left, true), (right, false)])
                  if (controls.isNotEmpty)
                    Positioned(
                      top: media.padding.top,
                      left: isLeft ? 0 : null,
                      right: isLeft ? null : 0,
                      child: _Controls(
                        state: state,
                        controls: controls,
                        isLeft: isLeft,
                        commands: commands,
                      ),
                    ),
              ],
            ),
          ),
      ],
    );
    // These layers are always there and only change their values. A layer that
    // came and went would throw away the state of the whole app below it.
    final corners = theme.radius(AppRadii.l);
    content = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: corners,
        // The shadow alone does not set a dark window off from a dark one.
        border: state.isRounded && theme.isDark
            ? Border.all(color: theme.colors.separator)
            : null,
      ),
      child: ClipRRect(
        borderRadius: corners,
        clipBehavior: state.isRounded ? Clip.antiAlias : Clip.none,
        child: content,
      ),
    );
    return _DragBand(
      height: state.canDrag && !state.isFullScreen ? AppSizes.windowBand : 0,
      doubleClickTime: state.doubleClickTime,
      onDrag: onDrag,
      onClick: onClick,
      child: content,
    );
  }
}

/// The free room beside the window's controls, for a layout that floats
/// something in the same row instead of below them.
@immutable
final class AppWindowSpace {
  const AppWindowSpace._({
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
    required this.centre,
  });

  /// Width that the controls take at this side. Zero without controls.
  final double left, right;

  /// Down to here nothing that scrolls may show. Zero without controls.
  final double bottom;

  /// The line that the controls stand on, from the edge of the window. A row beside them belongs on it, as
  /// [AppWindowRow] does.
  final double centre;

  /// Whether that line is too close to the edge for a row of normal height.
  bool get isTight => centre - top < AppSizes.windowControlCentre;

  /// The safe area at the top without the controls.
  final double top;

  static AppWindowSpace of(BuildContext context) {
    final space = context
        .dependOnInheritedWidgetOfExactType<_WindowSpaceScope>()
        ?.space;
    return AppWindowSpace._(
      left: space?.left.width ?? 0,
      right: space?.right.width ?? 0,
      top: space?.safeTop ?? MediaQuery.paddingOf(context).top,
      bottom: space?.bottom ?? 0,
      centre:
          space?.centre ??
          MediaQuery.paddingOf(context).top + AppSizes.windowControlCentre,
    );
  }
}

/// A row that floats beside the controls of the window, on the same line. For
/// a row of normal height without controls beside it, the line is the same as
/// that of the round ones. A higher row grows downwards.
class AppWindowRow extends StatelessWidget {
  const AppWindowRow({
    super.key,
    this.padding = EdgeInsets.zero,
    required this.child,
  });

  /// At the sides, added to the space of the controls.
  final EdgeInsets padding;
  final Widget child;

  /// From the edge of the window to a normal and to a tight row.
  static const _gap = 10.0;
  static const _tightGap = 4.0;

  @override
  Widget build(BuildContext context) {
    final space = AppWindowSpace.of(context);
    final gap = space.isTight ? _tightGap : _gap;
    return Padding(
      padding:
          padding +
          EdgeInsets.only(
            left: space.left,
            right: space.right,
            top: space.top + gap,
          ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: math.max(0, 2 * (space.centre - space.top - gap)),
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: child,
        ),
      ),
    );
  }
}

/// One of several columns side by side. Its content gets only the space of the
/// controls that are really above it.
class AppWindowColumn extends StatelessWidget {
  const AppWindowColumn({
    super.key,
    this.isLeftmost = false,
    this.isRightmost = false,
    this.top = 0,
    required this.child,
  });

  final bool isLeftmost;
  final bool isRightmost;

  /// How far below the edge of the window the column begins.
  final double top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final outer = context
        .dependOnInheritedWidgetOfExactType<_WindowSpaceScope>()
        ?.space;
    if (outer == null) return child;
    Size below(Size size) =>
        size.isEmpty ? size : Size(size.width, math.max(0, size.height - top));
    final safeTop = math.max(0.0, outer.safeTop - top);
    final space = _Space(
      left: isLeftmost ? below(outer.left) : Size.zero,
      right: isRightmost ? below(outer.right) : Size.zero,
      centre:
          isLeftmost && !outer.left.isEmpty ||
              isRightmost && !outer.right.isEmpty
          ? math.max(0, outer.centre - top)
          : safeTop + AppSizes.windowControlCentre,
      safeTop: safeTop,
    );
    return _WindowSpaceScope(
      space: space,
      child: MediaQuery(
        data: space.applyTo(MediaQuery.of(context)),
        child: child,
      ),
    );
  }
}

@immutable
final class _Space {
  const _Space({
    required this.left,
    required this.right,
    required this.centre,
    required this.safeTop,
  });

  final Size left, right;
  final double centre;
  final double safeTop;

  double get bottom => math.max(left.height, right.height);

  MediaQueryData applyTo(MediaQueryData media) {
    final top = math.max(safeTop, bottom);
    return media.copyWith(
      padding: media.padding.copyWith(top: top),
      viewPadding: media.viewPadding.copyWith(top: top),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _Space &&
      left == other.left &&
      right == other.right &&
      centre == other.centre &&
      safeTop == other.safeTop;

  @override
  int get hashCode => Object.hash(left, right, centre, safeTop);
}

class _WindowSpaceScope extends InheritedWidget {
  const _WindowSpaceScope({required this.space, required super.child});

  final _Space space;

  @override
  bool updateShouldNotify(_WindowSpaceScope old) => space != old.space;
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.state,
    required this.controls,
    required this.isLeft,
    required this.commands,
  });

  final AppWindowState state;
  final List<AppWindowControl> controls;
  final bool isLeft;
  final Map<AppWindowControl, AppWindowCommand> commands;

  AppIconData _icon(AppWindowControl control) => switch (control) {
    AppWindowControl.minimize => AppIcons.minimize,
    AppWindowControl.maximize when state.isFullScreen =>
      AppIcons.leaveFullScreen,
    AppWindowControl.maximize when state.isMaximized => AppIcons.restore,
    AppWindowControl.maximize => AppIcons.maximize,
    AppWindowControl.close => AppIcons.close,
  };

  @override
  Widget build(BuildContext context) {
    const edge = AppSizes.windowControlCentre - AppSizes.windowControl / 2;
    // The reacting areas touch each other, half a gap around each circle.
    const near = AppWindowFrame._gap / 2;
    final isRound = state.style == AppWindowStyle.round;
    // A window that fills the screen: throwing the pointer into the corner
    // must hit the control there.
    final fills = state.isMaximized || state.isFullScreen;
    final around = fills || !isRound ? 0.0 : edge - near;
    EdgeInsets reach(AppWindowControl control) {
      if (!isRound) return EdgeInsets.zero;
      final isOuter = control == (isLeft ? controls.first : controls.last);
      final side = fills && isOuter ? edge : near;
      return EdgeInsets.fromLTRB(
        isLeft ? side : near,
        fills ? edge : near,
        isLeft ? near : side,
        near,
      );
    }

    return FocusTraversalGroup(
      child: Padding(
        padding: EdgeInsets.only(
          top: around,
          left: isLeft ? around : 0,
          right: isLeft ? 0 : around,
        ),
        child: Row(
          textDirection: TextDirection.ltr,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final control in controls)
              if (commands[control] case final command?)
                AppTooltip(
                  text: command.label,
                  child: AppPressable(
                    key: ValueKey(control),
                    onPressed: command.onPressed,
                    label: command.label,
                    radius: isRound ? AppRadii.full : AppRadii.xs,
                    ringGap: isRound ? 1 : -4,
                    reach: reach(control),
                    shrinks: isRound,
                    builder: (context, pressable) => _face(
                      AppTheme.of(context),
                      control,
                      isHovered:
                          pressable.hovered ||
                          control == AppWindowControl.maximize &&
                              state.isMaximizeHovered,
                      isPressed:
                          pressable.pressed ||
                          control == AppWindowControl.maximize &&
                              state.isMaximizePressed,
                      isStrong: MediaQuery.highContrastOf(context),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _face(
    AppThemeData theme,
    AppWindowControl control, {
    required bool isHovered,
    required bool isPressed,
    required bool isStrong,
  }) {
    final colors = theme.colors;
    final isRound = state.style == AppWindowStyle.round;
    final isUsed = isHovered || isPressed;
    final isAlarm = !isRound && control == AppWindowControl.close && isUsed;
    // Quiet while another window is in front, until the pointer comes.
    final isQuiet = !state.isActive && !isUsed && !isStrong;
    // Translucent, so that it fits whatever lies below: a column, the page or
    // the dimmed app behind a dialog.
    final ground = isAlarm
        ? Color.lerp(colors.badge, colors.mixDark, isPressed ? 0.2 : 0)
        : [
            if (isRound && !isQuiet) colors.tint,
            if (isUsed) colors.hover,
            if (isPressed) colors.fill,
          ].fold<Color?>(
            null,
            (ground, layer) =>
                ground == null ? layer : Color.alphaBlend(layer, ground),
          );
    return AnimatedContainer(
      duration: theme.duration(AppDurations.fast),
      width: isRound ? AppSizes.windowControl : AppSizes.windowCaptionWidth,
      height: isRound ? AppSizes.windowControl : AppSizes.windowCaptionHeight,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: ground,
        borderRadius: isRound ? theme.radius(AppRadii.full) : null,
        // With high contrast a shape needs an edge, not a shade.
        border: isStrong && (isRound || isUsed)
            ? Border.all(color: colors.text, width: isUsed ? 2 : 1)
            : null,
      ),
      child: AppIcon(
        _icon(control),
        size: AppSizes.windowControlIcon,
        color: isAlarm
            ? colors.onColor
            : isQuiet
            ? colors.textMuted
            : colors.text,
      ),
    );
  }
}

/// Recognises dragging and clicking in the upper [height] of the window where
/// nothing else wants the pointer.
class _DragBand extends StatefulWidget {
  const _DragBand({
    required this.height,
    required this.doubleClickTime,
    required this.onDrag,
    required this.onClick,
    required this.child,
  });

  final double height;
  final Duration doubleClickTime;
  final VoidCallback onDrag;
  final ValueChanged<AppWindowClick> onClick;
  final Widget child;

  @override
  State<_DragBand> createState() => _DragBandState();
}

class _DragBandState extends State<_DragBand> {
  late final _recognizer = _WindowDragRecognizer(
    onDrag: () => widget.onDrag(),
    onTap: _onTap,
  );
  Duration? _lastTime;
  Offset _lastPosition = Offset.zero;

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  void _onTap(PointerUpEvent event) {
    final last = _lastTime;
    if (last != null &&
        event.timeStamp - last <= widget.doubleClickTime &&
        (event.position - _lastPosition).distance <= kDoubleTapTouchSlop) {
      _lastTime = null;
      widget.onClick(AppWindowClick.twice);
      return;
    }
    _lastTime = event.timeStamp;
    _lastPosition = event.position;
  }

  void _onDown(PointerDownEvent event) {
    if (event.localPosition.dy >= widget.height || !_isFree(event)) return;
    switch (event.buttons) {
      case kPrimaryButton:
        _recognizer.addPointer(event);
      case kMiddleMouseButton:
        widget.onClick(AppWindowClick.middle);
      case kSecondaryMouseButton:
        widget.onClick(AppWindowClick.right);
    }
  }

  /// Whether nothing under the pointer wants it. Buttons, fields and text that
  /// can be selected all change the pointer's shape, so that tells them apart
  /// without a list. Fingers also scroll.
  bool _isFree(PointerDownEvent event) {
    final own = context.findRenderObject();
    final hits = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hits, event.position, event.viewId);
    for (final hit in hits.path) {
      final target = hit.target;
      if (target == own) break;
      if (target is RenderMouseRegion &&
          target.cursor != MouseCursor.defer &&
          target.cursor != SystemMouseCursors.basic) {
        return false;
      }
      if (event.kind == PointerDeviceKind.touch &&
          target is RenderAbstractViewport) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onDown,
    behavior: HitTestBehavior.translucent,
    child: widget.child,
  );
}

/// Claims the pointer as soon as it moves, so nothing below reacts to the
/// rest of it. Until then others may still take it for a tap.
class _WindowDragRecognizer extends OneSequenceGestureRecognizer {
  _WindowDragRecognizer({required this.onDrag, required this.onTap});

  final VoidCallback onDrag;
  final ValueChanged<PointerUpEvent> onTap;
  Offset _start = Offset.zero;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _start = event.position;
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent &&
        (event.position - _start).distance >
            computePanSlop(event.kind, gestureSettings)) {
      resolve(GestureDisposition.accepted);
      stopTrackingPointer(event.pointer);
      onDrag();
    } else if (event is PointerUpEvent) {
      onTap(event);
    }
    stopTrackingIfPointerNoLongerDown(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) =>
      resolve(GestureDisposition.rejected);

  @override
  String get debugDescription => 'window drag';
}
