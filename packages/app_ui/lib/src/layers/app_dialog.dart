// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import '../touch/app_swipe.dart';
import 'app_glass.dart';
import 'app_page_stack.dart';

/// Opens [builder] above everything else. Esc, the close button and a click
/// beside it close it, and a finger that pulls it down where it is a sheet.
Future<T?> showAppDialog<T>(
  BuildContext context, {
  required String closeLabel,
  required WidgetBuilder builder,
}) => Navigator.of(context).push(
  _DialogRoute<T>(
    theme: AppTheme.of(context),
    closeLabel: closeLabel,
    themes: InheritedTheme.capture(
      from: context,
      to: Navigator.of(context).context,
    ),
    builder: builder,
  ),
);

class _DialogRoute<T> extends RawDialogRoute<T> {
  _DialogRoute({
    required this.theme,
    required String closeLabel,
    required CapturedThemes themes,
    required WidgetBuilder builder,
  }) : super(
         pageBuilder: (context, _, _) => themes.wrap(Builder(builder: builder)),
         barrierLabel: closeLabel,
         barrierColor: theme.colors.dialogBackdrop,
       );

  final AppThemeData theme;

  /// See [AppDialog.isHeld].
  bool isHeld = false;

  /// 1 while the dialog is open.
  AnimationController get opening => controller!;

  bool get _isSheet => AppDialog.isSheet(navigator!.context);

  @override
  Duration get transitionDuration => theme.reduceMotion
      // A sheet at least fades.
      ? (_isSheet ? AppDurations.fast : Duration.zero)
      : AppDurations.base;

  @override
  Simulation? createSimulation({required bool forward}) =>
      theme.reduceMotion || !_isSheet
      ? null
      : swipeSpring(
          from: opening.value,
          to: forward ? 1 : 0,
          velocity: opening.velocity,
          extent: 300,
        );

  @override
  AnimationController createAnimationController() => AnimationController(
    duration: transitionDuration,
    reverseDuration: transitionDuration,
    animationBehavior: AnimationBehavior.preserve,
    vsync: navigator!,
  );

  /// Beside the dialog means away from it, whichever of its pages is open.
  @override
  Widget buildModalBarrier() => AnimatedModalBarrier(
    color: animation!.drive(
      ColorTween(begin: barrierColor!.withValues(alpha: 0), end: barrierColor),
    ),
    semanticsLabel: barrierLabel,
    barrierSemanticsDismissible: semanticsDismissible,
    onDismiss: () {
      if (!isHeld) navigator?.pop();
    },
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final isSheet = AppDialog.isSheet(context);
    final value = isSheet
        ? animation
        : CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
    final moved = isSheet
        // It moves itself, because it knows its height.
        ? child
        : AnimatedBuilder(
            animation: value,
            builder: (context, child) => Transform.translate(
              offset: Offset(0, 24 * (1 - value.value)),
              child: Transform.scale(
                scale: 0.97 + 0.03 * value.value,
                child: child,
              ),
            ),
            child: FadeTransition(opacity: value, child: child),
          );
    if (theme.reduceTransparency) return moved;
    // The background steps back while something is in front of it.
    return AnimatedBuilder(
      animation: value,
      builder: (context, child) => Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: 9 * value.value,
                sigmaY: 9 * value.value,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          child!,
        ],
      ),
      child: moved,
    );
  }
}

/// One of the pages of an [AppDialog].
@immutable
final class AppDialogPage {
  const AppDialogPage({
    required this.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.head,
    this.foot,
    this.hasTitle = true,
    this.isList = false,
  }) : assert(hasTitle || head != null);

  final LocalKey key;
  final String title;
  final Widget child;

  /// Below the title. Stays while [child] scrolls.
  final Widget? head;

  /// Above the [actions]. Stays as well: for what has to be seen before one of
  /// them is pressed.
  final Widget? foot;

  /// Without one, [head] stands at the top alone, and [title] is only read
  /// aloud.
  final bool hasTitle;

  /// Whether [child] scrolls by itself. It reaches the edges then.
  final bool isList;

  /// The way on comes last. They stack when they do not fit side by side.
  final List<Widget> actions;
}

/// The window that [showAppDialog] opens. On a phone it is a sheet at the
/// lower edge.
class AppDialog extends StatefulWidget {
  AppDialog({
    super.key,
    required String title,
    required this.closeLabel,
    required Widget child,
    List<Widget> actions = const [],
    Widget? foot,
    bool isList = false,
    this.cover,
    this.isHeld = false,
    this.width = 480,
  }) : pages = [
         AppDialogPage(
           key: const ValueKey('only page'),
           title: title,
           actions: actions,
           foot: foot,
           isList: isList,
           child: child,
         ),
       ],
       backLabel = null,
       isHigh = false,
       onBack = null;

  /// With several pages that lie on each other, see [AppPageStack].
  const AppDialog.pages({
    super.key,
    required this.pages,
    required this.closeLabel,
    required String this.backLabel,
    required this.onBack,
    this.width = 480,
    this.isHigh = false,
  }) : cover = null,
       isHeld = false;

  /// The lowest first.
  final List<AppDialogPage> pages;

  /// The most it takes, where it is no sheet.
  final double width;

  /// Stands near the upper edge instead of the middle, so that it does not
  /// jump while its content changes.
  final bool isHigh;
  final String closeLabel;
  final String? backLabel;

  /// Lies over all of it, such as an [AppDropTarget].
  final Widget? cover;

  /// It cannot be closed now, because something is on its way that nothing
  /// takes back. Only for a moment; the lock still removes it.
  final bool isHeld;

  /// Takes the uppermost page away. Null while that is not possible.
  final VoidCallback? onBack;

  /// Up to this width it is a sheet.
  static const _sheetWidth = 560.0;

  static bool isSheet(BuildContext context) =>
      MediaQuery.sizeOf(context).width <= _sheetWidth;

  @override
  State<AppDialog> createState() => _AppDialogState();
}

class _AppDialogState extends State<AppDialog>
    with SingleTickerProviderStateMixin {
  final _panel = GlobalKey();
  final _pull = AppSwipeRecognizer()..towards = AxisDirection.down;

  /// Only with reduced motion: the finger moves the sheet, and it fades back.
  late final _fade = AnimationController(
    vsync: this,
    value: 1,
    duration: AppDurations.fast ~/ 2,
    animationBehavior: AnimationBehavior.preserve,
  );
  double _pulled = 0;

  bool _isHeld = false;

  /// Moves because of a finger, which can take hold of it again.
  bool _isLoose = false;
  bool _isMarked = false;

  /// How far the content of each page is scrolled.
  final _scrolled = <LocalKey, double>{};

  /// The page below the finger that comes down now.
  LocalKey? _touched;

  /// Runs while the sheet is open, and stops where a finger holds it.
  AnimationController? _opening;

  _DialogRoute<Object?>? get _route =>
      ModalRoute.of(context) as _DialogRoute<Object?>?;
  bool get _isReduced => AppTheme.of(context).reduceMotion;
  double get _height => _panel.currentContext!.size!.height;

  /// The share of its height that the sheet is away from its place.
  double get _away => _isReduced ? _pulled : 1 - (_route?.opening.value ?? 1);

  @override
  void initState() {
    super.initState();
    _pull
      ..onStart = _onStart
      ..onUpdate = _onUpdate
      ..onEnd = _onEnd
      ..onCancel = (() => _release(closes: false));
  }

  @override
  void didUpdateWidget(AppDialog old) {
    super.didUpdateWidget(old);
    _route?.isHeld = widget.isHeld;
    _scrolled.removeWhere((key, _) => !widget.pages.any((p) => p.key == key));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route?.isHeld = widget.isHeld;
    final opening = _route?.opening;
    if (opening == _opening) return;
    _opening?.removeListener(_onMove);
    _opening = opening?..addListener(_onMove);
  }

  @override
  void dispose() {
    _opening?.removeListener(_onMove);
    _pull.dispose();
    _fade.dispose();
    super.dispose();
  }

  /// On its way back to its place.
  void _onMove() {
    final opening = _opening!;
    if (!_isLoose || _isHeld || !opening.isAnimating) return;
    if (looksStill((1 - opening.value) * _height, opening.velocity * _height)) {
      setState(() => _isLoose = false);
    }
  }

  void _onDown(PointerDownEvent event) {
    final page = _touched ?? widget.pages.last.key;
    _touched = null;
    final isFinger =
        event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.stylus;
    if (!isFinger || _isHeld || widget.isHeld) return;
    if (!(_route?.isActive ?? false)) return;
    // First the content goes back to its beginning.
    if ((_scrolled[page] ?? 0) > 0 && !_isLoose) return;
    _pull
      ..catches = _isLoose
      ..addPointer(event);
  }

  void _onStart() {
    _fade
      ..stop()
      ..value = 1;
    setState(() {
      _isHeld = _isLoose = true;
      _isMarked = false;
    });
    if (!_isReduced) _route!.opening.stop();
  }

  void _onUpdate(double pixels) {
    if (!_isHeld) return;
    final away = (_away + pixels / _height).clamp(0.0, 1.0);
    if (_isReduced) {
      setState(() => _pulled = away);
    } else {
      _route!.opening.value = 1 - away;
    }
    if (!_isMarked && away > swipeThreshold) {
      _isMarked = true;
      AppHaptics.of(context).mark();
    }
  }

  void _onEnd(double velocity) {
    final speed = velocity / _height;
    _release(closes: swipeCounts(_away, speed), velocity: speed);
  }

  void _release({required bool closes, double velocity = 0}) {
    if (!_isHeld) return;
    setState(() => _isHeld = false);
    final route = _route!;
    if (!route.isActive) return;
    // It can have begun meanwhile.
    if (widget.isHeld) closes = false;
    void rest() {
      if (mounted && !_isHeld) setState(() => _isLoose = false);
    }

    if (_isReduced) {
      if (closes) return Navigator.pop(context);
      if (_pulled == 0) return rest();
      unawaited(
        _fade.reverse().then((_) {
          setState(() => _pulled = 0);
          return _fade.forward().then((_) => rest());
        }),
      );
      return;
    }
    final spring = swipeSpring(
      from: route.opening.value,
      to: closes ? 0 : 1,
      velocity: -velocity,
      extent: _height,
    );
    unawaited(
      // Never backwards: a route takes no touch while it goes that way.
      route.opening.animateWith(spring).then((_) {
        if (!closes) return rest();
        if (!mounted || !route.isActive) return;
        if (!widget.isHeld) return Navigator.pop(context);
        route.opening.value = 1;
        rest();
      }),
    );
  }

  bool _onScroll(LocalKey page, ScrollMetrics metrics, int depth) {
    // A field inside scrolls by itself.
    if (depth == 0) _scrolled[page] = metrics.extentBefore;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    final isSheet = AppDialog.isSheet(context);
    final corner = theme.radius(AppRadii.xxl).topLeft;
    final corners = isSheet
        ? BorderRadius.vertical(top: corner)
        : BorderRadius.all(corner);
    final pages = widget.pages;
    Widget panel = Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: pages.last.title,
      // As with the gesture of a screen reader for "away with this".
      onDismiss: widget.isHeld ? null : () => Navigator.pop(context),
      child: Container(
        key: _panel,
        constraints: isSheet ? null : BoxConstraints(maxWidth: widget.width),
        decoration: BoxDecoration(
          color: theme.colors.dialog,
          borderRadius: corners,
          boxShadow: theme.shadow(theme.colors.dialogShadow),
        ),
        padding: isSheet
            ? EdgeInsets.fromLTRB(
                media.padding.left,
                0,
                media.padding.right,
                media.padding.bottom,
              )
            : EdgeInsets.zero,
        child: ClipRRect(
          borderRadius: corners,
          child: MediaQuery.removePadding(
            context: context,
            removeLeft: true,
            removeTop: true,
            removeRight: true,
            removeBottom: true,
            child: _covered(
              AppPageStack(
                wraps: true,
                ground: theme.colors.dialog,
                onBack: widget.onBack,
                pages: [
                  for (final page in pages)
                    KeyedSubtree(
                      key: page.key,
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (_) => _touched = page.key,
                        child: _buildPage(theme, page, isSheet: isSheet),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (isSheet) {
      panel = Listener(
        onPointerDown: _onDown,
        child: AbsorbPointer(absorbing: _isLoose, child: panel),
      );
      final opening = _route?.animation;
      panel = AnimatedBuilder(
        animation: Listenable.merge([opening, _fade]),
        builder: (context, child) => FractionalTranslation(
          translation: Offset(0, _away),
          child: Opacity(
            opacity: _isReduced
                ? ((opening?.value ?? 1) * _fade.value).clamp(0, 1)
                : 1,
            child: child,
          ),
        ),
        child: panel,
      );
    }
    return PopScope(
      canPop: !widget.isHeld,
      child: Padding(
        padding:
            media.viewInsets +
            (isSheet
                ? EdgeInsets.only(top: media.padding.top + 12)
                : media.padding +
                      const EdgeInsets.all(12) +
                      EdgeInsets.only(
                        top: widget.isHigh
                            ? math.min(media.size.height * 0.12, 108)
                            : 0,
                      )),
        child: Align(
          alignment: isSheet
              ? Alignment.bottomCenter
              : widget.isHigh
              ? Alignment.topCenter
              : Alignment.center,
          child: panel,
        ),
      ),
    );
  }

  Widget _covered(Widget pages) => widget.cover == null
      ? pages
      : Stack(
          fit: StackFit.passthrough,
          children: [
            pages,
            Positioned.fill(child: widget.cover!),
          ],
        );

  static const _edge = 22.0;

  Widget _buildPage(
    AppThemeData theme,
    AppDialogPage page, {
    required bool isSheet,
  }) {
    final hasBack = page != widget.pages.first;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isSheet)
          // Shows that it can be pulled. The button beside it does the same.
          Center(
            child: Container(
              width: 36,
              height: 5,
              margin: const EdgeInsets.only(top: 8),
              decoration: BoxDecoration(
                color: theme.colors.fill,
                borderRadius: theme.radius(AppRadii.full),
              ),
            ),
          ),
        if (page.hasTitle)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              hasBack ? 12 : 26,
              isSheet ? 7 : 18,
              16,
              0,
            ),
            child: Row(
              children: [
                if (hasBack) ...[
                  Builder(
                    builder: (context) => AppIconButton(
                      icon: AppIcon(AppIcons.back, mirrored: true),
                      label: widget.backLabel!,
                      touch: isTouchPlatform,
                      onPressed: AppPageStack.backOf(context),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: ExcludeSemantics(
                    child: Text(
                      page.title,
                      style: theme.text(
                        AppTextSizes.heading,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                AppIconButton(
                  icon: AppIcon(AppIcons.close),
                  label: widget.closeLabel,
                  touch: isTouchPlatform,
                  onPressed: widget.isHeld
                      ? null
                      : () => Navigator.pop(context),
                ),
              ],
            ),
          ),
        ?page.head,
        Flexible(
          // Tab goes through all of the content before it reaches the actions,
          // also through what is scrolled below them.
          child: FocusTraversalGroup(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (n) => _onScroll(page.key, n.metrics, n.depth),
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (n) => _onScroll(page.key, n.metrics, n.depth),
                child: Stack(
                  // Narrow content must not make the scrolled area narrow.
                  fit: StackFit.passthrough,
                  children: [
                    if (page.isList)
                      page.child
                    else
                      SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(22, 14, 22, _edge),
                        child: page.child,
                      ),
                    // Shows that it goes on. At the end it lies on empty room.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: AppScrollEdge(
                        atTop: false,
                        fade: _edge,
                        ground: theme.colors.dialog,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (page.foot case final foot?)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
            child: foot,
          ),
        if (page.actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: page.actions,
            ),
          ),
      ],
    );
  }
}
