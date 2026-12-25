// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show BiometricPromptText;
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/generated/app_localizations.dart';
import 'brand.g.dart';
import 'chats/session_providers.dart';
import 'commands/shortcuts.dart';
import 'home/home_screen.dart';
import 'lock/lock_screen.dart';
import 'setup/setup_screen.dart';
import 'start/app_controller.dart';
import 'start/appearance.dart';
import 'start/start_screens.dart';
import 'window/app_menu.dart';
import 'window/window_frame.dart';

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

  late final AppShortcuts _shortcuts = ref.read(shortcutsProvider);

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
    SemanticsBinding.instance.addSemanticsActionListener(_onScreenReader);
  }

  @override
  void dispose() {
    SemanticsBinding.instance.removeSemanticsActionListener(_onScreenReader);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _lifecycle.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    _controller.used();
    _shortcuts.onKey(event);
    return false;
  }

  void _onScreenReader(SemanticsActionEvent _) => _controller.used();

  /// A keyboard on the screen sends no keys.
  bool _onTyped(AppTextTyped _) {
    _controller.used();
    return true;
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
    final isUnlocked = ref.watch(
      appControllerProvider.select((p) => p is Unlocked),
    );
    return WidgetsApp(
      title: Brand.name,
      color: AppColors.light.accent,
      locale: widget.locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      debugShowCheckedModeBanner: false,
      builder: (context, _) => AppTheme(
        settings: ref.watch(appearanceProvider),
        child: ListenableBuilder(
          listenable: _shortcuts,
          builder: (context, child) => ActionScope(
            registry: _registry,
            keymap: _shortcuts.keymap,
            enabled: isUnlocked && !_shortcuts.isRecording,
            child: child!,
          ),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _controller.used(),
            onPointerMove: (_) => _controller.used(),
            onPointerHover: (_) => _controller.used(),
            onPointerSignal: (_) => _controller.used(),
            // Two fingers on a trackpad.
            onPointerPanZoomStart: (_) => _controller.used(),
            onPointerPanZoomUpdate: (_) => _controller.used(),
            child: NotificationListener(
              onNotification: _onTyped,
              child: WindowFrame(
                child: AppMenu(
                  isUnlocked: isUnlocked,
                  shortcuts: _shortcuts,
                  child: const _Phases(),
                ),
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
        InUseElsewhere() => AppStage(
          key: const ValueKey('in use'),
          child: InUseScreen(onRetry: _start),
        ),
        StartFailed() => AppStage(
          key: const ValueKey('failed'),
          child: StartFailedScreen(onRetry: _start),
        ),
        FirstStart() => const AppStage(
          key: ValueKey('first start'),
          child: SetupScreen(),
        ),
        Locked() => AppStage(
          // A new one for each lock, or a passphrase would stay in the field.
          key: ObjectKey(phase),
          child: LockScreen(ways: phase.ways),
        ),
        AccountNotOpened() => AppStage(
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
          child: const _Session(),
        ),
      },
    );
  }
}

/// Behind the lock. A session that the server ends takes every dialog and menu
/// with it, whoever opened them: they name people and chats.
class _Session extends ConsumerWidget {
  const _Session();

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppStage(
    key: ValueKey(
      ref.watch(accountStateProvider.select((s) => s == AccountState.ended)),
    ),
    child: const HomeScreen(),
  );
}
