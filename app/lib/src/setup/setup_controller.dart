// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_vault/app_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../start/app_controller.dart';

enum SetupStep { welcome, passphrase, showKey, confirmKey }

enum SetupProblem {
  passphraseTooShort,
  passphrasesDiffer,
  keyDiffers,

  /// The system stored or released no key. There is no vault yet.
  deviceUnlock,
  creation,
}

@immutable
final class SetupState {
  const SetupState({
    this.step = SetupStep.welcome,
    this.recoveryKey,
    this.withDevice = false,
    this.isBusy = false,
    this.problem,
  });

  final SetupStep step;

  /// Exists only here until the vault is created.
  final NewRecoveryKey? recoveryKey;
  final bool withDevice;
  final bool isBusy;
  final SetupProblem? problem;

  SetupState _with({
    SetupStep? step,
    bool isBusy = false,
    bool? withDevice,
    SetupProblem? problem,
  }) => SetupState(
    step: step ?? this.step,
    recoveryKey: recoveryKey,
    withDevice: withDevice ?? this.withDevice,
    isBusy: isBusy,
    problem: problem,
  );
}

final setupProvider = NotifierProvider.autoDispose<SetupController, SetupState>(
  SetupController.new,
);

/// Leads to a vault. Everything stays in memory until the last step, so
/// closing the app before leaves nothing behind.
final class SetupController extends Notifier<SetupState> {
  /// Shorter ones are guessed too soon where the slot is only a file. Longer is
  /// up to the person; the screen says what helps.
  static const shortestPassphrase = 8;

  String _passphrase = '';

  AppController get _app => ref.read(appControllerProvider.notifier);

  bool get offersDevice => _app.offersDeviceUnlock;

  @override
  SetupState build() {
    ref.onDispose(() => _passphrase = '');
    return const SetupState();
  }

  void begin() =>
      state = SetupState(step: SetupStep.passphrase, withDevice: offersDevice);

  void useDevice(bool value) => state = state._with(withDevice: value);

  void choosePassphrase(String first, String second) {
    final problem = first.runes.length < shortestPassphrase
        ? SetupProblem.passphraseTooShort
        : first != second
        ? SetupProblem.passphrasesDiffer
        : null;
    if (problem != null) {
      state = state._with(problem: problem);
      return;
    }
    _passphrase = first;
    state = SetupState(
      step: SetupStep.showKey,
      withDevice: state.withDevice,
      // The same one after going back: it may be on paper already.
      recoveryKey: state.recoveryKey ?? _app.vault.newRecoveryKey(),
    );
  }

  void keyWritten() => state = state._with(step: SetupStep.confirmKey);

  void back() => state = state._with(
    step: SetupStep.values[(state.step.index - 1).clamp(0, 3)],
  );

  /// Creates the vault if [typed] is the recovery key.
  Future<void> confirm(String typed) async {
    if (state.isBusy) return;
    final confirmed = state.recoveryKey!.confirm(typed);
    if (confirmed == null) {
      state = state._with(problem: SetupProblem.keyDiffers);
      return;
    }
    final withDevice = state.withDevice && offersDevice;
    state = state._with(isBusy: true);
    try {
      await _app.create(
        recoveryKey: confirmed,
        passphrase: _passphrase,
        deviceSlot: withDevice,
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = withDevice
          // The passphrase is enough. The person can try again with the switch.
          ? state._with(withDevice: false, problem: SetupProblem.deviceUnlock)
          : state._with(problem: SetupProblem.creation);
    }
  }
}
