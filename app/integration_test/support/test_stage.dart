// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' as flutter_test;

/// Shows in the window which test runs and what it plays, for whoever watches.
/// Without it the window stays black, because these tests need no widget.
class TestStage {
  TestStage(this._binding) {
    flutter_test.tearDownAll(() => _show(null));
  }

  final WidgetsBinding _binding;
  final _player = ValueNotifier<MediaPlayer?>(null);
  var _declared = 0;
  var _isMeasuring = false;

  /// The same as [flutter_test.test], and seen.
  void test(
    String name,
    FutureOr<void> Function() body, {
    flutter_test.Timeout? timeout,
  }) {
    final number = ++_declared;
    flutter_test.test(name, timeout: timeout, () {
      flutter_test.addTearDown(() {
        _player.value = null;
        _isMeasuring = false;
      });
      _show((number: number, name: name));
      return body();
    });
  }

  /// Shows what [player] plays until the test ends.
  void shows(MediaPlayer player) {
    if (!_isMeasuring) _player.value = player;
  }

  /// Shows only the name until the test ends, because it measures what the
  /// player needs without anybody who looks.
  void onlyNames() {
    _isMeasuring = true;
    _player.value = null;
  }

  void _show(({int number, String name})? running) {
    _binding
      ..attachRootWidget(
        _binding.wrapWithDefaultView(
          _Stage(running: running, count: _declared, player: _player),
        ),
      )
      ..scheduleFrame();
  }
}

class _Stage extends StatelessWidget {
  const _Stage({
    required this.running,
    required this.count,
    required this.player,
  });

  final ({int number, String name})? running;
  final int count;
  final ValueListenable<MediaPlayer?> player;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: AppTheme(
      child: Builder(
        builder: (context) {
          final theme = AppTheme.of(context);
          final muted = theme.colors.textMuted;
          return ColoredBox(
            color: theme.colors.window,
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 16,
                children: [
                  Text(switch (running) {
                    final now? => 'Player test ${now.number} of $count',
                    null => 'Player test',
                  }, style: theme.text(AppTextSizes.body, color: muted)),
                  Text(
                    running?.name ?? 'Done. The result is in the terminal.',
                    textAlign: TextAlign.center,
                    style: theme.text(
                      AppTextSizes.heading,
                      weight: FontWeight.w600,
                    ),
                  ),
                  Flexible(
                    child: ValueListenableBuilder(
                      valueListenable: player,
                      builder: (context, player, _) => player == null
                          ? const SizedBox.shrink()
                          : _Playing(player),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// The film, and below it how far it is. A sound has only the line.
class _Playing extends StatelessWidget {
  const _Playing(this.player);

  final MediaPlayer player;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.of(context).colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        Flexible(child: MediaPicture(player)),
        ValueListenableBuilder(
          valueListenable: player.position,
          builder: (context, position, _) {
            final length = player.duration?.inMilliseconds ?? 0;
            return SizedBox(
              width: 240,
              height: 4,
              child: ColoredBox(
                color: colors.fill,
                child: FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: length == 0
                      ? 0
                      : (position.inMilliseconds / length).clamp(0, 1),
                  child: ColoredBox(color: colors.accent),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
