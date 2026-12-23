// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show BiometricPromptText;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/generated/app_localizations.dart';
import 'brand.g.dart';
import 'home/home_screen.dart';
import 'lock/lock_screen.dart';
import 'setup/setup_screen.dart';
import 'start/app_controller.dart';
import 'start/appearance.dart';
import 'start/start_screens.dart';
import 'window/app_menu.dart';
import 'window/window_paint.dart';

/// Root of the interface: theme, keyboard, and the phase that is shown.
class App extends ConsumerStatefulWidget {
  const App({super.key, this.locale});

  /// Null follows the system.
  final Locale? locale;

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  final _registry = ActionRegistry();
  late final AppLifecycleListener _lifecycle;

  AppController get _controller => ref.read(appControllerProvider.notifier);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        // Closes the files and stores what is unfinished.
        await _controller.lock();
        return AppExitResponse.exit;
      },
    );
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _lifecycle.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent _) {
    _controller.used();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appControllerProvider, (previous, _) {
      if (previous is! Unlocked) return;
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      // A window that is hidden, as while the computer locks, draws no frames
      // by itself and would keep its texts.
      SchedulerBinding.instance.scheduleWarmUpFrame();
    });
    return WidgetsApp(
      title: Brand.name,
      color: AppColors.light.accent,
      locale: widget.locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      debugShowCheckedModeBanner: false,
      builder: (context, _) => AppTheme(
        settings: ref.watch(appearanceProvider),
        child: ActionScope(
          registry: _registry,
          keymap: Keymap.defaults,
          enabled: ref.watch(
            appControllerProvider.select((p) => p is Unlocked),
          ),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _controller.used(),
            onPointerHover: (_) => _controller.used(),
            onPointerSignal: (_) => _controller.used(),
            child: WindowPaint(
              child: AppMenu(
                isUnlocked: ref.watch(
                  appControllerProvider.select((p) => p is Unlocked),
                ),
                child: const _Phases(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Phases extends ConsumerStatefulWidget {
  const _Phases();

  @override
  ConsumerState<_Phases> createState() => _PhasesState();
}

class _PhasesState extends ConsumerState<_Phases> {
  bool _hasStarted = false;

  void _start() {
    final texts = AppLocalizations.of(context);
    unawaited(
      ref
          .read(appControllerProvider.notifier)
          .start(
            BiometricPromptText(
              title: texts.lockTitle(Brand.shortName),
              subtitle: texts.lockText,
              cancel: texts.lockUsePassphrase,
            ),
          ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hasStarted) return;
    _hasStarted = true;
    // A provider may not change while widgets are built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  void _toggleBrightness() => ref
      .read(appearanceProvider.notifier)
      .toggle(MediaQuery.platformBrightnessOf(context));

  @override
  Widget build(BuildContext context) {
    final phase = ref.watch(appControllerProvider);
    final controller = ref.read(appControllerProvider.notifier);
    return AppActions(
      handlers: {
        AppAction.lock: () => unawaited(controller.lock()),
        AppAction.toggleBrightness: _toggleBrightness,
      },
      // A new key for every phase: dialogs, focus and scroll positions end
      // with it.
      child: switch (phase) {
        Starting() || Covered() => const CoverScreen(),
        InUseElsewhere() => _Stage(
          key: const ValueKey('in use'),
          child: InUseScreen(onRetry: _start),
        ),
        StartFailed() => _Stage(
          key: const ValueKey('failed'),
          child: StartFailedScreen(onRetry: _start),
        ),
        FirstStart() => const _Stage(
          key: ValueKey('first start'),
          child: SetupScreen(),
        ),
        Locked() => _Stage(
          // A new one for each lock, or a passphrase would stay in the field.
          key: ObjectKey(phase),
          child: LockScreen(ways: phase.ways),
        ),
        AccountNotOpened() => _Stage(
          key: const ValueKey('not opened'),
          child: AccountNotOpenedScreen(
            failure: phase.failure,
            onRetry: controller.openAgain,
            onLock: controller.lock,
          ),
        ),
        Unlocked(:final content) => UncontrolledProviderScope(
          key: ObjectKey(content),
          container: content,
          child: const _Stage(child: HomeScreen()),
        ),
      },
    );
  }
}

/// The layer for dialogs and menus of one phase.
class _Stage extends StatefulWidget {
  const _Stage({super.key, required this.child});

  final Widget child;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();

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

  /// The back button and gesture of Android.
  @override
  Future<bool> didPopRoute() async =>
      await _navigator.currentState?.maybePop() ?? false;

  @override
  Widget build(BuildContext context) => Navigator(
    key: _navigator,
    onDidRemovePage: (_) {},
    pages: [_StillPage(child: widget.child)],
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
