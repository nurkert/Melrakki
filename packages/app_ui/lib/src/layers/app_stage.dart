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

  @override
  State<AppStage> createState() => _AppStageState();
}

class _AppStageState extends State<AppStage> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  bool _canGoBack = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
        child: Navigator(
          key: _navigator,
          onDidRemovePage: (_) {},
          pages: [_StillPage(child: widget.child)],
        ),
      ),
    ),
  );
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
