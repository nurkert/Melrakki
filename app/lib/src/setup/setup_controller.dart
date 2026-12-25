// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../start/app_controller.dart';
import '../start/environment.dart';

enum SetupStep {
  welcome,

  /// Only for a device that somebody else manages.
  workplace,
  passphrase,
  showKey,
  confirmKey,
}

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
    this.isWorkplace = false,
    this.days = KeptDays.seven,
    this.recoveryKey,
    this.withDevice = false,
    this.isBusy = false,
    this.problem,
  });

  final SetupStep step;

  final bool isWorkplace;

  /// Counts only for a workplace device.
  final KeptDays days;

  /// The pages up to [step], the first one first.
  List<SetupStep> get path => [
    for (final other in SetupStep.values.take(step.index + 1))
      if (isWorkplace || other != SetupStep.workplace) other,
  ];

  /// Exists only here until the vault is created.
  final NewRecoveryKey? recoveryKey;
  final bool withDevice;
  final bool isBusy;
  final SetupProblem? problem;

  SetupState _with({
    SetupStep? step,
    KeptDays? days,
    bool isBusy = false,
    bool? withDevice,
    SetupProblem? problem,
  }) => SetupState(
    step: step ?? this.step,
    isWorkplace: isWorkplace,
    days: days ?? this.days,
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

  bool get offersWorkplace => ref.read(environmentProvider).offersWorkplace;

  void begin() => _begin(SetupStep.passphrase, isWorkplace: false);

  void beginWorkplace() => _begin(SetupStep.workplace, isWorkplace: true);

  void _begin(SetupStep step, {required bool isWorkplace}) =>
      state = SetupState(
        step: step,
        isWorkplace: isWorkplace,
        days: state.days,
        withDevice: offersDevice,
      );

  void keepFor(KeptDays days) => state = state._with(days: days);

  void daysChosen() => state = state._with(step: SetupStep.passphrase);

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
      isWorkplace: state.isWorkplace,
      days: state.days,
      withDevice: state.withDevice,
      // The same one after going back: it may be on paper already.
      recoveryKey: state.recoveryKey ?? _app.vault.newRecoveryKey(),
    );
  }

  void keyWritten() => state = state._with(step: SetupStep.confirmKey);

  void back() {
    final path = state.path;
    if (path.length < 2) return;
    state = state._with(step: path[path.length - 2]);
  }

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
        profile: state.isWorkplace
            ? WorkplaceProfile(state.days)
            : const PersonalProfile(),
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
