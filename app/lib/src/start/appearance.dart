// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'environment.dart';

final appearanceProvider =
    NotifierProvider<AppearanceController, AppearanceSettings>(
      AppearanceController.new,
    );

/// Light or dark, if the person chose it. The one thing that is remembered
/// outside the vault, because the lock screen needs it before the vault is
/// open. See T1 in the threat model.
final class AppearanceController extends Notifier<AppearanceSettings> {
  Future<void> _writing = Future.value();

  @override
  AppearanceSettings build() => const AppearanceSettings();

  /// Anything but the two words is ignored, and so is a file that cannot be
  /// read: then the app follows the system.
  Future<void> restore() async {
    try {
      final file = await ref.read(environmentProvider).brightnessFile();
      if (!file.existsSync()) return;
      final brightness = Brightness.values
          .asNameMap()[(await file.readAsString()).trim()];
      state = AppearanceSettings(brightness: brightness);
    } on Object {
      return;
    }
  }

  /// Swaps light and dark. If that is what the system has anyway, the app
  /// follows the system again.
  void toggle(Brightness system) {
    final next = (state.brightness ?? system) == Brightness.dark
        ? Brightness.light
        : Brightness.dark;
    final own = next == system ? null : next;
    state = AppearanceSettings(brightness: own);
    unawaited(_store(own));
  }

  /// With everything else that is erased.
  Future<void> reset() {
    state = const AppearanceSettings();
    return _store(null);
  }

  /// One after the other, so that the last choice is the one that stays.
  Future<void> _store(Brightness? brightness) =>
      _writing = _writing.then((_) async {
        try {
          final file = await ref.read(environmentProvider).brightnessFile();
          if (brightness != null) {
            await file.writeAsString(brightness.name, flush: true);
          } else if (file.existsSync()) {
            await file.delete();
          }
        } on Object {
          return; // it still holds until the app is closed
        }
      });
}
