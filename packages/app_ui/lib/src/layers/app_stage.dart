// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/widgets.dart';

import '../actions/action_scope.dart';
import '../actions/app_actions.dart';

/// One screen with the layer for its dialogs and menus. The step back begins
/// here, whether the command, the mouse or the system asks for it: it goes to
/// whatever lies on top.
///
/// The app shows a new stage for each of its phases, such as locked. So no way
/// back leads from one into the other.
class AppStage extends StatefulWidget {
  const AppStage({super.key, required this.child});

  final Widget child;

  /// Whether a dialog or a menu lies on the screen, whoever opened it. What
  /// the screen offers by keys must wait then. Rebuilds when that changes.
  static bool isCovered(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_Cover>()
          ?.notifier!
          .value
          .isNotEmpty ??
      false;

  @override
  State<AppStage> createState() => _AppStageState();
}

class _AppStageState extends State<AppStage> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _above = _Above();
  bool _canGoBack = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _above.routes.dispose();
    super.dispose();
  }

  Future<bool> _back() async =>
      await _navigator.currentState?.maybePop() ?? false;

  /// The back button and gesture of Android.
  @override
  Future<bool> didPopRoute() => _back();

  /// Only on iPhone and iPad.
  @override
  void handleStatusBarTap() {
    if (_navigator.currentState?.canPop() ?? true) return;
    ActionScope.registryOf(context).run(AppAction.scrollToTop);
  }

  bool _onNavigation(NavigationNotification notification) {
    if (notification.canHandlePop != _canGoBack) {
      setState(() => _canGoBack = notification.canHandlePop);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => AppActions(
    handlers: {AppAction.goBack: _canGoBack ? () => unawaited(_back()) : null},
    child: Listener(
      onPointerDown: (event) {
        if (event.buttons & kBackMouseButton != 0) unawaited(_back());
      },
      child: NotificationListener<NavigationNotification>(
        onNotification: _onNavigation,
        child: _Cover(
          notifier: _above.routes,
          child: Navigator(
            key: _navigator,
            observers: [_above],
            onDidRemovePage: (_) {},
            pages: [_StillPage(child: widget.child)],
          ),
        ),
      ),
    ),
  );
}

class _Cover extends InheritedNotifier<ValueNotifier<Set<Route<Object?>>>> {
  const _Cover({required super.notifier, required super.child});
}

/// Follows what is opened above the screen and closed again.
class _Above extends NavigatorObserver {
  final routes = ValueNotifier<Set<Route<Object?>>>(const {});

  void _change(Route<Object?>? gone, Route<Object?>? added) {
    if (added == null && !routes.value.contains(gone)) return;
    routes.value = {
      for (final route in routes.value)
        if (route != gone) route,
      ?added,
    };
  }

  @override
  void didPush(Route<Object?> route, Route<Object?>? previous) {
    // The first one is the screen itself.
    if (previous != null) _change(null, route);
  }

  @override
  void didPop(Route<Object?> route, Route<Object?>? _) => _change(route, null);

  @override
  void didRemove(Route<Object?> route, Route<Object?>? _) =>
      _change(route, null);

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    if (routes.value.contains(oldRoute)) _change(oldRoute, newRoute);
  }
}

/// A page that is there at once.
class _StillPage extends Page<void> {
  const _StillPage({required this.child});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder(
    settings: this,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (context, _, _) =>
        (ModalRoute.of(context)!.settings as _StillPage).child,
  );
}
